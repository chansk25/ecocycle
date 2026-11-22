-- Apply after bin_dispatch_20261118 and smart_bin_clearance_door_20261121.
begin;
set local lock_timeout='10s';

create table if not exists smart_bin_private.clearance_anytime_bin (
  bin_code varchar primary key references public.smart_bin(bin_code) on update cascade on delete cascade,
  enabled boolean not null default true
);
revoke all on smart_bin_private.clearance_anytime_bin from public,anon,authenticated,service_role;
alter table smart_bin_private.clearance_anytime_bin enable row level security;
insert into smart_bin_private.clearance_anytime_bin(bin_code)
  select bin_code from public.smart_bin where bin_code='SB-ABC-003'
  on conflict do nothing;

create or replace function smart_bin_private.clearance_anytime(p_bin text) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from smart_bin_private.clearance_anytime_bin where bin_code=p_bin and enabled);
$$;

create or replace function public.bin_clearance_list(p_bin text default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor_role public.app_role:=public.current_app_role();
begin
  if actor_role is null or actor_role not in ('admin','collector') then raise exception 'Staff access required.'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(r) order by
    case r.status when 'queued' then 0 when 'assigned' then 1 when 'en_route' then 1 when 'arrived' then 1 when 'awaiting_reading' then 2 else 3 end,
    r.work_date,r.time_slot,r.opened_at desc),'[]') from (
    select t.*,b.location_name,b.address,b.latitude,b.longitude,b.fill_level,b.status bin_status,
      s.work_date,s.time_slot,p.display_name collector_name,smart_bin_private.clearance_anytime(t.bin_code) clearance_anytime
    from public.bin_clearance t join public.smart_bin b using(bin_code)
    left join public.collector_schedule s using(schedule_id) left join public.collector c using(collector_id)
    left join public.profiles p on p.id=c.user_id
    where (p_bin is null or t.bin_code=p_bin) and (actor_role='admin' or c.user_id=auth.uid())
  ) r);
end $$;

-- A cross-date demo picker returns one real eligible shift per collector.
-- The existing single-date picker and the dispatcher's under-lock recheck share all capacity checks.
create or replace function smart_bin_private.clearance_shift_options(p_task uuid,p_date date,p_cross_date boolean)
returns jsonb language plpgsql stable set search_path='' as $$
declare job public.bin_clearance; area uuid; old_slot public.collector_schedule;
  anytime boolean; today date:=private.kl_today();
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Admin access required.'; end if;
  select * into job from public.bin_clearance where task_id=p_task;
  if not found or job.status not in ('queued','assigned') then return '[]'; end if;
  anytime:=smart_bin_private.clearance_anytime(job.bin_code);
  if p_cross_date and not anytime then return '[]'; end if;
  select private.collection_area(b.latitude::float8,b.longitude::float8) into area from public.smart_bin b
    where b.bin_code=job.bin_code and b.archived_at is null;
  select * into old_slot from public.collector_schedule where schedule_id=job.schedule_id;
  return (
    with eligible as (
      select s.schedule_id,s.work_date,s.time_slot,c.collector_id,p.display_name collector_name,c.vehicle_no,a.name area_name
      from public.collector_schedule s join public.collection_service_area a using(service_area_id)
      join public.collector c using(collector_id) join public.profiles p on p.id=c.user_id
      where s.service_area_id=area and (p_cross_date or s.work_date=p_date)
        and (anytime or s.work_date between today and today+30)
        and (s.work_date<>today or (c.availability_status='available' and
          (anytime or split_part(s.time_slot,'-',2)::time>(clock_timestamp() at time zone 'Asia/Kuala_Lumpur')::time)))
        and s.schedule_status='working' and p.role='collector' and p.status='active' and p.deleted_at is null
        and nullif(trim(c.vehicle_no),'') is not null and nullif(trim(c.assigned_area),'') is not null
        and not exists(select 1 from public.bin_clearance other where other.schedule_id=s.schedule_id and other.task_id<>p_task and other.status<>'cancelled')
        and not exists(select 1 from public.pickup_task h join public.booking_appointment b using(booking_id)
          where h.collector_id=c.collector_id and b.pickup_date=s.work_date and b.pickup_time=s.time_slot
          and h.task_status<>'cancelled' and b.booking_status not in ('cancelled','rejected'))
        and private.area_capacity(area,s.work_date,s.time_slot)+case when (old_slot.work_date,old_slot.time_slot,old_slot.service_area_id)
          =(s.work_date,s.time_slot,area) then 1 else 0 end > private.area_booked(area,s.work_date,s.time_slot)
        and private.scheduled_slot_capacity(s.work_date,s.time_slot)+case when (old_slot.work_date,old_slot.time_slot)
          =(s.work_date,s.time_slot) then 1 else 0 end > private.slot_booking_count(s.work_date,s.time_slot)
    ), choices as (
      select distinct on (case when p_cross_date then collector_id else schedule_id end)
        schedule_id,time_slot,collector_name,vehicle_no,area_name,work_date from eligible
      order by (case when p_cross_date then collector_id else schedule_id end),
        abs(work_date-today),work_date desc,time_slot,schedule_id
    )
    select coalesce(jsonb_agg(case when p_cross_date then to_jsonb(o) else to_jsonb(o)-'work_date' end
      order by abs(o.work_date-today),o.work_date desc,o.time_slot,o.collector_name,o.schedule_id),'[]')
    from choices o
  );
