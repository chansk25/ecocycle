-- Incremental patch AFTER feedback_security, marketplace_feedback and notification_email.
-- Only existing assigned tasks are backfilled. No guessed future working hours.
begin;
create table if not exists public.collector_schedule (
  schedule_id uuid primary key default gen_random_uuid(),
  collector_id uuid not null references public.collector(collector_id),
  work_date date not null,
  time_slot varchar(20) not null check(time_slot in ('09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00')),
  schedule_status varchar(20) not null check(schedule_status in ('working','off')),
  note text check(length(note)<=500),
  created_by uuid references public.profiles(id),
  updated_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(collector_id,work_date,time_slot)
);
alter table public.pickup_task add column if not exists schedule_id uuid references public.collector_schedule(schedule_id);
insert into public.collector_schedule(collector_id,work_date,time_slot,schedule_status,note)
select distinct t.collector_id,b.pickup_date,b.pickup_time,'working','Preserved from an existing pickup assignment.'
from public.pickup_task t join public.booking_appointment b using(booking_id)
where t.schedule_id is null and t.task_status<>'cancelled' and b.booking_status not in ('cancelled','rejected')
on conflict(collector_id,work_date,time_slot) do nothing;
update public.pickup_task t set schedule_id=s.schedule_id
from public.booking_appointment b,public.collector_schedule s
where b.booking_id=t.booking_id and s.collector_id=t.collector_id and s.work_date=b.pickup_date
  and s.time_slot=b.pickup_time and t.schedule_id is null;
create index if not exists collector_schedule_date_idx on public.collector_schedule(work_date,time_slot);
create index if not exists pickup_task_schedule_idx on public.pickup_task(schedule_id);
alter table public.collector_schedule enable row level security;
revoke all on public.collector_schedule from public,anon,authenticated;
grant select on public.collector_schedule to authenticated;
drop policy if exists "Staff read authorized schedules" on public.collector_schedule;
create policy "Staff read authorized schedules" on public.collector_schedule for select to authenticated using(
  public.current_app_role()='admin'::public.app_role or
  (public.current_app_role()='collector'::public.app_role and exists(select 1 from public.collector c
    where c.collector_id=collector_schedule.collector_id and c.user_id=auth.uid())));

create or replace function private.timetable_lock() returns void language sql volatile
set search_path='' as $$ select pg_advisory_xact_lock(hashtext('ecocycle.timetable')); $$;
create or replace function private.scheduled_slot_capacity(p_date date,p_slot text)
returns integer language sql stable security definer set search_path='' as $$
  select count(*)::integer from public.collector_schedule s
  join public.collector c using(collector_id) join public.profiles p on p.id=c.user_id
  where s.work_date=p_date and s.time_slot=p_slot and s.schedule_status='working'
    and p.role='collector' and p.status='active' and p.deleted_at is null
    and nullif(trim(c.vehicle_no),'') is not null and nullif(trim(c.assigned_area),'') is not null;
$$;
create or replace function private.slot_booking_count(p_date date,p_slot text)
returns integer language sql stable security definer set search_path='' as $$
  select count(*)::integer from public.booking_appointment
  where pickup_date=p_date and pickup_time=p_slot and booking_status not in ('cancelled','rejected');
$$;

insert into public.notification_setting(event_key,category,audience,label,enabled)
values('collector_schedule','collection','collector','Collector schedule changed',true)
on conflict(event_key) do nothing;

