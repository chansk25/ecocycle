-- Run after live_tracking_setup.sql, onsite_collection_setup.sql,
-- pickup_exception_setup.sql and marketplace_setup.sql. Run this file LAST:
-- re-running pickup_exception_setup.sql afterwards would restore the old
-- collector_advance_pickup that allowed arrival without a GPS check.
-- Every Project 1 section 4.2.2 attribute is kept; this file only adds.
-- Re-running is safe.
begin;

-- 1. Every GPS sample the Collector's device reports while sharing.
create table if not exists public.pickup_tracking_point (
  point_id bigint generated always as identity primary key,
  pickup_task_id uuid not null
    references public.pickup_task(pickup_task_id) on delete cascade,
  booking_id uuid not null
    references public.booking_appointment(booking_id) on delete cascade,
  latitude double precision not null check (latitude between -90 and 90),
  longitude double precision not null check (longitude between -180 and 180),
  accuracy_m double precision not null check (accuracy_m between 0 and 1000),
  sampled_at timestamptz not null,
  received_at timestamptz not null default now(),
  constraint pickup_tracking_point_unique_sample
    unique (pickup_task_id, sampled_at)
);
create index if not exists pickup_tracking_point_task_time_idx
  on public.pickup_tracking_point(pickup_task_id, sampled_at);

alter table public.pickup_tracking_point enable row level security;
drop policy if exists "Staff read pickup tracking points"
  on public.pickup_tracking_point;
create policy "Staff read pickup tracking points"
on public.pickup_tracking_point for select to authenticated using (
  public.current_app_role() = 'admin'::public.app_role or
  (public.current_app_role() = 'collector'::public.app_role and exists (
    select 1 from public.pickup_task t
    join public.collector c on c.collector_id = t.collector_id
    where t.pickup_task_id = pickup_tracking_point.pickup_task_id
      and c.user_id = auth.uid()
  ))
);
revoke all on public.pickup_tracking_point from public, anon, authenticated;
grant select on public.pickup_tracking_point to authenticated;

-- 2. How each arrival was verified (additions to pickup_task).
alter table public.pickup_task
  add column if not exists arrival_method text;
alter table public.pickup_task
  add column if not exists arrival_distance_m double precision;
alter table public.pickup_task
  add column if not exists arrival_accuracy_m double precision;
alter table public.pickup_task
  drop constraint if exists pickup_task_arrival_method_valid;
alter table public.pickup_task
  add constraint pickup_task_arrival_method_valid
  check (arrival_method is null or arrival_method in ('gps', 'demo'));

-- 3. Server switch for the debug-build demo buttons ("Demo: mark arrival"
--    and "Demo: submit report"). Turn it off before real use:
--    update private.app_setting set enabled = false
--    where setting_key = 'demo_arrival';
create schema if not exists private;
create table if not exists private.app_setting (
  setting_key text primary key,
  enabled boolean not null
);
insert into private.app_setting(setting_key, enabled)
values ('demo_arrival', true)
on conflict (setting_key) do nothing;
revoke all on private.app_setting from public, anon, authenticated;

create or replace function private.distance_m(
  lat1 double precision, lng1 double precision,
  lat2 double precision, lng2 double precision
)
returns double precision language sql immutable set search_path = '' as $$
  select 12742000 * asin(sqrt(least(1.0,
    power(sin(radians(lat2 - lat1) / 2), 2) +
    cos(radians(lat1)) * cos(radians(lat2)) *
    power(sin(radians(lng2 - lng1) / 2), 2)
  )));
$$;

-- 4. Store a batch of samples and move the live point to the newest one.
create or replace function public.collector_record_pickup_locations(
  p_pickup_task_id uuid, p_points jsonb
)
returns integer language plpgsql security definer set search_path = '' as $$
declare target_booking_id uuid;
declare task_started timestamptz;
declare sample_row jsonb;
declare lat double precision;
declare lng double precision;
declare accuracy double precision;
declare sampled timestamptz;
declare newest jsonb;
declare stored integer := 0;
declare inserted integer;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  if p_points is null or jsonb_typeof(p_points) <> 'array' or
      jsonb_array_length(p_points) not between 1 and 200 then
    raise exception 'Send between 1 and 200 GPS samples.';
  end if;
  select t.booking_id, t.started_at into target_booking_id, task_started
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

  for sample_row in select value from jsonb_array_elements(p_points) loop
    lat := (sample_row->>'latitude')::double precision;
    lng := (sample_row->>'longitude')::double precision;
    accuracy := (sample_row->>'accuracy_m')::double precision;
    sampled := (sample_row->>'sampled_at')::timestamptz;
    if lat is null or lng is null or lat not between -90 and 90 or
        lng not between -180 and 180 or accuracy is null or
        accuracy not between 0 and 1000 or sampled is null or
        sampled > now() + interval '2 minutes' or
        sampled < coalesce(task_started, now()) - interval '1 minute' then
      raise exception 'A GPS sample is invalid or outside this pickup.';
    end if;
    insert into public.pickup_tracking_point(
      pickup_task_id, booking_id, latitude, longitude, accuracy_m, sampled_at
    ) values (p_pickup_task_id, target_booking_id, lat, lng, accuracy, sampled)
    on conflict (pickup_task_id, sampled_at) do nothing;
    get diagnostics inserted = row_count;
    stored := stored + inserted;
    if newest is null or sampled > (newest->>'sampled_at')::timestamptz then
      newest := sample_row;
    end if;
  end loop;

  insert into public.pickup_tracking (
    pickup_task_id, booking_id, latitude, longitude, accuracy_m,
    sampled_at, updated_at, sharing_active
  ) values (
    p_pickup_task_id, target_booking_id,
    (newest->>'latitude')::double precision,
    (newest->>'longitude')::double precision,
    (newest->>'accuracy_m')::double precision,
    (newest->>'sampled_at')::timestamptz, now(), true
  ) on conflict (pickup_task_id) do update set
    latitude = excluded.latitude, longitude = excluded.longitude,
    accuracy_m = excluded.accuracy_m, sampled_at = excluded.sampled_at,
    updated_at = now(), sharing_active = true
  where public.pickup_tracking.sampled_at is null
     or excluded.sampled_at >= public.pickup_tracking.sampled_at;
  return stored;
