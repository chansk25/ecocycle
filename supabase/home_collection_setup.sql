-- Run after auth_setup.sql, profile_setup.sql, appraisal_setup.sql and booking_setup.sql.
-- Keeps every Project 1 section 4.2.2 Admin, Collector and Pickup_Task attribute.
-- Then run home_collection_staff_roles.sql to promote the two named staff accounts.
begin;

create table if not exists public.admin (
  admin_id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references public.profiles(id),
  admin_role varchar(50) not null default 'operations',
  permission_level varchar(50) not null default 'full',
  status varchar(30) not null default 'active'
);

create table if not exists public.collector (
  collector_id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references public.profiles(id),
  vehicle_no varchar(50),
  availability_status varchar(30) not null default 'unavailable'
    check (availability_status in ('available', 'unavailable')),
  assigned_area varchar(100)
);

create table if not exists public.pickup_task (
  pickup_task_id uuid primary key default gen_random_uuid(),
  booking_id uuid not null unique references public.booking_appointment(booking_id),
  collector_id uuid not null references public.collector(collector_id),
  task_status varchar(30) not null default 'assigned'
    check (task_status in ('assigned', 'en_route', 'arrived', 'completed')),
  started_at timestamptz,
  completed_at timestamptz,
  proof_image_url text
);
create index if not exists pickup_task_collector_idx
  on public.pickup_task(collector_id, task_status);

create or replace function public.ensure_staff_record()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.role = 'admin'::public.app_role then
    insert into public.admin(user_id) values (new.id)
    on conflict (user_id) do nothing;
  elsif new.role = 'collector'::public.app_role then
    insert into public.collector(user_id) values (new.id)
    on conflict (user_id) do nothing;
  end if;
  return new;
end;
$$;
drop trigger if exists ensure_staff_record on public.profiles;
create trigger ensure_staff_record after insert or update of role on public.profiles
for each row execute function public.ensure_staff_record();
insert into public.admin(user_id)
select id from public.profiles where role = 'admin'
on conflict (user_id) do nothing;
insert into public.collector(user_id)
select id from public.profiles where role = 'collector'
on conflict (user_id) do nothing;

alter table public.admin enable row level security;
alter table public.collector enable row level security;
alter table public.pickup_task enable row level security;
drop policy if exists "Staff read admin record" on public.admin;
create policy "Staff read admin record" on public.admin for select to authenticated
using (public.current_app_role() = 'admin' and user_id = auth.uid());
drop policy if exists "Staff read collectors" on public.collector;
create policy "Staff read collectors" on public.collector for select to authenticated
using (public.current_app_role() = 'admin' or
  (public.current_app_role() = 'collector' and user_id = auth.uid()));
drop policy if exists "Staff read assigned tasks" on public.pickup_task;
create policy "Staff read assigned tasks" on public.pickup_task for select to authenticated
using (public.current_app_role() = 'admin' or
  (public.current_app_role() = 'collector' and collector_id in (
    select c.collector_id from public.collector c where c.user_id = auth.uid()
  )));
revoke all on public.admin, public.collector, public.pickup_task
  from public, anon, authenticated;
grant select on public.admin, public.collector, public.pickup_task to authenticated;
-- The older booking migration grants an admin column update. All status changes
-- now go through the guarded workflow RPCs below.
revoke update(booking_status) on public.booking_appointment from authenticated;

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('ecocycle-pickup-proofs', 'ecocycle-pickup-proofs', false,
  4194304, array['image/jpeg'])
on conflict (id) do nothing;
do $$
begin
  if exists (select 1 from storage.buckets
    where id = 'ecocycle-pickup-proofs' and
      (public or file_size_limit is distinct from 4194304 or
       allowed_mime_types is distinct from array['image/jpeg']::text[])) then
    raise exception 'ecocycle-pickup-proofs must be private, JPEG-only and 4 MB.';
  end if;
end $$;
drop policy if exists "Collectors upload assigned pickup proof" on storage.objects;
create policy "Collectors upload assigned pickup proof" on storage.objects
for insert to authenticated with check (
  bucket_id = 'ecocycle-pickup-proofs'
  and public.current_app_role() = 'collector'
  and (storage.foldername(name))[1] = auth.uid()::text
  and storage.extension(name) = 'jpg'
  and exists (
    select 1 from public.pickup_task t
    join public.collector c on c.collector_id = t.collector_id
    where t.pickup_task_id::text = (storage.foldername(name))[2]
      and c.user_id = auth.uid() and t.task_status = 'arrived'
  )
);
drop policy if exists "Staff read pickup proofs" on storage.objects;
create policy "Staff read pickup proofs" on storage.objects
for select to authenticated using (
  bucket_id = 'ecocycle-pickup-proofs'
  and (public.current_app_role() = 'admin' or
    (public.current_app_role() = 'collector' and
      (storage.foldername(name))[1] = auth.uid()::text))
);
drop policy if exists "Collectors remove own pickup proofs" on storage.objects;
create policy "Collectors remove own pickup proofs" on storage.objects
for delete to authenticated using (
  bucket_id = 'ecocycle-pickup-proofs'
  and public.current_app_role() = 'collector'
  and (storage.foldername(name))[1] = auth.uid()::text
  and exists (
    select 1 from public.pickup_task t
    join public.collector c on c.collector_id = t.collector_id
    where t.pickup_task_id::text = (storage.foldername(name))[2]
      and c.user_id = auth.uid() and t.task_status = 'arrived'
  )
);

