-- Run after live_tracking_setup.sql. Adds on-site inspection, customer decision
-- and feedback without removing any Project 1 section 4.2.2 attributes.
begin;

alter table public.booking_appointment
  drop constraint if exists booking_appointment_booking_status_check;
alter table public.booking_appointment
  add constraint booking_appointment_booking_status_check check (
    booking_status in ('pending', 'confirmed', 'assigned', 'en_route',
      'arrived', 'awaiting_customer', 'completed', 'cancelled', 'rejected')
  );
alter table public.pickup_task
  drop constraint if exists pickup_task_task_status_check;
alter table public.pickup_task
  add constraint pickup_task_task_status_check check (
    task_status in ('assigned', 'en_route', 'arrived',
      'awaiting_customer', 'completed', 'cancelled')
  );

create table if not exists public.pickup_inspection (
  pickup_task_id uuid primary key references public.pickup_task(pickup_task_id),
  booking_id uuid not null unique references public.booking_appointment(booking_id),
  condition_answers jsonb not null,
  battery_health_pct smallint check (battery_health_pct between 0 and 100),
  inspection_report text not null check (length(trim(inspection_report)) between 20 and 2000),
  proposed_price numeric(10,2) not null check (proposed_price > 0),
  proof_image_url text not null,
  offer_status text not null default 'pending_customer'
    check (offer_status in ('pending_customer', 'accepted', 'declined')),
  decline_reason text,
  inspected_at timestamptz not null default now(),
  responded_at timestamptz
);
create table if not exists public.collection_feedback (
  booking_id uuid primary key references public.booking_appointment(booking_id),
  process_rating smallint not null check (process_rating between 1 and 5),
  collector_rating smallint not null check (collector_rating between 1 and 5),
  comment text check (comment is null or length(comment) <= 1000),
  created_at timestamptz not null default now()
);

alter table public.pickup_inspection enable row level security;
alter table public.collection_feedback enable row level security;
drop policy if exists "Participants read pickup inspection" on public.pickup_inspection;
create policy "Participants read pickup inspection" on public.pickup_inspection
for select to authenticated using (
  public.current_app_role() = 'admin'::public.app_role or
  exists (
    select 1 from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    where b.booking_id = pickup_inspection.booking_id
      and c.user_id = auth.uid()
  ) or exists (
    select 1 from public.pickup_task t
    join public.collector c on c.collector_id = t.collector_id
    where t.pickup_task_id = pickup_inspection.pickup_task_id
      and c.user_id = auth.uid()
  )
);
drop policy if exists "Participants read collection feedback" on public.collection_feedback;
create policy "Participants read collection feedback" on public.collection_feedback
for select to authenticated using (
  public.current_app_role() = 'admin'::public.app_role or
  exists (
    select 1 from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    where b.booking_id = collection_feedback.booking_id
      and c.user_id = auth.uid()
  ) or exists (
    select 1 from public.pickup_task t
    join public.collector c on c.collector_id = t.collector_id
    where t.booking_id = collection_feedback.booking_id
      and c.user_id = auth.uid()
  )
);
revoke all on public.pickup_inspection, public.collection_feedback
  from public, anon, authenticated;
grant select on public.pickup_inspection, public.collection_feedback
  to authenticated;

drop policy if exists "Customers read own pickup proofs" on storage.objects;
create policy "Customers read own pickup proofs" on storage.objects
for select to authenticated using (
  bucket_id = 'ecocycle-pickup-proofs'
  and public.current_app_role() = 'customer'::public.app_role
  and exists (
    select 1 from public.pickup_inspection i
    join public.booking_appointment b on b.booking_id = i.booking_id
    join public.customer c on c.customer_id = b.customer_id
    where i.proof_image_url = storage.objects.name
      and c.user_id = auth.uid()
  )
);

-- Retire the old photo-only completion path. Existing journeys still use
-- this RPC for assigned -> en_route -> arrived transitions.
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
  if p_proof_image_url is not null or not (
      (previous_status = 'assigned' and p_next_status = 'en_route') or
      (previous_status = 'en_route' and p_next_status = 'arrived')
    ) then
    raise exception 'Complete pickup steps in order, then submit an inspection.';
  end if;
  update public.pickup_task set task_status = p_next_status,
    started_at = case when p_next_status = 'en_route' then now() else started_at end
  where pickup_task_id = p_pickup_task_id;
  update public.booking_appointment set booking_status = p_next_status
  where booking_id = linked_booking;