end;
$$;

-- Older app builds publish one point at a time; keep them in the history too.
create or replace function public.collector_publish_pickup_location(
  p_pickup_task_id uuid, p_latitude double precision,
  p_longitude double precision, p_accuracy_m double precision,
  p_sampled_at timestamptz
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.collector_record_pickup_locations(
    p_pickup_task_id,
    jsonb_build_array(jsonb_build_object(
      'latitude', p_latitude, 'longitude', p_longitude,
      'accuracy_m', p_accuracy_m, 'sampled_at', p_sampled_at
    ))
  );
end;
$$;

-- 5. Arrival is verified by the server, not only by the app.
create or replace function public.collector_mark_arrival(
  p_pickup_task_id uuid,
  p_latitude double precision default null,
  p_longitude double precision default null,
  p_accuracy_m double precision default null,
  p_sampled_at timestamptz default null,
  p_demo boolean default false
)
returns void language plpgsql security definer set search_path = '' as $$
declare previous_status text;
declare linked_booking uuid;
declare pickup_lat double precision;
declare pickup_lng double precision;
declare has_gps boolean;
declare distance double precision;
declare demo_allowed boolean;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select t.task_status, t.booking_id, b.pickup_lat, b.pickup_lng
  into previous_status, linked_booking, pickup_lat, pickup_lng
  from public.pickup_task t
  join public.collector c on c.collector_id = t.collector_id
  join public.booking_appointment b on b.booking_id = t.booking_id
  where t.pickup_task_id = p_pickup_task_id and c.user_id = auth.uid()
  for update of t, b;
  if previous_status is null then raise exception 'Assigned task not found.'; end if;
  if previous_status <> 'en_route' then
    raise exception 'Start the journey before marking arrival.';
  end if;

  has_gps := p_latitude is not null and p_longitude is not null and
    p_accuracy_m is not null and p_sampled_at is not null;
  if has_gps and (
      p_latitude not between -90 and 90 or
      p_longitude not between -180 and 180 or
      p_accuracy_m not between 0 and 1000 or
      p_sampled_at not between now() - interval '2 minutes'
                           and now() + interval '2 minutes') then
    raise exception 'A recent valid GPS reading is required.';
  end if;
  if has_gps and pickup_lat is not null and pickup_lng is not null then
    distance := private.distance_m(p_latitude, p_longitude, pickup_lat, pickup_lng);
  end if;

  if coalesce(p_demo, false) then
    select enabled into demo_allowed
    from private.app_setting where setting_key = 'demo_arrival';
    if not coalesce(demo_allowed, false) then
      raise exception 'Demo arrival is turned off on the server.';
    end if;
  else
    if pickup_lat is null or pickup_lng is null then
      raise exception 'This pickup has no map point, so arrival cannot be verified.';
    end if;
    if not has_gps or p_accuracy_m > 100 then
      raise exception 'GPS accuracy must be 100 m or better. Move outdoors and try again.';
    end if;
    if distance > 200 then
      raise exception 'You are % m from the pickup point. Arrive within 200 m.',
        round(distance);
    end if;
  end if;

  if has_gps then
    perform public.collector_record_pickup_locations(
      p_pickup_task_id,
      jsonb_build_array(jsonb_build_object(
        'latitude', p_latitude, 'longitude', p_longitude,
        'accuracy_m', p_accuracy_m, 'sampled_at', p_sampled_at
      ))
    );
  end if;
  update public.pickup_task set
    task_status = 'arrived', arrived_at = now(),
    arrival_method = case when coalesce(p_demo, false) then 'demo' else 'gps' end,
    arrival_distance_m = distance,
    arrival_accuracy_m = case when has_gps then p_accuracy_m end
  where pickup_task_id = p_pickup_task_id;
  update public.booking_appointment set booking_status = 'arrived'
  where booking_id = linked_booking;
end;
$$;

-- 6. Starting the journey stays here; arrival must use collector_mark_arrival.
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
  if p_next_status = 'arrived' then
    raise exception 'Update the app: arrival now needs a verified GPS reading.';
  end if;
  if p_proof_image_url is not null or
      not (previous_status = 'assigned' and p_next_status = 'en_route') then
    raise exception 'Complete pickup steps in order, then submit an inspection.';
  end if;
  update public.pickup_task set task_status = 'en_route', started_at = now()
  where pickup_task_id = p_pickup_task_id;
  update public.booking_appointment set booking_status = 'en_route'
  where booking_id = linked_booking;
end;
$$;

-- 7. Project 1 Table 4.9: marketplace_product.listed_at was missing.
alter table public.marketplace_product
  add column if not exists listed_at timestamptz;
update public.marketplace_product set listed_at = created_at
where listed_at is null;
alter table public.marketplace_product
  alter column listed_at set default now();
alter table public.marketplace_product
  alter column listed_at set not null;

-- 8. Visit-exception reports: same GPS rules, plus the demo switch.
--    report_method records how each Collector report was checked.
alter table public.pickup_exception
  add column if not exists report_method text;
alter table public.pickup_exception
  drop constraint if exists pickup_exception_report_method_valid;
alter table public.pickup_exception
  add constraint pickup_exception_report_method_valid
  check (report_method is null or report_method in ('gps', 'demo'));

-- The old 7-argument version must go, or PostgREST cannot choose between
-- it and the new one that has an extra defaulted argument.
drop function if exists public.collector_report_pickup_exception(
  uuid, text, text, double precision, double precision,
  double precision, timestamptz
);
create or replace function public.collector_report_pickup_exception(
  p_pickup_task_id uuid, p_reason_code text, p_collector_note text,
  p_gps_lat double precision default null,
  p_gps_lng double precision default null,
  p_gps_accuracy_m double precision default null,
  p_gps_sampled_at timestamptz default null,
  p_demo boolean default false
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
declare precise_gps boolean;
declare demo_allowed boolean;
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

  precise_gps := p_gps_lat is not null and p_gps_lng is not null and
    p_gps_lat between -90 and 90 and p_gps_lng between -180 and 180 and
    p_gps_accuracy_m is not null and p_gps_accuracy_m between 0 and 100 and
    p_gps_sampled_at is not null and
    p_gps_sampled_at between now() - interval '2 minutes'
                         and now() + interval '2 minutes';
  if precise_gps and pickup_lat is not null and pickup_lng is not null then
    distance_m := private.distance_m(p_gps_lat, p_gps_lng, pickup_lat, pickup_lng);
  end if;

  if coalesce(p_demo, false) then
    select enabled into demo_allowed
    from private.app_setting where setting_key = 'demo_arrival';
    if not coalesce(demo_allowed, false) then
      raise exception 'Demo mode is turned off on the server.';
    end if;
  else
    if not precise_gps then
      raise exception 'A recent GPS reading within 100 m accuracy is required.';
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
  end if;

  -- Store GPS evidence only when it is precise; a demo report may have none.
  insert into public.pickup_exception (
    booking_id, pickup_task_id, reported_by, reason_code, collector_note,
    gps_lat, gps_lng, gps_accuracy_m, gps_sampled_at, distance_to_pickup_m,
    report_method
  ) values (
    target_booking, p_pickup_task_id, auth.uid(), p_reason_code,
    trim(p_collector_note),
    case when precise_gps then p_gps_lat end,
    case when precise_gps then p_gps_lng end,
    case when precise_gps then p_gps_accuracy_m end,
    case when precise_gps then p_gps_sampled_at end,
    distance_m,
    case when coalesce(p_demo, false) then 'demo' else 'gps' end
  );
  update public.pickup_task set task_status = 'exception_review'
  where pickup_task_id = p_pickup_task_id;
  update public.booking_appointment set booking_status = 'exception_review'
  where booking_id = target_booking;
end;
$$;

revoke execute on function public.collector_report_pickup_exception(
  uuid, text, text, double precision, double precision,
  double precision, timestamptz, boolean
) from public, anon;
grant execute on function public.collector_report_pickup_exception(
  uuid, text, text, double precision, double precision,
  double precision, timestamptz, boolean
) to authenticated;

revoke execute on function private.distance_m(
  double precision, double precision, double precision, double precision
) from public, anon, authenticated;
revoke execute on function public.collector_record_pickup_locations(uuid, jsonb)
  from public, anon;
revoke execute on function public.collector_mark_arrival(
  uuid, double precision, double precision, double precision, timestamptz, boolean
) from public, anon;
grant execute on function public.collector_record_pickup_locations(uuid, jsonb)
  to authenticated;
grant execute on function public.collector_mark_arrival(
  uuid, double precision, double precision, double precision, timestamptz, boolean
) to authenticated;
grant execute on function public.collector_advance_pickup(uuid, text, text)
  to authenticated;
grant execute on function public.collector_publish_pickup_location(
  uuid, double precision, double precision, double precision, timestamptz
) to authenticated;

commit;