create or replace function private.save_collector_schedule(
  p_collector_id uuid,p_date date,p_working_slots text[],p_note text,p_notify boolean
) returns void language plpgsql security definer set search_path='' as $$
declare slot text; old_cap integer; new_cap integer; wanted text; previous text; staff_user uuid; changed boolean:=false;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
  perform private.timetable_lock();
  if p_date is null or p_date<private.kl_today() or p_date>private.kl_today()+30 then
    raise exception 'Edit schedules from today through the next 30 days.';
  end if;
  if p_working_slots is null or exists(select 1 from unnest(p_working_slots) x
    where x is null or x not in ('09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00')) then raise exception 'Choose valid working slots.'; end if;
  if length(coalesce(p_note,''))>500 then raise exception 'Keep the schedule note within 500 characters.'; end if;
  select c.user_id into staff_user from public.collector c join public.profiles p on p.id=c.user_id
    where c.collector_id=p_collector_id and p.role='collector' and p.status='active' and p.deleted_at is null
      and nullif(trim(c.vehicle_no),'') is not null and nullif(trim(c.assigned_area),'') is not null for update of c;
  if staff_user is null then raise exception 'Choose an active collector with vehicle and area set.'; end if;
  foreach slot in array array['09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00'] loop
    wanted:=case when slot=any(p_working_slots) then 'working' else 'off' end;
    select schedule_status into previous from public.collector_schedule
      where collector_id=p_collector_id and work_date=p_date and time_slot=slot;
    if p_date=private.kl_today() and (split_part(slot,'-',2))::time <= (now() at time zone 'Asia/Kuala_Lumpur')::time then
      if wanted is distinct from coalesce(previous,'off') then raise exception 'Past time slots cannot be changed.'; end if;
      continue;
    end if;
    if wanted='off' and exists(select 1 from public.pickup_task t join public.booking_appointment b using(booking_id)
      where t.collector_id=p_collector_id and b.pickup_date=p_date and b.pickup_time=slot
        and t.task_status<>'cancelled' and b.booking_status not in ('cancelled','rejected')) then
      raise exception 'Reassign the pickup in % before changing this slot to off duty.',slot;
    end if;
    old_cap:=private.scheduled_slot_capacity(p_date,slot);
    insert into public.collector_schedule(collector_id,work_date,time_slot,schedule_status,note,created_by,updated_by)
      values(p_collector_id,p_date,slot,wanted,nullif(trim(p_note),''),auth.uid(),auth.uid())
    on conflict(collector_id,work_date,time_slot) do update set schedule_status=excluded.schedule_status,
      note=excluded.note,updated_by=auth.uid(),updated_at=now()
    where collector_schedule.schedule_status is distinct from excluded.schedule_status
       or collector_schedule.note is distinct from excluded.note;
    changed:=changed or found;
    new_cap:=private.scheduled_slot_capacity(p_date,slot);
    if new_cap<old_cap and new_cap<private.slot_booking_count(p_date,slot) then
      raise exception 'There are pending or confirmed bookings in %. Add replacement staff before reducing capacity.',slot;
    end if;
  end loop;
  if changed then
    perform private.audit('collector.schedule_changed','collector',p_collector_id::text,
      'Working slots changed for '||p_date,jsonb_build_object('date',p_date,'working_slots',p_working_slots));
    if p_notify then perform private.notify(staff_user,'collector_schedule','Your schedule changed',
      'Working slots for '||to_char(p_date,'DD Mon YYYY')||' were updated. Open My schedule for details.',
      null,null,null); end if;
  end if;
end $$;
create or replace function public.admin_save_collector_schedule(
  p_collector_id uuid,p_date date,p_working_slots text[],p_note text default null
) returns void language sql security invoker set search_path='' as $$
  select private.save_collector_schedule(p_collector_id,p_date,p_working_slots,p_note,true);
$$;
-- The private helper is not callable by clients; the public wrapper owns execution.
alter function public.admin_save_collector_schedule(uuid,date,text[],text) security definer;

