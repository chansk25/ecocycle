-- FYP configuration approved by the owner: Segamat town and surroundings.
-- Circular coverage, NOT the administrative boundary of the whole district.
-- Run as postgres after collector_planning_20261110.sql. Reuses named area.
-- Only the named existing Collector is scheduled. A second Collector is NOT
-- fabricated: create their account, then save/publish their own weekly template.
begin;
do $$
declare owner_id uuid; collector_value uuid; area_value uuid; request jsonb; preview jsonb;
begin
 select id into strict owner_id from public.profiles where lower(email)='ecocycle081@gmail.com'
   and role='admin' and status='active' and deleted_at is null;
 select c.collector_id into strict collector_value from public.collector c join public.profiles p on p.id=c.user_id
   where lower(p.email)='chansoonkit1225@gmail.com' and p.role='collector' and p.status='active' and p.deleted_at is null;
 perform set_config('request.jwt.claim.sub',owner_id::text,true);
 perform set_config('request.jwt.claim.role','authenticated',true);
 select service_area_id into area_value from public.collection_service_area
   where name in ('Segamat town & surroundings','Segamat town & surroundings (FYP)')
   order by (name='Segamat town & surroundings') desc limit 1;
 area_value:=public.admin_save_collection_area(jsonb_build_object(
   'service_area_id',area_value,'name','Segamat town & surroundings',
   'latitude',2.4656793,'longitude',102.9013747,'radius_km',10,'is_active',true));
 perform public.admin_save_schedule_template(jsonb_build_object(
   'collector_id',collector_value,'service_area_id',area_value,
   'effective_from',private.kl_today()+1,'is_active',true,'auto_extend',true,
   'weekly_slots',jsonb_build_object(
     '1',jsonb_build_array('09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00'),
     '2',jsonb_build_array('09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00'),
     '3',jsonb_build_array('09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00'),
     '4',jsonb_build_array('09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00'),
     '5',jsonb_build_array('09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00'),
     '6',jsonb_build_array('09:00-11:00','11:00-13:00'),'7','[]'::jsonb)));
 -- Replace only the four explicitly closed QA slots from the previous review.
 -- All other already-published days (including leave/off days) are preserved.
 if exists(select 1 from public.collector_schedule where collector_id=collector_value
   and work_date>=private.kl_today()+1 and note='QA ONLY 2026-11-16 completed: test capacity closed; no actual pickup.') then
   request:=jsonb_build_object('collector_id',collector_value,'mode','template','from','2026-11-17',
     'to','2026-11-17','fill_only',false,'note','FYP service schedule approved by project owner.');
   preview:=public.admin_plan_collector_schedule(request);
   if not (preview->>'can_publish')::boolean then raise exception 'Schedule conflict: %',preview; end if;
   perform public.admin_plan_collector_schedule(request,true,preview->>'preview_token');
 end if;
 request:=jsonb_build_object('collector_id',collector_value,'mode','template',
   'from',private.kl_today()+1,'to',private.kl_today()+30,'fill_only',true,
   'note','FYP Segamat weekly template: Mon-Fri full day, Sat morning, Sun off.');
 preview:=public.admin_plan_collector_schedule(request);
 if (preview->>'can_publish')::boolean then
   perform public.admin_plan_collector_schedule(request,true,preview->>'preview_token');
 elsif exists(select 1 from jsonb_array_elements(preview->'rows') r where r->>'action'='conflict') then
   raise exception 'Schedule conflict: %',preview;
 end if;
end $$;
commit;