create or replace function public.home_collection_jobs()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  actor_role public.app_role := public.current_app_role();
  result jsonb;
begin
  if actor_role is null or actor_role not in ('admin', 'collector') then
    raise exception 'Active staff account required.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'booking_id', b.booking_id, 'customer_id', b.customer_id,
    'item_id', b.item_id, 'pickup_address', b.pickup_address,
    'pickup_date', b.pickup_date, 'pickup_time', b.pickup_time,
    'booking_status', b.booking_status, 'created_at', b.created_at,
    'customer_name', p.display_name, 'customer_phone', p.phone,
    'device_name', trim(i.brand || ' ' || i.model || ' ' || i.capacity),
    'estimated_price', a.estimated_price, 'final_price', a.final_price,
    'pickup_task_id', t.pickup_task_id, 'collector_id', t.collector_id,
    'task_status', t.task_status, 'started_at', t.started_at,
    'completed_at', t.completed_at, 'proof_image_url', t.proof_image_url,
    'collector_name', cp.display_name
  ) order by b.pickup_date desc, b.pickup_time, b.created_at desc), '[]'::jsonb)
  into result
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  join public.profiles p on p.id = c.user_id
  join public.e_waste_item i on i.item_id = b.item_id
  left join lateral (
    select pa.estimated_price, pa.final_price
    from public.price_appraisal pa where pa.item_id = b.item_id
    order by pa.appraised_at desc limit 1
  ) a on true
  left join public.pickup_task t on t.booking_id = b.booking_id
  left join public.collector col on col.collector_id = t.collector_id
  left join public.profiles cp on cp.id = col.user_id
  where actor_role = 'admin' or (actor_role = 'collector' and col.user_id = auth.uid());
  return result;
end;
$$;

create or replace function public.home_collection_collectors()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'collector_id', c.collector_id, 'user_id', c.user_id,
    'vehicle_no', c.vehicle_no, 'availability_status', c.availability_status,
    'assigned_area', c.assigned_area, 'name', p.display_name
  ) order by p.display_name), '[]'::jsonb) into result
  from public.collector c join public.profiles p on p.id = c.user_id
  where p.role = 'collector' and p.status = 'active';
  return result;
end;
$$;

create or replace function public.home_collection_my_profile()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select jsonb_build_object('collector_id', c.collector_id, 'user_id', c.user_id,
    'vehicle_no', c.vehicle_no, 'availability_status', c.availability_status,
    'assigned_area', c.assigned_area, 'name', p.display_name)
  into result from public.collector c join public.profiles p on p.id = c.user_id
  where c.user_id = auth.uid();
  return result;
end;
$$;