create or replace function public.admin_copy_collector_week(p_collector_id uuid,p_week_start date)
returns integer language plpgsql security definer set search_path='' as $$
declare day date; slots text[]; n integer:=0; staff_user uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
  perform private.timetable_lock();
  if p_week_start is null or extract(isodow from p_week_start)<>1 or p_week_start>private.kl_today()+30
    or p_week_start+6<private.kl_today() then raise exception 'Choose a current or upcoming week.'; end if;
  if not exists(select 1 from public.collector_schedule where collector_id=p_collector_id
    and work_date between p_week_start-7 and p_week_start-1) then raise exception 'No previous-week schedule to copy.'; end if;
  for i in 0..6 loop
    day:=p_week_start+i;
    if day<private.kl_today() or day>private.kl_today()+30 then continue; end if;
    select coalesce(array_agg(time_slot::text) filter(where schedule_status='working'),'{}') into slots
      from public.collector_schedule where collector_id=p_collector_id and work_date=day-7;
    perform private.save_collector_schedule(p_collector_id,day,slots,'Copied from previous week',false);
    n:=n+1;
  end loop;
  select user_id into staff_user from public.collector where collector_id=p_collector_id;
  perform private.notify(staff_user,'collector_schedule','Your weekly schedule changed',
    'Your schedule for the week of '||to_char(p_week_start,'DD Mon YYYY')||' was updated. Open My schedule.',
    null,null,null);
  return n;
end $$;

create or replace function public.collector_timetable(p_from date,p_to date,p_collector_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare selected uuid:=p_collector_id; people jsonb; entries jsonb; capacity jsonb;
begin
  if public.current_app_role() not in ('admin'::public.app_role,'collector'::public.app_role) or public.current_app_role() is null then
    raise exception 'Staff access required.'; end if;
  if p_from is null or p_to is null or p_to<p_from or p_to-p_from>62 then raise exception 'Choose a range of at most 63 days.'; end if;
  if public.current_app_role()='collector' then
    select collector_id into selected from public.collector where user_id=auth.uid();
    if selected is null then raise exception 'Collector profile not found.'; end if;
    if p_collector_id is not null and p_collector_id<>selected then raise exception 'Only your own schedule is accessible.'; end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('collector_id',c.collector_id,'user_id',c.user_id,
    'name',p.display_name,'vehicle_no',c.vehicle_no,'assigned_area',c.assigned_area,
    'availability_status',c.availability_status,'account_status',p.status) order by p.display_name),'[]') into people
    from public.collector c join public.profiles p on p.id=c.user_id where p.role='collector' and p.deleted_at is null
    and (selected is null or c.collector_id=selected);
  select coalesce(jsonb_agg(jsonb_build_object('schedule_id',s.schedule_id,'collector_id',s.collector_id,
    'work_date',s.work_date,'time_slot',s.time_slot,'schedule_status',s.schedule_status,'note',s.note,
    'created_by',s.created_by,'updated_by',s.updated_by,'created_at',s.created_at,'updated_at',s.updated_at,
    'tasks',coalesce((select jsonb_agg(jsonb_build_object('booking_id',b.booking_id,'pickup_task_id',t.pickup_task_id,
       'task_status',t.task_status,'booking_status',b.booking_status,'pickup_address',b.pickup_address,
       'customer_name',p.display_name,'device_name',trim(e.brand||' '||e.model||' '||coalesce(e.capacity,'')))
       order by b.created_at) from public.pickup_task t join public.booking_appointment b using(booking_id)
       join public.customer c using(customer_id) join public.profiles p on p.id=c.user_id
       join public.e_waste_item e on e.item_id=b.item_id
       where t.schedule_id=s.schedule_id and t.task_status<>'cancelled' and b.booking_status not in ('cancelled','rejected')),'[]'))
       order by s.work_date,s.time_slot),'[]') into entries
    from public.collector_schedule s where s.work_date between p_from and p_to and (selected is null or s.collector_id=selected);
  if public.current_app_role()='admin' then
    select jsonb_agg(jsonb_build_object('work_date',day::date,'time_slot',slot,
      'capacity',private.scheduled_slot_capacity(day::date,slot),'booked',private.slot_booking_count(day::date,slot)) order by day,slot)
      into capacity from generate_series(p_from::timestamp,p_to::timestamp,interval '1 day') day,
      unnest(array['09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00']) slot;
  end if;
  return jsonb_build_object('collectors',people,'entries',entries,'capacity',coalesce(capacity,'[]'),
    'today',private.kl_today(),'timezone','Asia/Kuala_Lumpur');
