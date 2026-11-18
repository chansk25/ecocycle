-- Apply after collector_planning_20261110 and smart_bin_notifications_20261118.
begin;
set local lock_timeout='10s';

create table if not exists public.bin_clearance (
  task_id uuid primary key default gen_random_uuid(),
  bin_code varchar not null references public.smart_bin(bin_code),
  status text not null default 'queued' check(status in
    ('queued','assigned','en_route','arrived','awaiting_reading','completed','cancelled')),
  schedule_id uuid references public.collector_schedule(schedule_id),
  revision integer not null default 0,
  opened_at timestamptz not null default now(),
  assigned_by uuid references public.profiles(id),
  assigned_at timestamptz, started_at timestamptz, arrived_at timestamptz,
  reported_at timestamptz, proof_path text, verified_at timestamptz,
  verified_fill numeric check(verified_fill between 0 and 100)
);
create unique index if not exists bin_clearance_one_open on public.bin_clearance(bin_code)
  where status not in ('completed','cancelled');
create unique index if not exists bin_clearance_one_slot on public.bin_clearance(schedule_id)
  where status<>'cancelled';
alter table public.bin_clearance enable row level security;
revoke all on public.bin_clearance from public,anon,authenticated;

insert into public.notification_setting(event_key,category,audience,label) values
 ('sb_clearance_changed','smart_bin','collector','Smart Bin clearance assignment'),
 ('sb_clearance_reported','smart_bin','admin','Smart Bin emptying report')
on conflict(event_key) do nothing;

-- Queue independently of notification settings and read receipts.
create or replace function private.bin_clearance_fill() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.archived_at is not null then
    if exists(select 1 from public.bin_clearance where bin_code=new.bin_code and status in
      ('assigned','en_route','arrived','awaiting_reading')) then
      raise exception 'Finish or release this bin clearance before archiving.';
    end if;
    update public.bin_clearance set status='cancelled',revision=revision+1
      where bin_code=new.bin_code and status='queued';
  elsif new.fill_level>=90 then
    insert into public.bin_clearance(bin_code) values(new.bin_code) on conflict do nothing;
    if tg_op='INSERT' and found then
      perform smart_bin_notification_private.admins('sb_bin_full','Smart Bin full',
        new.location_name||' ('||new.bin_code||') is ready for clearance.','smart_bin',null,new.bin_code,'bin-initial-full:'||new.bin_code||':'||clock_timestamp());
    end if;
  elsif new.fill_level<70 then
    update public.bin_clearance set status='cancelled',revision=revision+1
      where bin_code=new.bin_code and status='queued';
  end if;
  return null;
end $$;
drop trigger if exists queue_bin_clearance on public.smart_bin;
create trigger queue_bin_clearance after insert or update of fill_level,archived_at on public.smart_bin
for each row execute function private.bin_clearance_fill();
insert into public.bin_clearance(bin_code) select bin_code from public.smart_bin
where archived_at is null and fill_level>=90 on conflict do nothing;

-- Only authenticated device telemetry verifies an emptying report.
create or replace function private.verify_bin_clearance() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.revoked_at is null and new.telemetry_sequence>old.telemetry_sequence and new.telemetry_fill_level<70 then
    update public.bin_clearance set status='completed',verified_at=new.telemetry_sampled_at,
      verified_fill=new.telemetry_fill_level,revision=revision+1
    where bin_code=new.bin_code and status='awaiting_reading' and new.telemetry_sampled_at>=arrived_at;
  end if;
  return null;
end $$;
drop trigger if exists verify_bin_clearance on smart_bin_private.device;
create trigger verify_bin_clearance after update of telemetry_sequence on smart_bin_private.device
for each row execute function private.verify_bin_clearance();