create or replace function public.update_collector_profile(
  p_vehicle_no text, p_assigned_area text, p_availability_status text
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  if p_availability_status not in ('available', 'unavailable') or
      p_vehicle_no is null or length(trim(p_vehicle_no)) not between 2 and 50 or
      p_assigned_area is null or length(trim(p_assigned_area)) not between 2 and 100 then
    raise exception 'Enter a vehicle, assigned area and availability.';
  end if;
  update public.collector set vehicle_no = trim(p_vehicle_no),
    assigned_area = trim(p_assigned_area), availability_status = p_availability_status
  where user_id = auth.uid();
end;
$$;

create or replace function public.admin_decide_booking(p_booking_id uuid, p_action text)
returns void language plpgsql security definer set search_path = '' as $$
declare previous_status text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select booking_status into previous_status from public.booking_appointment
  where booking_id = p_booking_id for update;
  if previous_status is null then raise exception 'Booking not found.'; end if;
  if p_action = 'confirm' and previous_status = 'pending' then
    update public.booking_appointment set booking_status = 'confirmed'
    where booking_id = p_booking_id;
  elsif p_action = 'reject' and previous_status in ('pending', 'confirmed') then
    update public.booking_appointment set booking_status = 'rejected'
    where booking_id = p_booking_id;
  else
    raise exception 'This booking cannot be changed to the requested status.';
  end if;
end;
$$;

create or replace function public.admin_assign_pickup(
  p_booking_id uuid, p_collector_id uuid
)
returns void language plpgsql security definer set search_path = '' as $$
declare previous_status text;
declare existing_status text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select booking_status into previous_status from public.booking_appointment
  where booking_id = p_booking_id for update;
  if previous_status is null or previous_status not in ('confirmed', 'assigned') then
    raise exception 'Confirm the booking before assigning a collector.';
  end if;
  if not exists (
    select 1 from public.collector c join public.profiles p on p.id = c.user_id
    where c.collector_id = p_collector_id and p.role = 'collector'
      and p.status = 'active' and c.availability_status = 'available'
      and nullif(trim(c.vehicle_no), '') is not null
      and nullif(trim(c.assigned_area), '') is not null
  ) then
    raise exception 'Choose an available collector with vehicle and area set.';
  end if;
  select task_status into existing_status from public.pickup_task
  where booking_id = p_booking_id for update;
  if existing_status is not null and existing_status <> 'assigned' then
    raise exception 'A pickup already in progress cannot be reassigned.';
  end if;
  insert into public.pickup_task(booking_id, collector_id)
  values (p_booking_id, p_collector_id)
  on conflict (booking_id) do update set collector_id = excluded.collector_id;
  update public.booking_appointment set booking_status = 'assigned'
  where booking_id = p_booking_id;
end;
$$;

create or replace function public.collector_advance_pickup(
  p_pickup_task_id uuid, p_next_status text, p_proof_image_url text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare previous_status text;
declare linked_booking uuid;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select t.task_status, t.booking_id into previous_status, linked_booking
  from public.pickup_task t join public.collector c on c.collector_id = t.collector_id
  where t.pickup_task_id = p_pickup_task_id and c.user_id = auth.uid()
  for update of t;
  if previous_status is null then raise exception 'Assigned task not found.'; end if;
  if not ((previous_status = 'assigned' and p_next_status = 'en_route') or
          (previous_status = 'en_route' and p_next_status = 'arrived') or
          (previous_status = 'arrived' and p_next_status = 'completed')) then
    raise exception 'Complete pickup steps in order.';
  end if;
  if p_next_status = 'completed' then
    if p_proof_image_url is null or
       p_proof_image_url not like auth.uid()::text || '/' || p_pickup_task_id::text || '/%.jpg' or
       not exists (select 1 from storage.objects
         where bucket_id = 'ecocycle-pickup-proofs' and name = p_proof_image_url) then
      raise exception 'Upload a pickup proof photo before completion.';
    end if;
  elsif p_proof_image_url is not null then
    raise exception 'Proof is only accepted when completing a pickup.';
  end if;
  update public.pickup_task set task_status = p_next_status,
    started_at = case when p_next_status = 'en_route' then now() else started_at end,
    completed_at = case when p_next_status = 'completed' then now() else completed_at end,
    proof_image_url = case when p_next_status = 'completed'
      then p_proof_image_url else proof_image_url end
  where pickup_task_id = p_pickup_task_id;
  update public.booking_appointment set booking_status = p_next_status
  where booking_id = linked_booking;
end;
$$;

create or replace function public.admin_finalize_pickup_price(
  p_booking_id uuid, p_final_price numeric, p_admin_note text
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_item uuid;
declare target_appraisal uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_final_price is null or p_final_price < 0 or p_final_price > 99999999 then
    raise exception 'Enter a valid final buyback price.';
  end if;
  select b.item_id into target_item from public.booking_appointment b
  join public.pickup_task t on t.booking_id = b.booking_id
  where b.booking_id = p_booking_id and b.booking_status = 'completed'
    and t.task_status = 'completed';
  if target_item is null then raise exception 'Complete the pickup first.'; end if;
  select appraisal_id into target_appraisal from public.price_appraisal
  where item_id = target_item order by appraised_at desc limit 1 for update;
  if target_appraisal is null then raise exception 'Appraisal not found.'; end if;
  update public.price_appraisal set final_price = p_final_price,
    appraisal_status = 'confirmed', admin_note = nullif(trim(p_admin_note), '')
  where appraisal_id = target_appraisal;
  -- Activity watches bookings; emit a fresh booking row after final valuation.
  update public.booking_appointment set booking_status = 'completed'
  where booking_id = p_booking_id;
end;
$$;

revoke execute on function public.ensure_staff_record() from public, anon, authenticated;
revoke execute on function public.home_collection_jobs() from public, anon;
revoke execute on function public.home_collection_collectors() from public, anon;
revoke execute on function public.home_collection_my_profile() from public, anon;
revoke execute on function public.update_collector_profile(text, text, text) from public, anon;
revoke execute on function public.admin_decide_booking(uuid, text) from public, anon;
revoke execute on function public.admin_assign_pickup(uuid, uuid) from public, anon;
revoke execute on function public.collector_advance_pickup(uuid, text, text) from public, anon;
revoke execute on function public.admin_finalize_pickup_price(uuid, numeric, text) from public, anon;
grant execute on function public.home_collection_jobs() to authenticated;
grant execute on function public.home_collection_collectors() to authenticated;
grant execute on function public.home_collection_my_profile() to authenticated;
grant execute on function public.update_collector_profile(text, text, text) to authenticated;
grant execute on function public.admin_decide_booking(uuid, text) to authenticated;
grant execute on function public.admin_assign_pickup(uuid, uuid) to authenticated;
grant execute on function public.collector_advance_pickup(uuid, text, text) to authenticated;
grant execute on function public.admin_finalize_pickup_price(uuid, numeric, text) to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
    and not exists (select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public'
        and tablename = 'pickup_task') then
    alter publication supabase_realtime add table public.pickup_task;
  end if;
end $$;
notify pgrst, 'reload schema';
commit;