end;
$$;

create or replace function public.collector_submit_inspection(
  p_pickup_task_id uuid, p_condition_answers jsonb,
  p_battery_health_pct integer, p_inspection_report text,
  p_proposed_price numeric, p_proof_image_url text
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_booking uuid;
declare current_status text;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select t.booking_id, t.task_status into target_booking, current_status
  from public.pickup_task t join public.collector c on c.collector_id = t.collector_id
  where t.pickup_task_id = p_pickup_task_id and c.user_id = auth.uid()
  for update of t;
  if current_status is distinct from 'arrived' then
    raise exception 'Mark arrival before submitting an inspection.';
  end if;
  if not exists (select 1 from public.booking_appointment b
      where b.booking_id = target_booking and b.booking_status = 'arrived') then
    raise exception 'This booking is not ready for inspection.';
  end if;
  if p_inspection_report is null or
      length(trim(p_inspection_report)) not between 20 and 2000 or
      p_proposed_price is null or p_proposed_price <= 0 or
      p_proposed_price > 99999999.99 or
      (p_battery_health_pct is not null and
       p_battery_health_pct not between 0 and 100) then
    raise exception 'Enter a valid inspection report and buyback price.';
  end if;
  if p_condition_answers is null or
      coalesce(jsonb_typeof(p_condition_answers), '') <> 'object'
      or coalesce(jsonb_typeof(p_condition_answers->'unlocked'), '') <> 'boolean'
      or coalesce(p_condition_answers->>'screen_condition', '') not in
        ('flawless', 'minor_scratches', 'heavy_scratches', 'cracked', 'not_working')
      or coalesce(p_condition_answers->>'body_condition', '') not in
        ('flawless', 'minor_scratches', 'heavy_scratches', 'dented', 'cracked')
      or coalesce(p_condition_answers->>'battery', '') not in ('healthy', 'reduced', 'weak')
      or coalesce(jsonb_typeof(p_condition_answers->'biometric_ok'), '') <> 'boolean'
      or coalesce(jsonb_typeof(p_condition_answers->'core_functions_ok'), '') <> 'boolean'
      or coalesce(jsonb_typeof(p_condition_answers->'cameras_ok'), '') <> 'boolean'
      or coalesce(jsonb_typeof(p_condition_answers->'issues'), '') <> 'array' then
    raise exception 'Complete every on-site condition check.';
  end if;
  if exists (select 1 from jsonb_array_elements_text(p_condition_answers->'issues') issue
      where issue not in ('swollen_battery', 'liquid_damage', 'no_power',
        'non_genuine_parts', 'rooted')) then
    raise exception 'Invalid inspection issue.';
  end if;
  if p_proof_image_url is null or
      p_proof_image_url not like auth.uid()::text || '/' || p_pickup_task_id::text || '/%.jpg' or
      not exists (select 1 from storage.objects
        where bucket_id = 'ecocycle-pickup-proofs' and name = p_proof_image_url) then
    raise exception 'Upload the on-site device photo first.';
  end if;
  insert into public.pickup_inspection (
    pickup_task_id, booking_id, condition_answers, battery_health_pct,
    inspection_report, proposed_price, proof_image_url
  ) values (
    p_pickup_task_id, target_booking, p_condition_answers,
    p_battery_health_pct, trim(p_inspection_report),
    p_proposed_price, p_proof_image_url
  );
  update public.pickup_task set task_status = 'awaiting_customer',
    proof_image_url = p_proof_image_url where pickup_task_id = p_pickup_task_id;
  update public.booking_appointment set booking_status = 'awaiting_customer'
  where booking_id = target_booking;
end;
$$;

create or replace function public.customer_respond_inspection(
  p_booking_id uuid, p_accept boolean, p_decline_reason text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_item uuid;
declare target_task uuid;
declare target_price numeric;
declare target_appraisal uuid;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  select b.item_id, t.pickup_task_id into target_item, target_task
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  join public.pickup_task t on t.booking_id = b.booking_id
  where b.booking_id = p_booking_id and c.user_id = auth.uid()
    and b.booking_status = 'awaiting_customer'
    and t.task_status = 'awaiting_customer'
  for update of b, t;
  if target_task is null then raise exception 'No offer awaiting your decision.'; end if;
  select proposed_price into target_price from public.pickup_inspection
  where pickup_task_id = target_task and offer_status = 'pending_customer'
  for update;
  if target_price is null then raise exception 'This offer was already answered.'; end if;
  if p_accept is null then raise exception 'Choose whether to accept the offer.'; end if;
  if not p_accept and (p_decline_reason is null or
      length(trim(p_decline_reason)) not between 10 and 500) then
    raise exception 'Enter a reason for declining (10-500 characters).';
  end if;
  if p_accept then
    select appraisal_id into target_appraisal from public.price_appraisal
    where item_id = target_item order by appraised_at desc limit 1 for update;
    if target_appraisal is null then raise exception 'Appraisal not found.'; end if;
    update public.price_appraisal set final_price = target_price,
      appraisal_status = 'confirmed' where appraisal_id = target_appraisal;
    update public.pickup_inspection set offer_status = 'accepted',
      responded_at = now() where pickup_task_id = target_task;
    update public.pickup_task set task_status = 'completed',
      completed_at = now() where pickup_task_id = target_task;
    update public.booking_appointment set booking_status = 'completed'
    where booking_id = p_booking_id;
  else
    update public.pickup_inspection set offer_status = 'declined',
      decline_reason = trim(p_decline_reason), responded_at = now()
    where pickup_task_id = target_task;
    update public.pickup_task set task_status = 'cancelled'
    where pickup_task_id = target_task;
    update public.booking_appointment set booking_status = 'cancelled'
    where booking_id = p_booking_id;
  end if;
end;
$$;

create or replace function public.customer_rate_collection(
  p_booking_id uuid, p_process_rating integer,
  p_collector_rating integer, p_comment text default null
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  if p_process_rating is null or p_collector_rating is null or
      p_process_rating not between 1 and 5 or
      p_collector_rating not between 1 and 5 or
      length(coalesce(p_comment, '')) > 1000 then
    raise exception 'Select two ratings from 1 to 5.';
  end if;
  if not exists (
    select 1 from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    join public.pickup_inspection i on i.booking_id = b.booking_id
    where b.booking_id = p_booking_id and c.user_id = auth.uid()
      and i.offer_status in ('accepted', 'declined')
      and b.booking_status in ('completed', 'cancelled')
  ) then raise exception 'Rate the visit after deciding on the offer.'; end if;
  insert into public.collection_feedback (
    booking_id, process_rating, collector_rating, comment
  ) values (
    p_booking_id, p_process_rating, p_collector_rating,
    nullif(trim(p_comment), '')
  );
exception when unique_violation then
  raise exception 'This visit has already been rated.';
end;
$$;

create or replace function public.customer_collection_review(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  select jsonb_build_object(
    'booking_id', b.booking_id, 'booking_status', b.booking_status,
    'device_name', trim(e.brand || ' ' || e.model || ' ' || e.capacity),
    'estimated_price', a.estimated_price,
    'collector_name', cp.display_name,
    'condition_answers', i.condition_answers,
    'battery_health_pct', i.battery_health_pct,
    'inspection_report', i.inspection_report,
    'proposed_price', i.proposed_price,
    'proof_image_url', i.proof_image_url,
    'offer_status', i.offer_status,
    'decline_reason', i.decline_reason,
    'inspected_at', i.inspected_at,
    'responded_at', i.responded_at,
    'process_rating', f.process_rating,
    'collector_rating', f.collector_rating,
    'rating_comment', f.comment
  ) into result
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  join public.e_waste_item e on e.item_id = b.item_id
  join public.pickup_inspection i on i.booking_id = b.booking_id
  join public.pickup_task t on t.pickup_task_id = i.pickup_task_id
  join public.collector col on col.collector_id = t.collector_id
  join public.profiles cp on cp.id = col.user_id
  left join lateral (select pa.estimated_price from public.price_appraisal pa
    where pa.item_id = b.item_id order by pa.appraised_at desc limit 1) a on true
  left join public.collection_feedback f on f.booking_id = b.booking_id
  where b.booking_id = p_booking_id and c.user_id = auth.uid();
  return result;
end;
$$;

-- The final price accepted by the customer must not be silently overwritten.
-- The older appraisal migration granted direct column updates. Final-price
-- changes now pass through SECURITY DEFINER workflow functions only.
revoke update(final_price, appraisal_status, admin_note)
  on public.price_appraisal from authenticated;
drop policy if exists "Admins finalize appraisals" on public.price_appraisal;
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
  if exists (select 1 from public.pickup_inspection
      where booking_id = p_booking_id and offer_status = 'accepted') then
    raise exception 'Customer-confirmed prices cannot be changed here.';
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
  update public.booking_appointment set booking_status = 'completed'
  where booking_id = p_booking_id;
end;
$$;

-- Include the new states in the existing GPS cleanup trigger.
create or replace function public.end_pickup_tracking_on_booking_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.booking_status in ('awaiting_customer', 'completed', 'cancelled', 'rejected') then
    update public.pickup_tracking set
      latitude = null, longitude = null, accuracy_m = null,
      sampled_at = null, updated_at = now(), sharing_active = false
    where booking_id = new.booking_id;
  end if;
  return new;
end;
$$;

-- Staff cards receive only inspection summary fields; customers use the
-- dedicated ownership-checked review RPC for the full report.
create or replace function public.home_collection_jobs()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare actor_role public.app_role := public.current_app_role();
declare result jsonb;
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
    'device_name', trim(e.brand || ' ' || e.model || ' ' || e.capacity),
    'estimated_price', a.estimated_price, 'final_price', a.final_price,
    'pickup_task_id', t.pickup_task_id, 'collector_id', t.collector_id,
    'task_status', t.task_status, 'started_at', t.started_at,
    'completed_at', t.completed_at, 'proof_image_url', t.proof_image_url,
    'collector_name', cp.display_name,
    'inspection_status', i.offer_status, 'proposed_price', i.proposed_price,
    'inspection_report', i.inspection_report,
    'decline_reason', i.decline_reason,
    'process_rating', f.process_rating, 'collector_rating', f.collector_rating
  ) order by b.pickup_date desc, b.pickup_time, b.created_at desc), '[]'::jsonb)
  into result
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  join public.profiles p on p.id = c.user_id
  join public.e_waste_item e on e.item_id = b.item_id
  left join lateral (
    select pa.estimated_price, pa.final_price from public.price_appraisal pa
    where pa.item_id = b.item_id order by pa.appraised_at desc limit 1
  ) a on true
  left join public.pickup_task t on t.booking_id = b.booking_id
  left join public.collector col on col.collector_id = t.collector_id
  left join public.profiles cp on cp.id = col.user_id
  left join public.pickup_inspection i on i.booking_id = b.booking_id
  left join public.collection_feedback f on f.booking_id = b.booking_id
  where actor_role = 'admin' or
    (actor_role = 'collector' and col.user_id = auth.uid());
  return result;
end;
$$;

revoke execute on function public.collector_submit_inspection(
  uuid, jsonb, integer, text, numeric, text) from public, anon;
revoke execute on function public.customer_respond_inspection(
  uuid, boolean, text) from public, anon;
revoke execute on function public.customer_rate_collection(
  uuid, integer, integer, text) from public, anon;
revoke execute on function public.customer_collection_review(uuid)
  from public, anon;
grant execute on function public.collector_submit_inspection(
  uuid, jsonb, integer, text, numeric, text) to authenticated;
grant execute on function public.customer_respond_inspection(
  uuid, boolean, text) to authenticated;
grant execute on function public.customer_rate_collection(
  uuid, integer, integer, text) to authenticated;
grant execute on function public.customer_collection_review(uuid)
  to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
    and not exists (select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public'
        and tablename = 'pickup_inspection') then
    alter publication supabase_realtime add table public.pickup_inspection;
  end if;
end $$;
notify pgrst, 'reload schema';
commit;
