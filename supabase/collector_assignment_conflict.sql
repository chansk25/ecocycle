-- Run after pickup_exception_setup.sql. Serializes assignments per collector.
begin;

create or replace function public.admin_assign_pickup(
  p_booking_id uuid, p_collector_id uuid
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  target_status text;
  target_date date;
  target_slot text;
  existing_status text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select b.booking_status, b.pickup_date, b.pickup_time
    into target_status, target_date, target_slot
  from public.booking_appointment b where b.booking_id = p_booking_id
  for update;
  if target_status is null or target_status not in ('confirmed', 'assigned') then
    raise exception 'Confirm the booking before assigning a collector.';
  end if;
  if target_date < (now() at time zone 'Asia/Kuala_Lumpur')::date then
    raise exception 'Cannot assign a past pickup date.';
  end if;
  -- Lock the collector row so two admin requests cannot pass the clash check
  -- concurrently for different bookings.
  perform 1 from public.collector c
    join public.profiles p on p.id = c.user_id
    where c.collector_id = p_collector_id and p.role = 'collector'
      and p.status = 'active' and c.availability_status = 'available'
      and nullif(trim(c.vehicle_no), '') is not null
      and nullif(trim(c.assigned_area), '') is not null
    for update of c;
  if not found then
    raise exception 'Choose an available collector with vehicle and area set.';
  end if;
  select t.task_status into existing_status from public.pickup_task t
    where t.booking_id = p_booking_id for update;
  if existing_status is not null and existing_status <> 'assigned' then
    raise exception 'A pickup already in progress cannot be reassigned.';
  end if;
  if exists (
    select 1 from public.pickup_task t
    join public.booking_appointment b on b.booking_id = t.booking_id
    where t.collector_id = p_collector_id
      and t.booking_id <> p_booking_id
      and b.pickup_date = target_date and b.pickup_time = target_slot
      and t.task_status in ('assigned', 'en_route', 'arrived', 'awaiting_customer')
      and b.booking_status in ('assigned', 'en_route', 'arrived', 'awaiting_customer')
  ) then
    raise exception 'Collector already has a pickup in this time slot.';
  end if;
  insert into public.pickup_task(booking_id, collector_id)
    values (p_booking_id, p_collector_id)
    on conflict (booking_id) do update set collector_id = excluded.collector_id;
  update public.booking_appointment set booking_status = 'assigned'
    where booking_id = p_booking_id;
end;
$$;

revoke execute on function public.admin_assign_pickup(uuid, uuid) from public, anon;
grant execute on function public.admin_assign_pickup(uuid, uuid) to authenticated;
commit;