create or replace function private.guard_bin_schedule() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_op='UPDATE' and (new.schedule_status,new.service_area_id,new.collector_id,new.work_date,new.time_slot)
    is not distinct from (old.schedule_status,old.service_area_id,old.collector_id,old.work_date,old.time_slot) then return new; end if;
  if exists(select 1 from public.bin_clearance where schedule_id=old.schedule_id and status<>'cancelled') then
    raise exception 'This shift has a Smart Bin clearance. Reassign or release it first.';
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end $$;
drop trigger if exists protect_bin_clearance_slot on public.collector_schedule;
create trigger protect_bin_clearance_slot before update or delete on public.collector_schedule
for each row execute function private.guard_bin_schedule();

create or replace function public.bin_clearance_list(p_bin text default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor_role public.app_role:=public.current_app_role();
begin
  if actor_role is null or actor_role not in ('admin','collector') then raise exception 'Staff access required.'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) order by
    case r.status when 'queued' then 0 when 'assigned' then 1 when 'en_route' then 1 when 'arrived' then 1 when 'awaiting_reading' then 2 else 3 end,
    r.work_date,r.time_slot,r.opened_at desc),'[]') from (
    select t.*,b.location_name,b.address,b.latitude,b.longitude,b.fill_level,b.status bin_status,
      s.work_date,s.time_slot,p.display_name collector_name
    from public.bin_clearance t join public.smart_bin b using(bin_code)
    left join public.collector_schedule s using(schedule_id) left join public.collector c using(collector_id)
    left join public.profiles p on p.id=c.user_id
    where (p_bin is null or t.bin_code=p_bin) and (actor_role='admin' or c.user_id=auth.uid())
  ) r);
end $$;