end $$;

create or replace function public.pickup_assignment_options(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare b public.booking_appointment%rowtype; result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
  select * into b from public.booking_appointment where booking_id=p_booking_id;
  if not found then raise exception 'Booking not found.'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('collector_id',x.collector_id,'user_id',x.user_id,'name',x.display_name,
    'vehicle_no',x.vehicle_no,'assigned_area',x.assigned_area,'availability_status',x.availability_status,
    'schedule_id',x.schedule_id,'eligible',x.reason is null,'reason',x.reason) order by x.display_name),'[]') into result
  from (select c.*,p.display_name,s.schedule_id,case
    when p.status<>'active' or p.deleted_at is not null then 'Account inactive'
    when nullif(trim(c.vehicle_no),'') is null or nullif(trim(c.assigned_area),'') is null then 'Vehicle or area missing'
    when s.schedule_status is distinct from 'working' then 'Off duty or no schedule'
    when b.pickup_date=private.kl_today() and c.availability_status<>'available' then 'Not available today'
    when exists(select 1 from public.pickup_task t join public.booking_appointment other using(booking_id)
      where t.collector_id=c.collector_id and t.booking_id<>b.booking_id and other.pickup_date=b.pickup_date
      and other.pickup_time=b.pickup_time and t.task_status<>'cancelled' and other.booking_status not in ('cancelled','rejected')) then 'Already assigned in this slot'
    else null end reason
    from public.collector c join public.profiles p on p.id=c.user_id
    left join public.collector_schedule s on s.collector_id=c.collector_id and s.work_date=b.pickup_date and s.time_slot=b.pickup_time
    where p.role='collector') x;
  return result;
end $$;

-- A role/status change must not silently remove capacity promised to customers.
create or replace function private.guard_schedule_staff_capacity()
returns trigger language plpgsql security definer set search_path='' as $$
declare affected uuid; slot record;
begin
  if tg_table_name='profiles' then
    if old.role<>'collector' or old.status<>'active' or old.deleted_at is not null or
      (new.role='collector' and new.status='active' and new.deleted_at is null) then return new; end if;
    select collector_id into affected from public.collector where user_id=old.id;
  else
    if nullif(trim(new.vehicle_no),'') is not null and nullif(trim(new.assigned_area),'') is not null then return new; end if;
    affected:=old.collector_id;
  end if;
  perform private.timetable_lock();
  for slot in select work_date,time_slot from public.collector_schedule
    where collector_id=affected and schedule_status='working' and work_date>=private.kl_today() loop
    if private.scheduled_slot_capacity(slot.work_date,slot.time_slot)-1 < private.slot_booking_count(slot.work_date,slot.time_slot) then
      raise exception 'This collector provides capacity for booked pickups. Add replacement staff before changing the account or work details.';
    end if;
  end loop;
  return new;
end $$;
drop trigger if exists guard_schedule_staff_profile on public.profiles;
create trigger guard_schedule_staff_profile before update of role,status,deleted_at on public.profiles
for each row execute function private.guard_schedule_staff_capacity();
drop trigger if exists guard_schedule_staff_details on public.collector;
create trigger guard_schedule_staff_details before update of vehicle_no,assigned_area on public.collector
for each row execute function private.guard_schedule_staff_capacity();
revoke all on function private.guard_schedule_staff_capacity() from public,anon,authenticated;

