-- Run after onsite_collection_setup.sql. Preserve all Project 1 section 4.2.2 fields.
begin;

alter table public.pickup_task add column if not exists arrived_at timestamptz;
alter table public.booking_appointment add column if not exists
  rescheduled_from_booking_id uuid references public.booking_appointment(booking_id);
alter table public.booking_appointment
  drop constraint if exists booking_appointment_booking_status_check;
alter table public.booking_appointment
  add constraint booking_appointment_booking_status_check check (
    booking_status in ('pending', 'confirmed', 'assigned', 'en_route',
      'arrived', 'awaiting_customer', 'exception_review', 'completed',
      'cancelled', 'rejected')
  );
alter table public.pickup_task
  drop constraint if exists pickup_task_task_status_check;
alter table public.pickup_task
  add constraint pickup_task_task_status_check check (
    task_status in ('assigned', 'en_route', 'arrived', 'awaiting_customer',
      'exception_review', 'completed', 'cancelled')
  );

create table if not exists public.pickup_exception (
  exception_id uuid primary key default gen_random_uuid(),
  booking_id uuid not null unique references public.booking_appointment(booking_id),
  pickup_task_id uuid not null unique references public.pickup_task(pickup_task_id),
  reported_by uuid not null references public.profiles(id),
  reason_code text not null check (reason_code in
    ('customer_refused', 'no_show', 'address_unreachable', 'customer_cancelled')),
  collector_note text,
  customer_note text,
  reported_at timestamptz not null default now(),
  gps_lat double precision,
  gps_lng double precision,
  gps_accuracy_m double precision,
  gps_sampled_at timestamptz,
  distance_to_pickup_m double precision,
  case_status text not null default 'awaiting_customer'
    check (case_status in ('awaiting_customer', 'disputed', 'closed')),
  customer_response text check (customer_response in ('confirm', 'dispute')),
  customer_responded_at timestamptz,
  resolution text check (resolution in
    ('customer_cancelled', 'customer_confirmed', 'admin_no_show',
     'admin_not_customer_fault', 'admin_mutual_cancellation')),
  admin_note text,
  resolved_by uuid references public.profiles(id),
  resolved_at timestamptz,
  rebooked_booking_id uuid unique references public.booking_appointment(booking_id),
  constraint pickup_exception_gps_pair check (
    (gps_lat is null and gps_lng is null and gps_accuracy_m is null and gps_sampled_at is null)
    or (gps_lat between -90 and 90 and gps_lng between -180 and 180
      and gps_accuracy_m between 0 and 100 and gps_sampled_at is not null)
  )
);
create table if not exists public.pickup_contact_attempt (
  attempt_id uuid primary key default gen_random_uuid(),
  pickup_task_id uuid not null references public.pickup_task(pickup_task_id),
  actor_user_id uuid not null references public.profiles(id),
  method text not null check (method in ('call', 'message', 'doorbell')),
  attempted_at timestamptz not null default now()
);
create index if not exists pickup_contact_attempt_task_time_idx
  on public.pickup_contact_attempt(pickup_task_id, attempted_at);

alter table public.pickup_exception enable row level security;
alter table public.pickup_contact_attempt enable row level security;
drop policy if exists "Pickup participants read exception" on public.pickup_exception;
create policy "Pickup participants read exception" on public.pickup_exception
for select to authenticated using (
  public.current_app_role() = 'admin'::public.app_role or
  exists (select 1 from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    where b.booking_id = pickup_exception.booking_id and c.user_id = auth.uid()) or
  exists (select 1 from public.pickup_task t
    join public.collector c on c.collector_id = t.collector_id
    where t.pickup_task_id = pickup_exception.pickup_task_id
      and c.user_id = auth.uid())
);
drop policy if exists "Pickup participants read contact attempts" on public.pickup_contact_attempt;
create policy "Pickup participants read contact attempts" on public.pickup_contact_attempt
for select to authenticated using (
  public.current_app_role() = 'admin'::public.app_role or
  exists (select 1 from public.pickup_task t
    join public.collector c on c.collector_id = t.collector_id
    where t.pickup_task_id = pickup_contact_attempt.pickup_task_id
      and c.user_id = auth.uid()) or
  exists (select 1 from public.pickup_task t
    join public.booking_appointment b on b.booking_id = t.booking_id
    join public.customer c on c.customer_id = b.customer_id
    where t.pickup_task_id = pickup_contact_attempt.pickup_task_id
      and c.user_id = auth.uid())
);
revoke all on public.pickup_exception, public.pickup_contact_attempt
  from public, anon, authenticated;