-- Credit the task's own reservation when moving it within the same shift.
create or replace function public.bin_clearance_options(p_task uuid,p_date date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare job public.bin_clearance; area uuid; old_slot public.collector_schedule;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Admin access required.'; end if;
  select * into job from public.bin_clearance where task_id=p_task;
  if not found or job.status not in ('queued','assigned') then return '[]'; end if;
  select private.collection_area(b.latitude::float8,b.longitude::float8) into area from public.smart_bin b where b.bin_code=job.bin_code and b.archived_at is null;
  select * into old_slot from public.collector_schedule where schedule_id=job.schedule_id;
  return (select coalesce(jsonb_agg(to_jsonb(o) order by time_slot,collector_name,schedule_id),'[]') from (
    select s.schedule_id,s.time_slot,p.display_name collector_name,c.vehicle_no,a.name area_name
    from public.collector_schedule s join public.collection_service_area a using(service_area_id)
    join public.collector c using(collector_id) join public.profiles p on p.id=c.user_id
    where s.service_area_id=area and s.work_date=p_date and p_date between private.kl_today() and private.kl_today()+30
      and (p_date>private.kl_today() or (c.availability_status='available'
        and split_part(s.time_slot,'-',2)::time>(clock_timestamp() at time zone 'Asia/Kuala_Lumpur')::time))
      and s.schedule_status='working' and p.role='collector' and p.status='active' and p.deleted_at is null
      and nullif(trim(c.vehicle_no),'') is not null and nullif(trim(c.assigned_area),'') is not null
      and not exists(select 1 from public.bin_clearance other where other.schedule_id=s.schedule_id and other.task_id<>p_task and other.status<>'cancelled')
      and not exists(select 1 from public.pickup_task h join public.booking_appointment b using(booking_id)
        where h.collector_id=c.collector_id and b.pickup_date=p_date and b.pickup_time=s.time_slot
        and h.task_status<>'cancelled' and b.booking_status not in ('cancelled','rejected'))
      and private.area_capacity(area,p_date,s.time_slot)+case when (old_slot.work_date,old_slot.time_slot,old_slot.service_area_id)
        =(p_date,s.time_slot,area) then 1 else 0 end > private.area_booked(area,p_date,s.time_slot)
      and private.scheduled_slot_capacity(p_date,s.time_slot)+case when (old_slot.work_date,old_slot.time_slot)
        =(p_date,s.time_slot) then 1 else 0 end > private.slot_booking_count(p_date,s.time_slot)
  ) o);
end $$;

create or replace function public.dispatch_bin_clearance(p_task uuid,p_revision integer,p_schedule uuid)
returns void language plpgsql security definer set search_path='' as $$
declare job public.bin_clearance; chosen public.collector_schedule; old_user uuid; new_user uuid; msg text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Admin access required.'; end if;
  perform private.timetable_lock();
  perform 1 from public.smart_bin where bin_code=(select bin_code from public.bin_clearance where task_id=p_task) for update;
  select * into job from public.bin_clearance where task_id=p_task for update;
  if not found or job.revision is distinct from p_revision or job.status not in ('queued','assigned') then
    raise exception 'This clearance has changed. Refresh before assigning.'; end if;
  if p_schedule is not distinct from job.schedule_id then return; end if;
  select c.user_id into old_user from public.collector_schedule s join public.collector c using(collector_id) where s.schedule_id=job.schedule_id;
  if p_schedule is not null then
    select * into chosen from public.collector_schedule where schedule_id=p_schedule;
    if not exists(select 1 from jsonb_array_elements(public.bin_clearance_options(p_task,chosen.work_date)) opt
      where opt->>'schedule_id'=p_schedule::text) then raise exception 'Slot unavailable. Existing customer bookings have priority.'; end if;
    select user_id into new_user from public.collector where collector_id=chosen.collector_id;
  end if;
  update public.bin_clearance set schedule_id=p_schedule,status=case
    when p_schedule is not null then 'assigned'
    when (select fill_level<70 from public.smart_bin where bin_code=job.bin_code) then 'cancelled'
    else 'queued' end,
    revision=revision+1,assigned_at=clock_timestamp(),assigned_by=auth.uid() where task_id=p_task;
  if old_user is not null and old_user is distinct from new_user then
    perform smart_bin_notification_private.emit(old_user,'sb_clearance_changed','Clearance removed',
      job.bin_code||' has been removed from your shift.',null,null,job.bin_code,'release:'||p_task||':'||p_revision);
  end if;
  if new_user is not null then
    msg:=job.bin_code||' · '||chosen.work_date||' · '||chosen.time_slot;
    perform smart_bin_notification_private.emit(new_user,'sb_clearance_changed','Smart Bin clearance assigned',msg,
      'smart_bin',p_task,job.bin_code,'assign:'||p_task||':'||p_revision);
  end if;
end $$;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values
  ('bin-clearance-proof','bin-clearance-proof',false,8388608,array['image/jpeg','image/png','image/webp']) on conflict(id) do nothing;
create or replace function private.clearance_photo_access(path text,writing boolean) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.bin_clearance t join public.collector_schedule s using(schedule_id)
    join public.collector c using(collector_id) where split_part(path,'/',1)=t.task_id::text
    and path ~ '^[0-9a-f-]+/[A-Za-z0-9_-]+\.(jpg|jpeg|png|webp)$'
    and ((public.current_app_role()='collector' and c.user_id=auth.uid()) or (not writing and public.current_app_role()='admin'))
    and (not writing or t.status='arrived'));
$$;
revoke all on function private.clearance_photo_access(text,boolean) from public,anon;
grant execute on function private.clearance_photo_access(text,boolean) to authenticated;
drop policy if exists "Clearance photo insert" on storage.objects;
create policy "Clearance photo insert" on storage.objects for insert to authenticated
  with check(bucket_id='bin-clearance-proof' and private.clearance_photo_access(name,true));
drop policy if exists "Clearance photo read" on storage.objects;
create policy "Clearance photo read" on storage.objects for select to authenticated
  using(bucket_id='bin-clearance-proof' and private.clearance_photo_access(name,false));