create or replace function public.admin_assign_pickup(p_booking_id uuid,p_collector_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare b public.booking_appointment%rowtype; current_task text; sched uuid; choice jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
  perform private.timetable_lock();
  select * into b from public.booking_appointment where booking_id=p_booking_id for update;
  if b.booking_id is null or b.booking_status not in ('confirmed','assigned') then raise exception 'Confirm the booking before assigning a collector.'; end if;
  if b.pickup_date<private.kl_today() then raise exception 'Cannot assign a past pickup date.'; end if;
  perform 1 from public.collector where collector_id=p_collector_id for update;
  select x into choice from jsonb_array_elements(public.pickup_assignment_options(p_booking_id)) x
    where x->>'collector_id'=p_collector_id::text;
  if choice is null or not (choice->>'eligible')::boolean then raise exception '%',coalesce(choice->>'reason','Collector not found.'); end if;
  sched:=(choice->>'schedule_id')::uuid;
  select task_status into current_task from public.pickup_task where booking_id=p_booking_id for update;
  if current_task is not null and current_task<>'assigned' then raise exception 'A pickup already in progress cannot be reassigned.'; end if;
  insert into public.pickup_task(booking_id,collector_id,schedule_id) values(p_booking_id,p_collector_id,sched)
    on conflict(booking_id) do update set collector_id=excluded.collector_id,schedule_id=excluded.schedule_id;
  update public.booking_appointment set booking_status='assigned' where booking_id=p_booking_id;
end $$;

create or replace function private.enforce_slot_capacity()
returns trigger language plpgsql security definer set search_path='' as $$
declare cap integer; taken integer;
begin
  if new.booking_status in ('cancelled','rejected','completed') then return new; end if;
  if tg_op='UPDATE' and new.pickup_date is not distinct from old.pickup_date and new.pickup_time is not distinct from old.pickup_time then return new; end if;
  perform private.timetable_lock();
  cap:=private.scheduled_slot_capacity(new.pickup_date,new.pickup_time);
  select count(*) into taken from public.booking_appointment b where b.pickup_date=new.pickup_date and b.pickup_time=new.pickup_time
    and b.booking_status not in ('cancelled','rejected') and b.booking_id<>new.booking_id;
  if cap=0 then raise exception 'No collection service is scheduled for this time. Choose another slot.'; end if;
  if taken>=cap then raise exception 'This pickup slot is fully booked. Choose another time.'; end if;
  return new;
end $$;
create or replace function public.pickup_slot_availability(p_date date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if auth.uid() is null or public.current_app_role() is null then raise exception 'Active account required.'; end if;
  if p_date is null then raise exception 'Choose a pickup date.'; end if;
  select jsonb_agg(jsonb_build_object('slot',slot,'capacity',cap,'booked',booked,'available',greatest(cap-booked,0)) order by slot)
    into result from (select slot,private.scheduled_slot_capacity(p_date,slot) cap,private.slot_booking_count(p_date,slot) booked
      from unnest(array['09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00']) slot) x;
  return result;
end $$;

revoke all on function private.timetable_lock(),private.scheduled_slot_capacity(date,text),private.slot_booking_count(date,text),
  private.save_collector_schedule(uuid,date,text[],text,boolean) from public,anon,authenticated;
revoke all on function public.admin_save_collector_schedule(uuid,date,text[],text),public.admin_copy_collector_week(uuid,date),
  public.collector_timetable(date,date,uuid),public.pickup_assignment_options(uuid) from public,anon;
grant execute on function public.admin_save_collector_schedule(uuid,date,text[],text),public.admin_copy_collector_week(uuid,date),
  public.collector_timetable(date,date,uuid),public.pickup_assignment_options(uuid) to authenticated;
create or replace function private.create_customer_booking(
  p_item_id uuid, p_pickup_address text, p_pickup_date date, p_pickup_time text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  owner_id uuid;
  new_id uuid;
begin
  perform private.timetable_lock();
  if auth.uid() is null or public.current_app_role() is distinct from
      'customer'::public.app_role then
    raise exception 'An active customer account is required.';
  end if;
  if p_pickup_address is null or length(trim(p_pickup_address)) not between 10 and 255 then
    raise exception 'Enter a pickup address between 10 and 255 characters.';
  end if;
  perform private.check_customer_pickup_date(p_pickup_date, p_pickup_time);
  select c.customer_id into owner_id from public.customer c
  where c.user_id = auth.uid() and c.customer_status = 'active';
  if owner_id is null then
    raise exception 'Customer profile is unavailable.';
  end if;
  if not exists (
    select 1 from public.e_waste_item i
    join public.price_appraisal a on a.item_id = i.item_id
    where i.item_id = p_item_id and i.customer_id = owner_id
      and a.estimated_price is not null
      and a.appraisal_status in ('estimated', 'confirmed')
  ) then
    raise exception 'Complete a buyback estimate for this device first.';
  end if;
  insert into public.booking_appointment (
    customer_id, item_id, pickup_address, pickup_date, pickup_time
  ) values (
    owner_id, p_item_id, trim(p_pickup_address), p_pickup_date, p_pickup_time
  ) returning booking_id into new_id;
  return new_id;
exception when unique_violation then
  raise exception 'This device already has a booking.';
end;
$$;

create or replace function private.change_customer_booking(
  p_booking_id uuid, p_action text, p_pickup_date date, p_pickup_time text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  owner_id uuid;
  current_status text;
begin
  perform private.timetable_lock();
  if auth.uid() is null or public.current_app_role() is distinct from
      'customer'::public.app_role then
    raise exception 'An active customer account is required.';
  end if;
  select b.booking_status into current_status
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  where b.booking_id = p_booking_id and c.user_id = auth.uid()
  for update of b;
  if current_status is null then
    raise exception 'Booking not found.';
  end if;
  if current_status not in ('pending', 'confirmed') then
    raise exception 'This booking can no longer be changed.';
  end if;
  if p_action = 'cancel' then
    update public.booking_appointment set booking_status = 'cancelled'
    where booking_id = p_booking_id;
  elsif p_action = 'reschedule' then
    perform private.check_customer_pickup_date(p_pickup_date, p_pickup_time);
    update public.booking_appointment
    set pickup_date = p_pickup_date, pickup_time = p_pickup_time,
        booking_status = 'pending'
    where booking_id = p_booking_id;
  else
    raise exception 'Invalid booking action.';
  end if;
end;
$$;

create or replace function public.collector_advance_pickup(
  p_pickup_task_id uuid, p_next_status text, p_proof_image_url text default null,
  p_demo boolean default false
)
returns void language plpgsql security definer set search_path = '' as $$
declare previous_status text;
declare linked_booking uuid;
declare scheduled date;
begin
  perform private.timetable_lock();
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select t.task_status, t.booking_id, b.pickup_date
  into previous_status, linked_booking, scheduled
  from public.pickup_task t
  join public.collector c on c.collector_id = t.collector_id
  join public.booking_appointment b on b.booking_id = t.booking_id
  where t.pickup_task_id = p_pickup_task_id and c.user_id = auth.uid()
  for update of t;
  if not exists(select 1 from public.pickup_task t join public.collector c using(collector_id)
    join public.collector_schedule s on s.schedule_id=t.schedule_id
    where t.pickup_task_id=p_pickup_task_id and c.user_id=auth.uid()
      and c.availability_status='available' and s.schedule_status='working') then
    raise exception 'Turn on Available in Work details and ask admin to check the assigned schedule.';
  end if;
  if previous_status is null then raise exception 'Assigned task not found.'; end if;
  if p_next_status = 'arrived' then
    raise exception 'Update the app: arrival now needs a verified GPS reading.';
  end if;
  if p_proof_image_url is not null or
      not (previous_status = 'assigned' and p_next_status = 'en_route') then
    raise exception 'Complete pickup steps in order, then submit an inspection.';
  end if;
  -- Overdue pickups may still start; only early starts are blocked.
  if scheduled > private.kl_today() then
    if not coalesce(p_demo, false) then
      raise exception 'This pickup is on %. Start the journey on that day.',
        to_char(scheduled, 'FMDD Mon YYYY');
    elsif not private.demo_enabled() then
      raise exception 'Demo start is turned off on the server.';
    end if;
  end if;
  update public.pickup_task set task_status = 'en_route', started_at = now()
  where pickup_task_id = p_pickup_task_id;
  update public.booking_appointment set booking_status = 'en_route'
  where booking_id = linked_booking;
end;
$$;
notify pgrst,'reload schema';
commit;
