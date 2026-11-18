-- Install after collector_planning_20261110.sql and smart_bin_notifications_20261118.sql.
-- Date links use the existing notification.related_code field. Historic rows are preserved.
begin;

do $$
begin
  if to_regprocedure('private.collection_schedule_plan(jsonb,boolean,text,uuid)') is null
     or to_regprocedure('private.save_collector_schedule(uuid,date,text[],text,boolean)') is null
     or to_regprocedure('public.admin_copy_collector_week(uuid,date)') is null then
    raise exception 'Install the collector timetable and planning migrations first.';
  end if;
end $$;

create or replace function private.notify_collector_schedule_date(
  p_recipient uuid, p_day date, p_title text, p_body text
) returns void language sql security invoker set search_path='' as $$
  insert into public.notification(recipient_id, category, event_key, title, body, related_code)
  select p_recipient, s.category, s.event_key, p_title, p_body, to_char(p_day,'YYYY-MM-DD')
  from public.notification_setting s
  where s.event_key='collector_schedule' and s.enabled and p_recipient is not null;
$$;
revoke all on function private.notify_collector_schedule_date(uuid,date,text,text)
  from public, anon, authenticated, service_role;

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
 perform private.notify_collector_schedule_date(user_id,
   (select min((x->>'date')::date) from jsonb_array_elements(rows) x where x->>'action'='publish'),
   'Your schedule was updated', count_days||' days updated. Open My schedule for details.');
 end if;
 return result;
end $$;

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
 if p_notify then perform private.notify_collector_schedule_date(staff,p_date,'Your schedule changed','Open My schedule for details.'); end if;
end $$;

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
  perform private.notify_collector_schedule_date(staff_user,greatest(p_week_start,private.kl_today()),'Your weekly schedule changed',
    'Your schedule for the week of '||to_char(p_week_start,'DD Mon YYYY')||' was updated. Open My schedule.');
  return n;
end $$;

commit;