create or replace function public.advance_bin_clearance(p_task uuid,p_revision integer,p_action text,p_photo text default null)
returns void language plpgsql security definer set search_path='' as $$
declare job public.bin_clearance; shift public.collector_schedule; sensor smart_bin_private.device;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then raise exception 'Collector access required.'; end if;
  perform private.timetable_lock();
  -- Bin -> task matches telemetry lock order and closes the report/reading race.
  perform 1 from public.smart_bin where bin_code=(select bin_code from public.bin_clearance where task_id=p_task) for update;
  select * into job from public.bin_clearance where task_id=p_task for update;
  select s.* into shift from public.collector_schedule s join public.collector c using(collector_id)
    where s.schedule_id=job.schedule_id and c.user_id=auth.uid();
  if not found then raise exception 'Assigned collector required.'; end if;
  if job.revision is distinct from p_revision then raise exception 'Task changed. Refresh first.'; end if;
  if p_action='start' and job.status='assigned' then
    if shift.work_date<>private.kl_today() then raise exception 'Start on the scheduled day.'; end if;
    if exists(select 1 from public.bin_clearance t join public.collector_schedule s using(schedule_id)
      where s.collector_id=shift.collector_id and t.status in ('en_route','arrived')) then raise exception 'Finish your active clearance first.'; end if;
    if exists(select 1 from public.pickup_task where collector_id=shift.collector_id and task_status in ('en_route','arrived')) then raise exception 'Finish your active home pickup first.'; end if;
    update public.bin_clearance set status='en_route',started_at=clock_timestamp(),revision=revision+1 where task_id=p_task;
  elsif p_action='arrive' and job.status='en_route' then
    update public.bin_clearance set status='arrived',arrived_at=clock_timestamp(),revision=revision+1 where task_id=p_task;
  elsif p_action='report' and job.status='arrived' then
    if p_photo is null or not private.clearance_photo_access(p_photo,true) or split_part(p_photo,'/',1)<>p_task::text
      or not exists(select 1 from storage.objects where bucket_id='bin-clearance-proof' and name=p_photo) then raise exception 'Upload a photo of the emptied bin.'; end if;
    select * into sensor from smart_bin_private.device where bin_code=job.bin_code and revoked_at is null
      and telemetry_sampled_at>=job.arrived_at order by telemetry_sampled_at desc limit 1;
    update public.bin_clearance set status=case when sensor.telemetry_fill_level<70 then 'completed' else 'awaiting_reading' end,
      reported_at=clock_timestamp(),proof_path=p_photo,revision=revision+1,
      verified_at=case when sensor.telemetry_fill_level<70 then sensor.telemetry_sampled_at end,
      verified_fill=case when sensor.telemetry_fill_level<70 then sensor.telemetry_fill_level end where task_id=p_task;
    perform smart_bin_notification_private.admins('sb_clearance_reported','Smart Bin emptying reported',
      job.bin_code||' · The collector submitted a photo. Open the clearance to review the sensor reading.',
      'smart_bin',p_task,job.bin_code,'reported:'||p_task);
  else raise exception 'This action is unavailable at this stage.'; end if;
end $$;

revoke all on function private.bin_clearance_fill(),private.guard_bin_schedule(),private.verify_bin_clearance() from public,anon,authenticated;
revoke all on function public.bin_clearance_list(text),public.bin_clearance_options(uuid,date),
  public.dispatch_bin_clearance(uuid,integer,uuid),public.advance_bin_clearance(uuid,integer,text,text) from public,anon;
grant execute on function public.bin_clearance_list(text),public.bin_clearance_options(uuid,date),
  public.dispatch_bin_clearance(uuid,integer,uuid),public.advance_bin_clearance(uuid,integer,text,text) to authenticated;

-- Capacity available to home customers after clearance shifts are reserved.
create or replace function private.scheduled_slot_capacity(p_date date,p_slot text)
returns integer language sql stable security definer set search_path='' as $$
  select count(*)::integer from public.collector_schedule s
  join public.collector c using(collector_id) join public.profiles p on p.id=c.user_id
  where s.work_date=p_date and s.time_slot=p_slot and s.schedule_status='working'
    and p.role='collector' and p.status='active' and p.deleted_at is null
    and not exists(select 1 from public.bin_clearance t where t.schedule_id=s.schedule_id and t.status<>'cancelled')
    and nullif(trim(c.vehicle_no),'') is not null and nullif(trim(c.assigned_area),'') is not null;
