-- Incremental migration: collector_timetable_20261102.sql must already be installed.
-- No guessed areas/hours; no leave-request workflow; preserves shared Reward guards.
begin;
create table if not exists public.collection_service_area (
  service_area_id uuid primary key default gen_random_uuid(),
  name text not null unique check(length(trim(name)) between 1 and 100),
  latitude double precision not null check(latitude between -90 and 90),
  longitude double precision not null check(longitude between -180 and 180),
  radius_km numeric(6,2) not null check(radius_km between 0.1 and 100),
  is_active boolean not null default true,
  created_by uuid references public.profiles(id), updated_by uuid references public.profiles(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.collector_schedule_template (
  template_id uuid primary key default gen_random_uuid(),
  collector_id uuid not null unique references public.collector(collector_id),
  service_area_id uuid not null references public.collection_service_area(service_area_id),
  weekly_slots jsonb not null check(jsonb_typeof(weekly_slots)='object'),
  effective_from date not null, effective_to date,
  is_active boolean not null default true, auto_extend boolean not null default false,
  created_by uuid references public.profiles(id), updated_by uuid references public.profiles(id),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  last_generated_at timestamptz, last_generation_error text,
  check(effective_to is null or effective_to>=effective_from)
);
alter table public.collector_schedule add column if not exists service_area_id uuid references public.collection_service_area;
alter table public.collector_schedule add column if not exists template_id uuid references public.collector_schedule_template;
alter table public.collector_schedule add column if not exists schedule_source text not null default 'legacy'
  check(schedule_source in ('legacy','manual','template','copy'));
alter table public.booking_appointment add column if not exists service_area_id uuid references public.collection_service_area;
create index if not exists collector_schedule_area_idx on public.collector_schedule(service_area_id,work_date,time_slot);
create index if not exists booking_area_idx on public.booking_appointment(service_area_id,pickup_date,pickup_time);
alter table public.collection_service_area enable row level security;
alter table public.collector_schedule_template enable row level security;
revoke all on public.collection_service_area,public.collector_schedule_template from public,anon,authenticated;

create or replace function private.collection_distance_km(a double precision,b double precision,c double precision,d double precision)
returns double precision language sql immutable set search_path='' as $$
 select 6371.0088*2*asin(sqrt(least(1.0,greatest(0.0,
 power(sin(radians(c-a)/2),2)+cos(radians(a))*cos(radians(c))*power(sin(radians(d-b)/2),2)))));
$$;
create or replace function private.collection_area(p_lat double precision,p_lng double precision)
returns uuid language sql stable security definer set search_path='' as $$
 select service_area_id from public.collection_service_area
 where is_active and p_lat between -90 and 90 and p_lng between -180 and 180
 and private.collection_distance_km(p_lat,p_lng,latitude,longitude)<=radius_km
 order by private.collection_distance_km(p_lat,p_lng,latitude,longitude),service_area_id limit 1;
$$;
create or replace function private.area_capacity(p_area uuid,p_date date,p_slot text)
returns integer language sql stable security definer set search_path='' as $$
 select count(*)::integer from public.collector_schedule s join public.collector c using(collector_id)
 join public.profiles p on p.id=c.user_id
 where s.service_area_id is not distinct from p_area and s.work_date=p_date and s.time_slot=p_slot
 and s.schedule_status='working' and p.role='collector' and p.status='active' and p.deleted_at is null
 and nullif(trim(c.vehicle_no),'') is not null and nullif(trim(c.assigned_area),'') is not null;
$$;
create or replace function private.area_booked(p_area uuid,p_date date,p_slot text)
returns integer language sql stable security definer set search_path='' as $$
 select count(*)::integer from public.booking_appointment where coalesce(service_area_id,private.collection_area(pickup_lat,pickup_lng)) is not distinct from p_area
 and pickup_date=p_date and pickup_time=p_slot and booking_status not in ('cancelled','rejected');
$$;

create or replace function public.admin_collection_planning()
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
 return jsonb_build_object('areas',(select coalesce(jsonb_agg(to_jsonb(a) order by name),'[]') from public.collection_service_area a),
 'templates',(select coalesce(jsonb_agg(to_jsonb(t) order by collector_id),'[]') from public.collector_schedule_template t),
 'today',private.kl_today(),'legacy_slots',(select count(*) from public.collector_schedule where work_date>=private.kl_today()
 and schedule_status='working' and service_area_id is null));
end $$;
create or replace function public.admin_save_collection_area(p_area jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare a public.collection_service_area%rowtype; id uuid; old public.collection_service_area%rowtype;
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
 perform private.timetable_lock(); a:=jsonb_populate_record(null::public.collection_service_area,p_area);
 id:=coalesce(a.service_area_id,gen_random_uuid());
 select * into old from public.collection_service_area where service_area_id=id for update;
 if old.service_area_id is not null and (a.latitude,a.longitude,a.radius_km,coalesce(a.is_active,true))
 is distinct from (old.latitude,old.longitude,old.radius_km,old.is_active)
 and (exists(select 1 from public.booking_appointment where coalesce(service_area_id,private.collection_area(pickup_lat,pickup_lng))=id and pickup_date>=private.kl_today()
 and booking_status not in ('cancelled','rejected','completed')) or exists(select 1 from public.collector_schedule
 where service_area_id=id and work_date>=private.kl_today() and schedule_status='working')) then
 raise exception 'This area has published working slots or open bookings. Keep its boundary, or clear unused schedules before changing it.'; end if;
 insert into public.collection_service_area(service_area_id,name,latitude,longitude,radius_km,is_active,created_by,updated_by)
 values(id,trim(a.name),a.latitude,a.longitude,a.radius_km,coalesce(a.is_active,true),auth.uid(),auth.uid())
 on conflict(service_area_id) do update set name=excluded.name,latitude=excluded.latitude,longitude=excluded.longitude,
 radius_km=excluded.radius_km,is_active=excluded.is_active,updated_by=auth.uid(),updated_at=now();
 perform private.audit('collector.area_saved','collection_service_area',id::text,'Service area saved',jsonb_build_object('name',a.name));
 return id;
end $$;
create or replace function public.admin_save_schedule_template(p_template jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare t public.collector_schedule_template%rowtype; id uuid; day text;
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
 perform private.timetable_lock(); t:=jsonb_populate_record(null::public.collector_schedule_template,p_template);
 if not exists(select 1 from public.collector c join public.profiles p on p.id=c.user_id where c.collector_id=t.collector_id
 and p.role='collector' and p.status='active' and p.deleted_at is null) then raise exception 'Choose an active collector.'; end if;
 if not exists(select 1 from public.collection_service_area where service_area_id=t.service_area_id and is_active) then raise exception 'Choose an active service area.'; end if;
 if t.weekly_slots is null or jsonb_typeof(t.weekly_slots)<>'object' or (select count(*) from jsonb_object_keys(t.weekly_slots))<>7 then
 raise exception 'Provide all seven weekdays.'; end if;
 for i in 1..7 loop
 day:=i::text;
 if jsonb_typeof(t.weekly_slots->day) is distinct from 'array' then raise exception 'Provide working slots for every weekday.'; end if;
 if exists(select 1 from jsonb_array_elements_text(t.weekly_slots->day) x where x is null or x not in ('09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00')) then raise exception 'Invalid template slot.'; end if;
 end loop;
 insert into public.collector_schedule_template(collector_id,service_area_id,weekly_slots,effective_from,effective_to,is_active,auto_extend,created_by,updated_by)
 values(t.collector_id,t.service_area_id,t.weekly_slots,t.effective_from,t.effective_to,coalesce(t.is_active,true),coalesce(t.auto_extend,false),auth.uid(),auth.uid())
 on conflict(collector_id) do update set service_area_id=excluded.service_area_id,weekly_slots=excluded.weekly_slots,
 effective_from=excluded.effective_from,effective_to=excluded.effective_to,is_active=excluded.is_active,auto_extend=excluded.auto_extend,
 updated_by=auth.uid(),updated_at=now(),last_generation_error=null returning template_id into id;
 perform private.audit('collector.template_saved','collector_schedule_template',id::text,'Weekly template saved; published slots unchanged','{}');
 return id;
end $$;

-- Shared writer. No client privileges. All callers serialize on timetable_lock.
create or replace function private.write_collection_day(p_collector uuid,p_day date,p_slots text[],p_area uuid,p_note text,p_source text,p_template uuid,p_actor uuid)
returns void language plpgsql security definer set search_path='' as $$
declare slot text; old public.collector_schedule%rowtype; desired text; old_area_cap integer; old_global_cap integer;
begin
 if p_day<private.kl_today() or p_day>private.kl_today()+30 or p_day is null then raise exception 'Choose today through the next 30 days.'; end if;
 if p_slots is null or exists(select 1 from unnest(p_slots) x where x is null or x not in ('09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00')) then raise exception 'Invalid working slots.'; end if;
 if length(coalesce(p_note,''))>500 then raise exception 'Keep the note within 500 characters.'; end if;
 if cardinality(p_slots)>0 and not exists(select 1 from public.collection_service_area where service_area_id=p_area and is_active) then raise exception 'Choose an active service area before publishing working slots.'; end if;
 if not exists(select 1 from public.collector c join public.profiles p on p.id=c.user_id where c.collector_id=p_collector
 and p.role='collector' and p.status='active' and p.deleted_at is null and nullif(trim(c.vehicle_no),'') is not null
 and nullif(trim(c.assigned_area),'') is not null) then raise exception 'Choose an active collector with vehicle and work area set.'; end if;
 foreach slot in array array['09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00'] loop
 select * into old from public.collector_schedule where collector_id=p_collector and work_date=p_day and time_slot=slot for update;
 desired:=case when slot=any(p_slots) then 'working' else 'off' end;
 if p_day=private.kl_today() and split_part(slot,'-',2)::time <= (now() at time zone 'Asia/Kuala_Lumpur')::time then
 if desired is distinct from coalesce(old.schedule_status,'off') then raise exception 'Past time slots cannot be changed.'; end if; continue; end if;
 if exists(select 1 from public.pickup_task t
 join public.booking_appointment b using(booking_id) where t.collector_id=p_collector and b.pickup_date=p_day
 and b.pickup_time=slot and t.task_status<>'cancelled' and b.booking_status not in ('cancelled','rejected')
 and (desired='off' or (old.service_area_id is distinct from p_area and not
 (old.service_area_id is null and coalesce(b.service_area_id,private.collection_area(b.pickup_lat,b.pickup_lng)) is not distinct from p_area)))) then
 raise exception 'Reassign the pickup in % before changing its working slot or area.',slot; end if;
 old_area_cap:=private.area_capacity(old.service_area_id,p_day,slot); old_global_cap:=private.scheduled_slot_capacity(p_day,slot);
 insert into public.collector_schedule(collector_id,work_date,time_slot,schedule_status,note,service_area_id,template_id,schedule_source,created_by,updated_by)
 values(p_collector,p_day,slot,desired,nullif(trim(p_note),''),p_area,p_template,p_source,p_actor,p_actor)
 on conflict(collector_id,work_date,time_slot) do update set schedule_status=excluded.schedule_status,note=excluded.note,
 service_area_id=excluded.service_area_id,template_id=excluded.template_id,schedule_source=excluded.schedule_source,updated_by=p_actor,updated_at=now();
 if private.area_capacity(old.service_area_id,p_day,slot)<old_area_cap
 and private.area_capacity(old.service_area_id,p_day,slot)<private.area_booked(old.service_area_id,p_day,slot) then
 raise exception 'This area has booked pickups in %. Add replacement staff first.',slot; end if;
 if private.scheduled_slot_capacity(p_day,slot)<old_global_cap and private.scheduled_slot_capacity(p_day,slot)<private.slot_booking_count(p_day,slot) then
 raise exception 'Existing bookings need this capacity. Add replacement staff first.'; end if;
 end loop;
end $$;

-- Preview executes the exact writer in a rolled-back subtransaction, then publishes
-- only after a matching fingerprint. Any conflict prevents the entire batch.
create or replace function private.collection_schedule_plan(p_request jsonb,p_publish boolean,p_token text,p_actor uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c uuid:=(p_request->>'collector_id')::uuid; a uuid; t public.collector_schedule_template%rowtype;
 d date; f date:=(p_request->>'from')::date; finish date:=(p_request->>'to')::date; slots text[];
 mode text:=coalesce(p_request->>'mode','batch'); fill_only boolean:=coalesce((p_request->>'fill_only')::boolean,true);
 rows jsonb:='[]'; one jsonb; before_rows jsonb; token text; conflict text; count_days integer:=0; user_id uuid; result jsonb;
begin
 perform private.timetable_lock();
 if f is null or finish is null or f<private.kl_today() or finish>private.kl_today()+30 or finish<f then raise exception 'Choose a range within the next 30 days.'; end if;
 if mode not in ('batch','template','copy') then raise exception 'Invalid planning mode.'; end if;
 select c2.user_id into user_id from public.collector c2 where c2.collector_id=c;
 if user_id is null then raise exception 'Collector not found.'; end if;
 if mode='template' then
 select * into t from public.collector_schedule_template where collector_id=c and is_active;
 if t.template_id is null then raise exception 'Save an active weekly template first.'; end if;
 end if;
 for d in select generate_series(f::timestamp,finish::timestamp,interval '1 day')::date loop
 if mode='batch' and not exists(select 1 from jsonb_array_elements_text(p_request->'weekdays') x where x=extract(isodow from d)::integer::text) then continue; end if;
 if mode='template' and (d<t.effective_from or d>coalesce(t.effective_to,d)) then continue; end if;
 select coalesce(jsonb_agg(to_jsonb(s) order by time_slot),'[]') into before_rows from public.collector_schedule s where collector_id=c and work_date=d;
 if fill_only and jsonb_array_length(before_rows)>0 then
 rows:=rows||jsonb_build_array(jsonb_build_object('date',d,'action','preserved','message','Existing published day kept')); continue; end if;
 a:=case when mode='template' then t.service_area_id else (p_request->>'service_area_id')::uuid end;
 if mode='copy' then
 select array_agg(time_slot order by time_slot) filter(where schedule_status='working'),(array_agg(service_area_id) filter(where service_area_id is not null))[1]
 into slots,a from public.collector_schedule where collector_id=c and work_date=d-7;
 if not exists(select 1 from public.collector_schedule where collector_id=c and work_date=d-7) then continue; end if;
 else select coalesce(array_agg(x),'{}') into slots from jsonb_array_elements_text(case when mode='template' then t.weekly_slots->extract(isodow from d)::integer::text else p_request->'slots' end) x; end if;
 slots:=coalesce(slots,'{}'); conflict:=null;
 begin
 perform private.write_collection_day(c,d,slots,a,p_request->>'note',case when mode='batch' then 'manual' else mode end,t.template_id,p_actor);
 raise exception using errcode='ZP001',message='rollback preview';
 exception when sqlstate 'ZP001' then null; when others then conflict:=sqlerrm; end;
 one:=jsonb_build_object('date',d,'action',case when conflict is null then 'publish' else 'conflict' end,'message',coalesce(conflict,'Ready to publish'),
 'slots',slots,'service_area_id',a,'area_name',(select name from public.collection_service_area where service_area_id=a));
 rows:=rows||jsonb_build_array(one); if conflict is null then count_days:=count_days+1; end if;
 end loop;
 token:=md5(p_request::text||rows::text||coalesce((select jsonb_agg(to_jsonb(s) order by work_date,time_slot)::text from public.collector_schedule s where collector_id=c and work_date between f and finish),'[]')
 ||coalesce((select jsonb_agg(to_jsonb(b) order by booking_id)::text from public.booking_appointment b where pickup_date between f and finish),'[]')||coalesce(t.updated_at::text,''));
 result:=jsonb_build_object('rows',rows,'days_to_publish',count_days,'can_publish',count_days>0 and not exists(select 1 from jsonb_array_elements(rows) x where x->>'action'='conflict'),'preview_token',token);
 if p_publish then
 if p_token is distinct from token then raise exception 'The schedule changed. Preview again before publishing.'; end if;
 if not (result->>'can_publish')::boolean then raise exception 'Resolve the conflicts before publishing.'; end if;
 for one in select x from jsonb_array_elements(rows) x where x->>'action'='publish' loop
 select coalesce(array_agg(x),'{}') into slots from jsonb_array_elements_text(one->'slots') x;
 perform private.write_collection_day(c,(one->>'date')::date,slots,(one->>'service_area_id')::uuid,p_request->>'note',case when mode='batch' then 'manual' else mode end,t.template_id,p_actor);
 end loop;
 perform private.audit('collector.schedule_batch','collector',c::text,'Published '||count_days||' schedule days',jsonb_build_object('from',f,'to',finish,'mode',mode));
 perform private.notify(user_id,'collector_schedule','Your schedule was updated',count_days||' days updated. Open My schedule for details.',null,null,null);
 end if;
 return result;
end $$;
create or replace function public.admin_plan_collector_schedule(p_request jsonb,p_publish boolean default false,p_preview_token text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
 return private.collection_schedule_plan(p_request,p_publish,p_preview_token,auth.uid());
end $$;

-- A bounded daily maintenance task: append missing days only, never rewrite.
create or replace function private.extend_collection_schedules()
returns integer language plpgsql security definer set search_path='' as $$
declare t public.collector_schedule_template%rowtype; request jsonb; preview jsonb; n integer:=0;
begin
 perform private.timetable_lock();
 for t in select * from public.collector_schedule_template where is_active and auto_extend
 and effective_from<=private.kl_today()+30 and coalesce(effective_to,private.kl_today()+30)>=private.kl_today()+1 order by collector_id loop
 begin
 request:=jsonb_build_object('mode','template','collector_id',t.collector_id,'from',greatest(private.kl_today()+1,t.effective_from),'to',least(private.kl_today()+30,coalesce(t.effective_to,private.kl_today()+30)),'fill_only',true,'note','Automatically extended from weekly template');
 preview:=private.collection_schedule_plan(request,false,null,t.updated_by);
 if (preview->>'can_publish')::boolean then
 perform private.collection_schedule_plan(request,true,preview->>'preview_token',t.updated_by);
 n:=n+(preview->>'days_to_publish')::integer;
 elsif exists(select 1 from jsonb_array_elements(preview->'rows') x where x->>'action'='conflict') then raise exception 'Automatic extension has conflicts. Preview the template to see details.'; end if;
 update public.collector_schedule_template set last_generated_at=now(),last_generation_error=null where template_id=t.template_id;
 exception when others then update public.collector_schedule_template set last_generation_error=left(sqlerrm,500) where template_id=t.template_id; end;
 end loop; return n;
end $$;
create or replace function public.admin_extend_collection_schedules()
returns integer language plpgsql security definer set search_path='' as $$
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
 return private.extend_collection_schedules();
end $$;

create or replace function public.pickup_slot_availability_at(p_date date,p_lat double precision,p_lng double precision)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare a uuid; label text; result jsonb;
begin
 if auth.uid() is null or public.current_app_role() is null then raise exception 'Active account required.'; end if;
 if p_date is null then raise exception 'Choose a pickup date.'; end if;
 a:=private.collection_area(p_lat,p_lng); select name into label from public.collection_service_area where service_area_id=a;
 select jsonb_agg(jsonb_build_object('slot',slot,'capacity',cap,'booked',booked,'available',available,'service_area_id',a,'area_name',label,
 'reason',case when p_lat is null or p_lng is null then 'Select a pickup point' when a is null then 'Outside service area'
 when cap=0 then 'No service scheduled' when available=0 then 'Fully booked' else null end) order by slot) into result
 from (select slot,case when a is null then 0 else private.area_capacity(a,p_date,slot) end cap,private.area_booked(a,p_date,slot) booked,
 case when a is null then 0 else greatest(0,least(private.area_capacity(a,p_date,slot)-private.area_booked(a,p_date,slot),
 private.scheduled_slot_capacity(p_date,slot)-private.slot_booking_count(p_date,slot))) end available
 from unnest(array['09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00']) slot) x;
 return result;
end $$;

-- The public booking function below inserts GPS in the initial row so that this
-- trigger validates both the chosen area and capacity in the same transaction.
create or replace function private.enforce_slot_capacity()
returns trigger language plpgsql security definer set search_path='' as $$
declare cap integer; taken integer; a uuid;
begin
 if new.booking_status in ('cancelled','rejected','completed') then return new; end if;
 if tg_op='UPDATE' and new.pickup_date is not distinct from old.pickup_date and new.pickup_time is not distinct from old.pickup_time
 and new.pickup_lat is not distinct from old.pickup_lat and new.pickup_lng is not distinct from old.pickup_lng
 and new.service_area_id is not distinct from old.service_area_id and old.booking_status not in ('cancelled','rejected','completed') then return new; end if;
 perform private.timetable_lock(); a:=private.collection_area(new.pickup_lat,new.pickup_lng);
 if a is null then raise exception 'The selected pickup point is outside the active service areas.'; end if;
 new.service_area_id:=a; cap:=private.area_capacity(a,new.pickup_date,new.pickup_time);
 select count(*) into taken from public.booking_appointment b where coalesce(b.service_area_id,private.collection_area(b.pickup_lat,b.pickup_lng))=a and b.pickup_date=new.pickup_date
 and b.pickup_time=new.pickup_time and b.booking_status not in ('cancelled','rejected') and b.booking_id<>new.booking_id;
 if cap=0 then raise exception 'No collection service is scheduled in this area for this time.'; end if;
 if taken>=cap then raise exception 'This area and pickup slot are fully booked.'; end if;
 if (select count(*) from public.booking_appointment b where b.pickup_date=new.pickup_date and b.pickup_time=new.pickup_time
 and b.booking_status not in ('cancelled','rejected') and b.booking_id<>new.booking_id)>=private.scheduled_slot_capacity(new.pickup_date,new.pickup_time) then
 raise exception 'Existing bookings use the remaining capacity. Choose another time.'; end if;
 return new;
end $$;
drop trigger if exists enforce_slot_capacity on public.booking_appointment;
create trigger enforce_slot_capacity before insert or update of pickup_date,pickup_time,pickup_lat,pickup_lng,service_area_id,booking_status on public.booking_appointment
for each row execute function private.enforce_slot_capacity();

revoke all on function private.collection_distance_km(double precision,double precision,double precision,double precision),private.collection_area(double precision,double precision),
private.area_capacity(uuid,date,text),private.area_booked(uuid,date,text),private.write_collection_day(uuid,date,text[],uuid,text,text,uuid,uuid),
private.collection_schedule_plan(jsonb,boolean,text,uuid),private.extend_collection_schedules() from public,anon,authenticated,service_role;
revoke all on function public.admin_collection_planning(),public.admin_save_collection_area(jsonb),public.admin_save_schedule_template(jsonb),
public.admin_plan_collector_schedule(jsonb,boolean,text),public.admin_extend_collection_schedules(),public.pickup_slot_availability_at(date,double precision,double precision) from public,anon;
grant execute on function public.admin_collection_planning(),public.admin_save_collection_area(jsonb),public.admin_save_schedule_template(jsonb),
public.admin_plan_collector_schedule(jsonb,boolean,text),public.admin_extend_collection_schedules(),public.pickup_slot_availability_at(date,double precision,double precision) to authenticated;
-- Additional compatibility functions follow before COMMIT.

create or replace function public.create_customer_pickup_booking(
  p_item_id uuid, p_pickup_address text, p_pickup_date date, p_pickup_time text,
  p_pickup_lat double precision, p_pickup_lng double precision,
  p_data_removal_confirmed boolean, p_factory_reset_allowed boolean,
  p_wipe_certificate_requested boolean, p_payout_method text,
  p_payout_account_name text default null, p_payout_account_ref text default null,
  p_payout_bank_name text default null
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare new_booking uuid;
declare account_ref text;
declare quoted_at timestamptz;
declare owner_id uuid;
begin
  if p_pickup_lat is null or p_pickup_lng is null or
      p_pickup_lat not between -90 and 90 or p_pickup_lng not between -180 and 180 then
    raise exception 'Select a valid pickup point on the map.';
  end if;
  if not coalesce(p_data_removal_confirmed, false) or
     not coalesce(p_factory_reset_allowed, false) then
    raise exception 'Confirm the data wipe consent before booking.';
  end if;
  account_ref := private.check_payout_details(p_payout_method,
    p_payout_account_name, p_payout_account_ref, p_payout_bank_name);
  perform private.timetable_lock();
  if public.current_app_role() is distinct from 'customer'::public.app_role then raise exception 'An active customer account is required.'; end if;
  if p_pickup_address is null or length(trim(p_pickup_address)) not between 10 and 255 then raise exception 'Enter a pickup address between 10 and 255 characters.'; end if;
  perform private.check_customer_pickup_date(p_pickup_date,p_pickup_time);
  select customer_id into owner_id from public.customer where user_id=auth.uid() and customer_status='active';
  if owner_id is null then raise exception 'Customer profile is unavailable.'; end if;
  if not exists(select 1 from public.e_waste_item i join public.price_appraisal a on a.item_id=i.item_id
    where i.item_id=p_item_id and i.customer_id=owner_id and a.estimated_price is not null and a.appraisal_status in ('estimated','confirmed')) then
    raise exception 'Complete a buyback estimate for this device first.'; end if;
  insert into public.booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,pickup_lat,pickup_lng)
  values(owner_id,p_item_id,trim(p_pickup_address),p_pickup_date,p_pickup_time,p_pickup_lat,p_pickup_lng) returning booking_id into new_booking;
  select b.customer_id, a.appraised_at into owner_id, quoted_at
  from public.booking_appointment b
  join lateral (select pa.appraised_at from public.price_appraisal pa
    where pa.item_id = b.item_id order by pa.appraised_at desc limit 1) a on true
  where b.booking_id = new_booking;
  if quoted_at < now() - interval '7 days' then
    raise exception 'This estimate expired on %. Get a new estimate to book.',
      to_char((quoted_at + interval '7 days') at time zone 'Asia/Kuala_Lumpur', 'FMDD Mon YYYY');
  end if;
  update public.booking_appointment
  set pickup_lat = p_pickup_lat, pickup_lng = p_pickup_lng
  where booking_id = new_booking;
  insert into public.data_wipe_consent(booking_id, data_removal_confirmed,
    factory_reset_allowed, certificate_requested)
  values (new_booking, true, true, coalesce(p_wipe_certificate_requested, false));
  insert into public.buyback_payout(booking_id, customer_id, payout_method,
    account_name, account_ref, bank_name)
  values (new_booking, owner_id, p_payout_method,
    case when p_payout_method = 'cash' then null else trim(p_payout_account_name) end,
    account_ref,
    case when p_payout_method = 'bank_transfer' then trim(p_payout_bank_name) end);
  return new_booking;
end;
$$;


create or replace function private.save_collector_schedule(p_collector_id uuid,p_date date,p_working_slots text[],p_note text,p_notify boolean)
returns void language plpgsql security definer set search_path='' as $$
declare area uuid; staff uuid;
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
 perform private.timetable_lock();
 select service_area_id into area from public.collector_schedule where collector_id=p_collector_id and work_date=p_date and service_area_id is not null limit 1;
 perform private.write_collection_day(p_collector_id,p_date,p_working_slots,area,p_note,'manual',null,auth.uid());
 perform private.audit('collector.schedule_changed','collector',p_collector_id::text,'Daily schedule updated',jsonb_build_object('date',p_date));
 select user_id into staff from public.collector where collector_id=p_collector_id;
 if p_notify then perform private.notify(staff,'collector_schedule','Your schedule changed','Open My schedule for details.',null,null,null); end if;
end $$;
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
 if exists(select 1 from public.pickup_task t join public.booking_appointment b using(booking_id) where t.collector_id=affected
 and b.pickup_date>=private.kl_today() and t.task_status not in ('cancelled','completed') and b.booking_status not in ('cancelled','rejected','completed')) then
 raise exception 'Reassign this collector''s open pickups before changing the account or work details.'; end if;
 for slot in select * from public.collector_schedule where collector_id=affected and schedule_status='working' and work_date>=private.kl_today() loop
 if private.area_capacity(slot.service_area_id,slot.work_date,slot.time_slot)-1<private.area_booked(slot.service_area_id,slot.work_date,slot.time_slot)
 or private.scheduled_slot_capacity(slot.work_date,slot.time_slot)-1<private.slot_booking_count(slot.work_date,slot.time_slot) then
 raise exception 'This collector provides capacity for booked pickups. Add replacement staff in the same area first.'; end if;
 end loop; return new;
end $$;
create or replace function public.collector_timetable_planned(p_from date,p_to date,p_collector_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; entries jsonb; capacities jsonb;
begin
 result:=public.collector_timetable(p_from,p_to,p_collector_id);
 select coalesce(jsonb_agg(e||jsonb_build_object('service_area_id',s.service_area_id,'area_name',a.name,'schedule_source',s.schedule_source,'template_id',s.template_id)
 order by s.work_date,s.time_slot),'[]') into entries from jsonb_array_elements(result->'entries') e
 join public.collector_schedule s on s.schedule_id=(e->>'schedule_id')::uuid left join public.collection_service_area a using(service_area_id);
 result:=jsonb_set(result,'{entries}',entries);
 if public.current_app_role()='admin' then
 select coalesce(jsonb_agg(jsonb_build_object('work_date',d::date,'time_slot',slot,'service_area_id',a.service_area_id,'area_name',a.name,
 'capacity',private.area_capacity(a.service_area_id,d::date,slot),'booked',private.area_booked(a.service_area_id,d::date,slot)) order by d,a.name,slot),'[]')
 into capacities from public.collection_service_area a,generate_series(p_from::timestamp,p_to::timestamp,interval '1 day') d,
 unnest(array['09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00']) slot where a.is_active;
 result:=result||jsonb_build_object('area_capacity',capacities);
 end if; return result;
end $$;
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
 and t.booking_id<>b.booking_id and other.pickup_date=b.pickup_date and t.task_status<>'cancelled' and other.booking_status not in ('cancelled','rejected')) as day_tasks,
 (select private.collection_distance_km(other.pickup_lat,other.pickup_lng,b.pickup_lat,b.pickup_lng)
 from public.pickup_task t join public.booking_appointment other using(booking_id) where t.collector_id=c.collector_id and t.booking_id<>b.booking_id
 and other.pickup_date=b.pickup_date and other.pickup_time<b.pickup_time and t.task_status<>'cancelled' and other.booking_status not in ('cancelled','rejected')
 order by other.pickup_time desc limit 1) as previous_stop_km,
 case when p.status<>'active' or p.deleted_at is not null then 'Account inactive'
 when nullif(trim(c.vehicle_no),'') is null or nullif(trim(c.assigned_area),'') is null then 'Vehicle or area missing'
 when s.schedule_status is distinct from 'working' then 'Off duty or no schedule'
 when s.service_area_id is distinct from area then 'Scheduled in a different service area'
 when b.pickup_date=private.kl_today() and c.availability_status<>'available' then 'Not available today'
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
revoke all on function public.collector_timetable_planned(date,date,uuid) from public,anon;
grant execute on function public.collector_timetable_planned(date,date,uuid) to authenticated;
notify pgrst,'reload schema';
commit;
