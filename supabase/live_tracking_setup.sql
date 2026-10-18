-- Run after booking_setup.sql and home_collection_setup.sql.
-- Adds pickup coordinates without removing any Project 1 section 4.2.2 fields.
-- Re-running is safe; existing bookings and staff records are preserved.
begin;

alter table public.booking_appointment
  add column if not exists pickup_lat double precision;
alter table public.booking_appointment
  add column if not exists pickup_lng double precision;

alter table public.booking_appointment
  drop constraint if exists booking_pickup_point_valid;
alter table public.booking_appointment
  add constraint booking_pickup_point_valid check (
    (pickup_lat is null and pickup_lng is null) or
    (pickup_lat between -90 and 90 and pickup_lng between -180 and 180)
  );

-- Keep the original booking RPC for older clients. New bookings use this RPC.
create or replace function public.create_customer_booking_with_point(
  p_item_id uuid, p_pickup_address text, p_pickup_date date,
  p_pickup_time text, p_pickup_lat double precision, p_pickup_lng double precision
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare new_booking_id uuid;
begin
  if p_pickup_lat is null or p_pickup_lng is null or
      p_pickup_lat not between -90 and 90 or
      p_pickup_lng not between -180 and 180 then
    raise exception 'Select a valid pickup point on the map.';
  end if;
  new_booking_id := private.create_customer_booking(
    p_item_id, p_pickup_address, p_pickup_date, p_pickup_time
  );
  update public.booking_appointment
  set pickup_lat = p_pickup_lat, pickup_lng = p_pickup_lng
  where booking_id = new_booking_id;
  return new_booking_id;
end;
$$;

-- Expose the booking's immutable map point to the assigned Collector.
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
    'pickup_lat', b.pickup_lat, 'pickup_lng', b.pickup_lng,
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
  where actor_role = 'admin' or
    (actor_role = 'collector' and col.user_id = auth.uid());
  return result;
end;
$$;

create table if not exists public.pickup_tracking (
  pickup_task_id uuid primary key references public.pickup_task(pickup_task_id)
    on delete cascade,
  booking_id uuid not null unique references public.booking_appointment(booking_id)
    on delete cascade,
  latitude double precision,
  longitude double precision,
  accuracy_m double precision,
  sampled_at timestamptz,
  updated_at timestamptz not null default now(),
  sharing_active boolean not null default false,
  constraint pickup_tracking_point_valid check (
    (latitude is null and longitude is null) or
    (latitude between -90 and 90 and longitude between -180 and 180)
  ),
  constraint pickup_tracking_active_has_point check (
    not sharing_active or (latitude is not null and longitude is not null)
  ),
  constraint pickup_tracking_accuracy_valid check (
    accuracy_m is null or accuracy_m between 0 and 1000
  )
);

alter table public.pickup_tracking enable row level security;
drop policy if exists "Pickup participants read tracking" on public.pickup_tracking;
create policy "Pickup participants read tracking"
on public.pickup_tracking for select to authenticated using (
  public.current_app_role() = 'admin'::public.app_role or
  (public.current_app_role() = 'collector'::public.app_role and exists (
    select 1 from public.pickup_task t
    join public.collector c on c.collector_id = t.collector_id
    where t.pickup_task_id = pickup_tracking.pickup_task_id
      and c.user_id = auth.uid()
  )) or
  (public.current_app_role() = 'customer'::public.app_role and exists (
    select 1 from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    where b.booking_id = pickup_tracking.booking_id
      and c.user_id = auth.uid()
      and b.booking_status in ('assigned', 'en_route', 'arrived')
      and (not pickup_tracking.sharing_active or
           pickup_tracking.updated_at > now() - interval '2 minutes')
  ))
);
revoke all on public.pickup_tracking from public, anon, authenticated;
grant select on public.pickup_tracking to authenticated;

create or replace function public.customer_tracking_details(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  select jsonb_build_object(
    'booking_id', b.booking_id, 'booking_status', b.booking_status,
    'pickup_address', b.pickup_address, 'pickup_date', b.pickup_date,
    'pickup_time', b.pickup_time, 'pickup_lat', b.pickup_lat,
    'pickup_lng', b.pickup_lng, 'pickup_task_id', t.pickup_task_id,
    'collector_name', cp.display_name, 'vehicle_no', col.vehicle_no
  ) into result
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  left join public.pickup_task t on t.booking_id = b.booking_id
  left join public.collector col on col.collector_id = t.collector_id
  left join public.profiles cp on cp.id = col.user_id
  where b.booking_id = p_booking_id and c.user_id = auth.uid();
  return result;
end;
$$;

create or replace function public.collector_publish_pickup_location(
  p_pickup_task_id uuid, p_latitude double precision,
  p_longitude double precision, p_accuracy_m double precision,
  p_sampled_at timestamptz
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_booking_id uuid;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  if p_latitude is null or p_longitude is null or
      p_latitude not between -90 and 90 or
      p_longitude not between -180 and 180 or
      p_accuracy_m is null or p_accuracy_m not between 0 and 1000 or
      p_sampled_at is null or
      p_sampled_at not between now() - interval '2 minutes'
                           and now() + interval '2 minutes' then
    raise exception 'A recent valid GPS reading is required.';
  end if;
  select t.booking_id into target_booking_id
  from public.pickup_task t
  join public.collector c on c.collector_id = t.collector_id
  join public.booking_appointment b on b.booking_id = t.booking_id
  where t.pickup_task_id = p_pickup_task_id
    and c.user_id = auth.uid()
    and t.task_status in ('en_route', 'arrived')
    and b.booking_status in ('en_route', 'arrived')
  for update of t;
  if target_booking_id is null then
    raise exception 'Location sharing is allowed only during your active pickup.';
  end if;
  insert into public.pickup_tracking (
    pickup_task_id, booking_id, latitude, longitude, accuracy_m,
    sampled_at, updated_at, sharing_active
  ) values (
    p_pickup_task_id, target_booking_id, p_latitude, p_longitude,
    p_accuracy_m, p_sampled_at, now(), true
  ) on conflict (pickup_task_id) do update set
    latitude = excluded.latitude, longitude = excluded.longitude,
    accuracy_m = excluded.accuracy_m, sampled_at = excluded.sampled_at,
    updated_at = now(), sharing_active = true;
end;
$$;

create or replace function public.collector_pause_pickup_location(
  p_pickup_task_id uuid
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  if not exists (
    select 1 from public.pickup_task t
    join public.collector c on c.collector_id = t.collector_id
    where t.pickup_task_id = p_pickup_task_id and c.user_id = auth.uid()
  ) then
    raise exception 'Pickup task not found.';
  end if;
  update public.pickup_tracking set
    latitude = null, longitude = null, accuracy_m = null,
    sampled_at = null, updated_at = now(), sharing_active = false
  where pickup_task_id = p_pickup_task_id;
end;
$$;

-- A completed or cancelled pickup cannot continue exposing coordinates.
create or replace function public.end_pickup_tracking_on_booking_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.booking_status in ('completed', 'cancelled', 'rejected') then
    update public.pickup_tracking set
      latitude = null, longitude = null, accuracy_m = null,
      sampled_at = null, updated_at = now(), sharing_active = false
    where booking_id = new.booking_id;
  end if;
  return new;
end;
$$;
drop trigger if exists end_pickup_tracking_on_booking_change
  on public.booking_appointment;
create trigger end_pickup_tracking_on_booking_change
after update of booking_status on public.booking_appointment
for each row execute function public.end_pickup_tracking_on_booking_change();

revoke execute on function public.create_customer_booking_with_point(
  uuid, text, date, text, double precision, double precision
) from public, anon;
revoke execute on function public.customer_tracking_details(uuid)
  from public, anon;
revoke execute on function public.collector_publish_pickup_location(
  uuid, double precision, double precision, double precision, timestamptz
) from public, anon;
revoke execute on function public.collector_pause_pickup_location(uuid)
  from public, anon;
grant execute on function public.create_customer_booking_with_point(
  uuid, text, date, text, double precision, double precision
) to authenticated;
grant execute on function public.customer_tracking_details(uuid)
  to authenticated;
grant execute on function public.collector_publish_pickup_location(
  uuid, double precision, double precision, double precision, timestamptz
) to authenticated;
grant execute on function public.collector_pause_pickup_location(uuid)
  to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
    and not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public'
        and tablename = 'pickup_tracking'
    ) then
    alter publication supabase_realtime add table public.pickup_tracking;
  end if;
end $$;

notify pgrst, 'reload schema';
commit;