grant select on public.pickup_exception, public.pickup_contact_attempt
  to authenticated;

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
    started_at = case when p_next_status = 'en_route' then now() else started_at end,
    arrived_at = case when p_next_status = 'arrived' then now() else arrived_at end
  where pickup_task_id = p_pickup_task_id;
  update public.booking_appointment set booking_status = p_next_status
  where booking_id = linked_booking;
end;
$$;

create or replace function public.collector_log_contact_attempt(
  p_pickup_task_id uuid, p_method text
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role or
      p_method not in ('call', 'message', 'doorbell') then
    raise exception 'Active collector and a valid contact method required.';
  end if;
  if not exists (select 1 from public.pickup_task t
    join public.collector c on c.collector_id = t.collector_id
    join public.booking_appointment b on b.booking_id = t.booking_id
    where t.pickup_task_id = p_pickup_task_id and c.user_id = auth.uid()
      and t.task_status = 'arrived' and b.booking_status = 'arrived'
    for update of t) then
    raise exception 'Contact attempts can only be logged after arrival.';
  end if;
  insert into public.pickup_contact_attempt(pickup_task_id, actor_user_id, method)
  values (p_pickup_task_id, auth.uid(), p_method);
end;
$$;

create or replace function public.collector_report_pickup_exception(
  p_pickup_task_id uuid, p_reason_code text, p_collector_note text,
  p_gps_lat double precision, p_gps_lng double precision,
  p_gps_accuracy_m double precision, p_gps_sampled_at timestamptz
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_booking uuid;
declare arrived_time timestamptz;
declare pickup_lat double precision;
declare pickup_lng double precision;
declare attempt_count integer;
declare first_attempt timestamptz;
declare last_attempt timestamptz;
declare distance_m double precision;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select t.booking_id, t.arrived_at, b.pickup_lat, b.pickup_lng
  into target_booking, arrived_time, pickup_lat, pickup_lng
  from public.pickup_task t join public.collector c on c.collector_id = t.collector_id
  join public.booking_appointment b on b.booking_id = t.booking_id
  where t.pickup_task_id = p_pickup_task_id and c.user_id = auth.uid()
    and t.task_status = 'arrived' and b.booking_status = 'arrived'
  for update of t, b;
  if target_booking is null then raise exception 'Arrived pickup not found.'; end if;
  if exists (select 1 from public.pickup_inspection i
      where i.pickup_task_id = p_pickup_task_id) then
    raise exception 'Inspection already submitted.';
  end if;
  if p_reason_code not in ('customer_refused', 'no_show', 'address_unreachable')
      or p_collector_note is null or
      length(trim(p_collector_note)) not between 10 and 1000 then
    raise exception 'Choose a reason and describe what happened (10-1000 characters).';
  end if;
  if p_gps_lat is null or p_gps_lng is null or
      p_gps_lat not between -90 and 90 or p_gps_lng not between -180 and 180 or
      p_gps_accuracy_m is null or p_gps_accuracy_m not between 0 and 100 or
      p_gps_sampled_at is null or
      p_gps_sampled_at not between now() - interval '2 minutes'
                           and now() + interval '2 minutes' then
    raise exception 'A recent GPS reading within 100 m accuracy is required.';
  end if;
  if pickup_lat is not null and pickup_lng is not null then
    distance_m := 12742000 * asin(sqrt(least(1.0,
      power(sin(radians(p_gps_lat - pickup_lat) / 2), 2) +
      cos(radians(pickup_lat)) * cos(radians(p_gps_lat)) *
      power(sin(radians(p_gps_lng - pickup_lng) / 2), 2)
    )));
  end if;
  if p_reason_code in ('no_show', 'customer_refused') and
      (distance_m is null or distance_m > 250) then
    raise exception 'A pickup pin and GPS within 250 m are required for this report.';
  end if;
  if p_reason_code = 'no_show' then
    if arrived_time is null or now() < arrived_time + interval '10 minutes' then
      raise exception 'Wait at least 10 minutes after marking arrival.';
    end if;
    select count(*), min(attempted_at), max(attempted_at)
    into attempt_count, first_attempt, last_attempt
    from public.pickup_contact_attempt where pickup_task_id = p_pickup_task_id;
    if attempt_count < 2 or last_attempt - first_attempt < interval '3 minutes' then
      raise exception 'Log two contact attempts at least 3 minutes apart.';
    end if;
  end if;
  insert into public.pickup_exception (
    booking_id, pickup_task_id, reported_by, reason_code, collector_note,
    gps_lat, gps_lng, gps_accuracy_m, gps_sampled_at, distance_to_pickup_m
  ) values (
    target_booking, p_pickup_task_id, auth.uid(), p_reason_code,
    trim(p_collector_note), p_gps_lat, p_gps_lng, p_gps_accuracy_m,
    p_gps_sampled_at, distance_m
  );
  update public.pickup_task set task_status = 'exception_review'
  where pickup_task_id = p_pickup_task_id;
  update public.booking_appointment set booking_status = 'exception_review'
  where booking_id = target_booking;
end;
$$;

create or replace function public.customer_cancel_before_inspection(
  p_booking_id uuid, p_reason text
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_task uuid;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  if p_reason is null or length(trim(p_reason)) not between 10 and 500 then
    raise exception 'Enter a reason for cancellation (10-500 characters).';
  end if;
  select t.pickup_task_id into target_task
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  join public.pickup_task t on t.booking_id = b.booking_id
  where b.booking_id = p_booking_id and c.user_id = auth.uid()
    and b.booking_status in ('assigned', 'en_route', 'arrived')
    and t.task_status = b.booking_status
  for update of b, t;
  if target_task is null then raise exception 'This pickup can no longer be cancelled here.'; end if;
  if exists (select 1 from public.pickup_inspection i where i.booking_id = p_booking_id)
    then raise exception 'Use the inspected offer decision instead.'; end if;
  insert into public.pickup_exception (
    booking_id, pickup_task_id, reported_by, reason_code, customer_note,
    case_status, customer_response, customer_responded_at, resolution, resolved_at
  ) values (
    p_booking_id, target_task, auth.uid(), 'customer_cancelled', trim(p_reason),
    'closed', 'confirm', now(), 'customer_cancelled', now()
  );
  update public.pickup_task set task_status = 'cancelled'
  where pickup_task_id = target_task;
  update public.booking_appointment set booking_status = 'cancelled'
  where booking_id = p_booking_id;
end;
$$;

create or replace function public.customer_respond_pickup_exception(
  p_booking_id uuid, p_action text, p_note text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_task uuid;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  if p_action not in ('confirm', 'dispute') then
    raise exception 'Choose confirm or dispute.';
  end if;
  if p_action = 'dispute' and (p_note is null or
      length(trim(p_note)) not between 10 and 1000) then
    raise exception 'Explain your dispute (10-1000 characters).';
  end if;
  select e.pickup_task_id into target_task
  from public.pickup_exception e
  join public.booking_appointment b on b.booking_id = e.booking_id
  join public.customer c on c.customer_id = b.customer_id
  where e.booking_id = p_booking_id and c.user_id = auth.uid()
    and e.case_status = 'awaiting_customer' and b.booking_status = 'exception_review'
  for update of e, b;
  if target_task is null then raise exception 'No exception awaits your response.'; end if;
  if p_action = 'dispute' then
    update public.pickup_exception set case_status = 'disputed',
      customer_response = 'dispute', customer_note = trim(p_note),
      customer_responded_at = now()
    where booking_id = p_booking_id;
    -- Publish a booking update so the staff's existing Realtime stream refreshes.
    update public.booking_appointment set booking_status = 'exception_review'
    where booking_id = p_booking_id;
    update public.pickup_task set task_status = 'exception_review'
    where pickup_task_id = target_task;
  else
    update public.pickup_exception set case_status = 'closed',
      customer_response = 'confirm', customer_responded_at = now(),
      resolution = 'customer_confirmed', resolved_at = now()
    where booking_id = p_booking_id;
    update public.pickup_task set task_status = 'cancelled'
    where pickup_task_id = target_task;
    update public.booking_appointment set booking_status = 'cancelled'
    where booking_id = p_booking_id;
  end if;
end;
$$;

create or replace function public.admin_resolve_pickup_exception(
  p_booking_id uuid, p_finding text, p_admin_note text
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_task uuid;
declare reported_reason text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_finding not in ('admin_no_show', 'admin_not_customer_fault',
      'admin_mutual_cancellation') or p_admin_note is null or
      length(trim(p_admin_note)) not between 10 and 1000 then
    raise exception 'Choose a finding and give a reason (10-1000 characters).';
  end if;
  select e.pickup_task_id, e.reason_code into target_task, reported_reason
  from public.pickup_exception e
  join public.booking_appointment b on b.booking_id = e.booking_id
  where e.booking_id = p_booking_id and b.booking_status = 'exception_review'
    and (e.case_status = 'disputed' or
      (e.case_status = 'awaiting_customer' and
       e.reported_at <= now() - interval '24 hours'))
  for update of e, b;
  if target_task is null then
    raise exception 'Wait for the customer response or the 24-hour review period.';
  end if;
  if p_finding = 'admin_no_show' and reported_reason <> 'no_show' then
    raise exception 'A no-show finding requires a no-answer report.';
  end if;
  update public.pickup_exception set case_status = 'closed',
    resolution = p_finding, admin_note = trim(p_admin_note),
    resolved_by = auth.uid(), resolved_at = now()
  where booking_id = p_booking_id;
  update public.pickup_task set task_status = 'cancelled'
  where pickup_task_id = target_task;
  update public.booking_appointment set booking_status = 'cancelled'
  where booking_id = p_booking_id;
end;
$$;

create or replace function public.customer_rebook_pickup_exception(
  p_booking_id uuid, p_pickup_address text, p_pickup_lat double precision,
  p_pickup_lng double precision, p_pickup_date date, p_pickup_time text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare target_item uuid;
declare new_booking uuid;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  if p_pickup_lat is null or p_pickup_lng is null or
      p_pickup_lat not between -90 and 90 or p_pickup_lng not between -180 and 180 then
    raise exception 'Choose a valid new pickup point.';
  end if;
  select b.item_id into target_item
  from public.pickup_exception e
  join public.booking_appointment b on b.booking_id = e.booking_id
  join public.customer c on c.customer_id = b.customer_id
  where e.booking_id = p_booking_id and c.user_id = auth.uid()
    and e.case_status = 'closed' and e.rebooked_booking_id is null
    and b.booking_status = 'cancelled'
  for update of e, b;
  if target_item is null then raise exception 'This visit cannot be rebooked.'; end if;
  new_booking := private.create_customer_booking(
    target_item, p_pickup_address, p_pickup_date, p_pickup_time
  );
  update public.booking_appointment set pickup_lat = p_pickup_lat,
    pickup_lng = p_pickup_lng, rescheduled_from_booking_id = p_booking_id
  where booking_id = new_booking;
  update public.pickup_exception set rebooked_booking_id = new_booking
  where booking_id = p_booking_id;
  return new_booking;
end;
$$;

create or replace function public.customer_pickup_exception_details(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  select jsonb_build_object(
    'booking_id', b.booking_id, 'booking_status', b.booking_status,
    'pickup_task_id', e.pickup_task_id, 'reason_code', e.reason_code,
    'collector_note', e.collector_note, 'customer_note', e.customer_note,
    'reported_at', e.reported_at, 'case_status', e.case_status,
    'customer_response', e.customer_response, 'customer_responded_at', e.customer_responded_at,
    'resolution', e.resolution, 'admin_note', e.admin_note,
    'resolved_at', e.resolved_at, 'rebooked_booking_id', e.rebooked_booking_id,
    'pickup_address', b.pickup_address, 'pickup_lat', b.pickup_lat,
    'pickup_lng', b.pickup_lng, 'device_name', trim(i.brand || ' ' || i.model || ' ' || i.capacity),
    'gps_accuracy_m', e.gps_accuracy_m, 'distance_to_pickup_m', e.distance_to_pickup_m,
    'contact_attempts', coalesce((select jsonb_agg(jsonb_build_object(
      'method', ca.method, 'attempted_at', ca.attempted_at)
      order by ca.attempted_at) from public.pickup_contact_attempt ca
      where ca.pickup_task_id = e.pickup_task_id), '[]'::jsonb),
    'process_rating', f.process_rating, 'collector_rating', f.collector_rating,
    'rating_comment', f.comment
  ) into result
  from public.pickup_exception e
  join public.booking_appointment b on b.booking_id = e.booking_id
  join public.customer c on c.customer_id = b.customer_id
  join public.e_waste_item i on i.item_id = b.item_id
  left join public.collection_feedback f on f.booking_id = b.booking_id
  where e.booking_id = p_booking_id and c.user_id = auth.uid();
  return result;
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
      p_process_rating not between 1 and 5 or p_collector_rating not between 1 and 5 or
      length(coalesce(p_comment, '')) > 1000 then
    raise exception 'Select two ratings from 1 to 5.';
  end if;
  if not exists (select 1 from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    where b.booking_id = p_booking_id and c.user_id = auth.uid()
      and ((b.booking_status = 'completed' and exists
        (select 1 from public.pickup_inspection i where i.booking_id = b.booking_id
          and i.offer_status = 'accepted')) or
        (b.booking_status = 'cancelled' and (exists
          (select 1 from public.pickup_inspection i where i.booking_id = b.booking_id
            and i.offer_status = 'declined') or exists
          (select 1 from public.pickup_exception e where e.booking_id = b.booking_id
            and e.case_status = 'closed'
            and e.reason_code <> 'customer_cancelled'))))) then
    raise exception 'Rate the visit after it is closed.';
  end if;
  insert into public.collection_feedback(booking_id, process_rating, collector_rating, comment)
  values (p_booking_id, p_process_rating, p_collector_rating,
    nullif(trim(p_comment), ''));
exception when unique_violation then
  raise exception 'This visit has already been rated.';
end;
$$;

create or replace function public.end_pickup_tracking_on_booking_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.booking_status in ('awaiting_customer', 'exception_review',
      'completed', 'cancelled', 'rejected') then
    update public.pickup_tracking set latitude = null, longitude = null,
      accuracy_m = null, sampled_at = null, updated_at = now(), sharing_active = false
    where booking_id = new.booking_id;
  end if;
  return new;
end;
$$;

revoke execute on function public.collector_log_contact_attempt(uuid, text)
  from public, anon;
revoke execute on function public.collector_report_pickup_exception(
  uuid, text, text, double precision, double precision,
  double precision, timestamptz) from public, anon;
revoke execute on function public.customer_cancel_before_inspection(uuid, text)
  from public, anon;
revoke execute on function public.customer_respond_pickup_exception(uuid, text, text)
  from public, anon;
revoke execute on function public.admin_resolve_pickup_exception(uuid, text, text)
  from public, anon;
revoke execute on function public.customer_rebook_pickup_exception(
  uuid, text, double precision, double precision, date, text) from public, anon;
revoke execute on function public.customer_pickup_exception_details(uuid)
  from public, anon;
grant execute on function public.collector_log_contact_attempt(uuid, text)
  to authenticated;
grant execute on function public.collector_report_pickup_exception(
  uuid, text, text, double precision, double precision,
  double precision, timestamptz) to authenticated;
grant execute on function public.customer_cancel_before_inspection(uuid, text)
  to authenticated;
grant execute on function public.customer_respond_pickup_exception(uuid, text, text)
  to authenticated;
grant execute on function public.admin_resolve_pickup_exception(uuid, text, text)
  to authenticated;
grant execute on function public.customer_rebook_pickup_exception(
  uuid, text, double precision, double precision, date, text) to authenticated;
grant execute on function public.customer_pickup_exception_details(uuid)
  to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
    and not exists (select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public'
        and tablename = 'pickup_exception') then
    alter publication supabase_realtime add table public.pickup_exception;
  end if;
end $$;
notify pgrst, 'reload schema';
commit;