$$;
create or replace function private.area_capacity(p_area uuid,p_date date,p_slot text)
returns integer language sql stable security definer set search_path='' as $$
 select count(*)::integer from public.collector_schedule s join public.collector c using(collector_id)
 join public.profiles p on p.id=c.user_id
 where s.service_area_id is not distinct from p_area and s.work_date=p_date and s.time_slot=p_slot
 and s.schedule_status='working' and p.role='collector' and p.status='active' and p.deleted_at is null
 and not exists(select 1 from public.bin_clearance t where t.schedule_id=s.schedule_id and t.status<>'cancelled')
    and nullif(trim(c.vehicle_no),'') is not null and nullif(trim(c.assigned_area),'') is not null;
$$;
create or replace function public.pickup_assignment_options(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare b public.booking_appointment%rowtype; result jsonb; area uuid;
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
 select * into b from public.booking_appointment where booking_id=p_booking_id;
 if not found then raise exception 'Booking not found.'; end if;
 area:=coalesce(b.service_area_id,private.collection_area(b.pickup_lat,b.pickup_lng));
 with candidates as (
 select c.*,p.display_name,s.schedule_id,a.name area_name,
 (select count(*) from public.pickup_task t join public.booking_appointment other using(booking_id) where t.collector_id=c.collector_id
 and t.booking_id<>b.booking_id and other.pickup_date=b.pickup_date and t.task_status<>'cancelled' and other.booking_status not in ('cancelled','rejected')) + (select count(*) from public.bin_clearance t join public.collector_schedule cs using(schedule_id) where cs.collector_id=c.collector_id and cs.work_date=b.pickup_date and t.status<>'cancelled') as day_tasks,
 (select private.collection_distance_km(other.pickup_lat,other.pickup_lng,b.pickup_lat,b.pickup_lng)
 from public.pickup_task t join public.booking_appointment other using(booking_id) where t.collector_id=c.collector_id and t.booking_id<>b.booking_id
 and other.pickup_date=b.pickup_date and other.pickup_time<b.pickup_time and t.task_status<>'cancelled' and other.booking_status not in ('cancelled','rejected')
 order by other.pickup_time desc limit 1) as previous_stop_km,
 case when p.status<>'active' or p.deleted_at is not null then 'Account inactive'
 when nullif(trim(c.vehicle_no),'') is null or nullif(trim(c.assigned_area),'') is null then 'Vehicle or area missing'
 when s.schedule_status is distinct from 'working' then 'Off duty or no schedule'
 when s.service_area_id is distinct from area then 'Scheduled in a different service area'
 when b.pickup_date=private.kl_today() and c.availability_status<>'available' then 'Not available today'
 when exists(select 1 from public.bin_clearance t where t.schedule_id=s.schedule_id and t.status<>'cancelled') then 'Assigned to a Smart Bin clearance'
 when exists(select 1 from public.pickup_task t join public.booking_appointment other using(booking_id) where t.collector_id=c.collector_id
 and t.booking_id<>b.booking_id and other.pickup_date=b.pickup_date and other.pickup_time=b.pickup_time and t.task_status<>'cancelled'
 and other.booking_status not in ('cancelled','rejected')) then 'Already assigned in this slot' else null end reason
 from public.collector c join public.profiles p on p.id=c.user_id left join public.collector_schedule s
 on s.collector_id=c.collector_id and s.work_date=b.pickup_date and s.time_slot=b.pickup_time
 left join public.collection_service_area a on a.service_area_id=s.service_area_id where p.role='collector'),
 ranked as (select *,row_number() over(order by (reason is not null),day_tasks,previous_stop_km nulls last,display_name,collector_id) as rank from candidates)
 select coalesce(jsonb_agg(jsonb_build_object('collector_id',collector_id,'user_id',user_id,'name',display_name,'vehicle_no',vehicle_no,
 'assigned_area',assigned_area,'availability_status',availability_status,'schedule_id',schedule_id,'eligible',reason is null,'reason',reason,
 'area_name',area_name,'day_tasks',day_tasks,'previous_stop_km',previous_stop_km,'recommended',rank=1 and reason is null) order by rank),'[]') into result from ranked;
 return result;
end $$;
create or replace function public.collector_timetable_planned(p_from date,p_to date,p_collector_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; entries jsonb; capacities jsonb;
begin
 result:=public.collector_timetable(p_from,p_to,p_collector_id);
 select coalesce(jsonb_agg(e||jsonb_build_object('service_area_id',s.service_area_id,'area_name',a.name,'schedule_source',s.schedule_source,'template_id',s.template_id,'bin_task_id',(select t.task_id from public.bin_clearance t where t.schedule_id=s.schedule_id and t.status<>'cancelled'),'bin_code',(select t.bin_code from public.bin_clearance t where t.schedule_id=s.schedule_id and t.status<>'cancelled'))
 order by s.work_date,s.time_slot),'[]') into entries from jsonb_array_elements(result->'entries') e
 join public.collector_schedule s on s.schedule_id=(e->>'schedule_id')::uuid left join public.collection_service_area a using(service_area_id);
 result:=jsonb_set(result,'{entries}',entries);
 if public.current_app_role()='admin' then
 select coalesce(jsonb_agg(jsonb_build_object('work_date',d::date,'time_slot',slot,'service_area_id',a.service_area_id,'area_name',a.name,
 'bin_jobs',(select count(*) from public.bin_clearance t join public.collector_schedule bs using(schedule_id)
 where bs.service_area_id=a.service_area_id and bs.work_date=d::date and bs.time_slot=slot and t.status<>'cancelled'),
 'capacity',private.area_capacity(a.service_area_id,d::date,slot),'booked',private.area_booked(a.service_area_id,d::date,slot)) order by d,a.name,slot),'[]')
 into capacities from public.collection_service_area a,generate_series(p_from::timestamp,p_to::timestamp,interval '1 day') d,
 unnest(array['09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00']) slot where a.is_active;
 result:=result||jsonb_build_object('area_capacity',capacities);
 end if; return result;
end $$;
create or replace function public.pickup_slot_availability_at(p_date date,p_lat double precision,p_lng double precision)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a uuid; label text; result jsonb;
begin
 if auth.uid() is null or public.current_app_role() is null then raise exception 'Active account required.'; end if;
 if p_date is null then raise exception 'Choose a pickup date.'; end if;
 if public.current_app_role()='customer' then perform private.check_customer_pickup_date(p_date,'09:00-11:00'); end if;
 a:=private.collection_area(p_lat,p_lng); select name into label from public.collection_service_area where service_area_id=a;
 select jsonb_agg(jsonb_build_object('slot',slot,'capacity',cap,'booked',booked,'available',available,'service_area_id',a,'area_name',label,
 'reason',case when p_lat is null or p_lng is null then 'Select a pickup point' when a is null then 'Outside service area'
 when cap=0 and exists(select 1 from public.bin_clearance t join public.collector_schedule s using(schedule_id) where s.service_area_id=a and s.work_date=p_date and s.time_slot=slot and t.status<>'cancelled') then 'Fully booked'
 when cap=0 then 'No service scheduled' when available=0 then 'Fully booked' else null end) order by slot) into result
 from (select slot,case when a is null then 0 else private.area_capacity(a,p_date,slot) end cap,private.area_booked(a,p_date,slot) booked,
 case when a is null then 0 else greatest(0,least(private.area_capacity(a,p_date,slot)-private.area_booked(a,p_date,slot),
 private.scheduled_slot_capacity(p_date,slot)-private.slot_booking_count(p_date,slot))) end available
 from unnest(array['09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00']) slot) x;
 return result;
end $$;

create or replace function private.prevent_overlapping_clearance_journey() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.task_status='en_route' and old.task_status is distinct from new.task_status then
    perform private.timetable_lock();
    if exists(select 1 from public.bin_clearance t join public.collector_schedule s using(schedule_id)
      where s.collector_id=new.collector_id and t.status in ('en_route','arrived')) then
      raise exception 'Finish the active Smart Bin clearance first.';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists check_active_bin_journey on public.pickup_task;
create trigger check_active_bin_journey before update of task_status on public.pickup_task
for each row execute function private.prevent_overlapping_clearance_journey();
revoke all on function private.prevent_overlapping_clearance_journey() from public,anon,authenticated;
create or replace function private.guard_clearance_location() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if (old.latitude,old.longitude) is distinct from (new.latitude,new.longitude) and exists(
    select 1 from public.bin_clearance where bin_code=old.bin_code and status in ('assigned','en_route','arrived','awaiting_reading')
  ) then raise exception 'Release or finish the clearance before moving this bin.'; end if;
  return new;
end $$;
drop trigger if exists protect_clearance_location on public.smart_bin;
create trigger protect_clearance_location before update of latitude,longitude on public.smart_bin
for each row execute function private.guard_clearance_location();
revoke all on function private.guard_clearance_location() from public,anon,authenticated;
create or replace function private.guard_schedule_staff_capacity()
returns trigger language plpgsql security definer set search_path='' as $$
declare affected uuid; slot record;
begin
 if tg_table_name='profiles' then
   if old.role<>'collector' or old.status<>'active' or old.deleted_at is not null or (new.role='collector' and new.status='active' and new.deleted_at is null) then return new; end if;
   select collector_id into affected from public.collector where user_id=old.id;
 else
   if nullif(trim(new.vehicle_no),'') is not null and nullif(trim(new.assigned_area),'') is not null then return new; end if;
   affected:=old.collector_id;
 end if;
 perform private.timetable_lock();
 if exists(select 1 from public.bin_clearance t join public.collector_schedule s using(schedule_id) where s.collector_id=affected
 and t.status in ('assigned','en_route','arrived')) then raise exception 'Reassign or finish the open Smart Bin clearance first.'; end if;
 if exists(select 1 from public.pickup_task t join public.booking_appointment b using(booking_id) where t.collector_id=affected
 and b.pickup_date>=private.kl_today() and t.task_status not in ('cancelled','completed') and b.booking_status not in ('cancelled','rejected','completed')) then
 raise exception 'Reassign this collector''s open pickups before changing the account or work details.'; end if;
 for slot in select * from public.collector_schedule where collector_id=affected and schedule_status='working' and work_date>=private.kl_today() and not exists(select 1 from public.bin_clearance t where t.schedule_id=collector_schedule.schedule_id and t.status<>'cancelled') loop
 if private.area_capacity(slot.service_area_id,slot.work_date,slot.time_slot)-1<private.area_booked(slot.service_area_id,slot.work_date,slot.time_slot)
 or private.scheduled_slot_capacity(slot.work_date,slot.time_slot)-1<private.slot_booking_count(slot.work_date,slot.time_slot) then
 raise exception 'This collector provides capacity for booked pickups. Add replacement staff in the same area first.'; end if;
 end loop; return new;
end $$;
create or replace function public.pickup_slot_availability(p_date date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if auth.uid() is null or public.current_app_role() is null then raise exception 'Active account required.'; end if;
  if p_date is null then raise exception 'Choose a pickup date.'; end if;
  if public.current_app_role()='customer' then perform private.check_customer_pickup_date(p_date,'09:00-11:00'); end if;
  select jsonb_agg(jsonb_build_object('slot',slot,'capacity',cap,'booked',booked,'available',greatest(cap-booked,0)) order by slot)
    into result from (select slot,private.scheduled_slot_capacity(p_date,slot) cap,private.slot_booking_count(p_date,slot) booked
      from unnest(array['09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00']) slot) x;
  return result;
end $$;
notify pgrst,'reload schema';
commit;