end $$;
create or replace function public.bin_clearance_options(p_task uuid,p_date date)
returns jsonb language sql stable security definer set search_path='' as $$
  select smart_bin_private.clearance_shift_options(p_task,p_date,false);
$$;
create or replace function public.bin_clearance_anytime_options(p_task uuid)
returns jsonb language sql stable security definer set search_path='' as $$
  select smart_bin_private.clearance_shift_options(p_task,null,true);
$$;

create or replace function public.advance_bin_clearance(p_task uuid,p_revision integer,p_action text,p_photo text default null)
returns void language plpgsql security definer set search_path='' as $$
declare job public.bin_clearance; shift public.collector_schedule; sensor smart_bin_private.device;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then raise exception 'Collector access required.'; end if;
  perform private.timetable_lock();
  perform 1 from public.smart_bin where bin_code=(select bin_code from public.bin_clearance where task_id=p_task) for update;
  select * into job from public.bin_clearance where task_id=p_task for update;
  select s.* into shift from public.collector_schedule s join public.collector c using(collector_id)
    where s.schedule_id=job.schedule_id and c.user_id=auth.uid();
  if not found then raise exception 'Assigned collector required.'; end if;
  if job.revision is distinct from p_revision then raise exception 'Task changed. Refresh first.'; end if;
  if p_action='start' and job.status='assigned' then
    if not smart_bin_private.clearance_anytime(job.bin_code) then
      if shift.work_date<>private.kl_today() then raise exception 'Start on the scheduled day.'; end if;
      if exists(select 1 from public.bin_clearance t join public.collector_schedule s using(schedule_id)
        where s.collector_id=shift.collector_id and t.status in ('en_route','arrived')
          and not smart_bin_private.clearance_anytime(t.bin_code)) then raise exception 'Finish your active clearance first.'; end if;
      if exists(select 1 from public.pickup_task where collector_id=shift.collector_id and task_status in ('en_route','arrived'))
        then raise exception 'Finish your active home pickup first.'; end if;
    end if;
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

create or replace function private.prevent_overlapping_clearance_journey() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.task_status='en_route' and old.task_status is distinct from new.task_status then
    perform private.timetable_lock();
    if exists(select 1 from public.bin_clearance t join public.collector_schedule s using(schedule_id)
      where s.collector_id=new.collector_id and t.status in ('en_route','arrived')
        and not smart_bin_private.clearance_anytime(t.bin_code)) then raise exception 'Finish the active Smart Bin clearance first.'; end if;
  end if;
  return new;
end $$;

revoke all on function smart_bin_private.clearance_anytime(text),smart_bin_private.clearance_shift_options(uuid,date,boolean)
  from public,anon,authenticated,service_role;
revoke all on function public.bin_clearance_anytime_options(uuid) from public,anon,authenticated,service_role;
grant execute on function public.bin_clearance_anytime_options(uuid) to authenticated;
notify pgrst,'reload schema';
commit;
