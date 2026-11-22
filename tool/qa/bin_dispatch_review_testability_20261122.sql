-- Read-only testability inspection. No device credentials or person identities.
select jsonb_build_object(
 'anytime_policy',(select prosrc from pg_proc where oid=to_regprocedure('smart_bin_private.clearance_anytime(text)')),
 'related_public_functions',(select jsonb_agg(proname order by proname) from pg_proc where pronamespace='public'::regnamespace and proname~'(rfid|clearance|demo.*bin|bin.*demo)'),
 'current_tasks',(select jsonb_agg(jsonb_build_object('bin_code',t.bin_code,'location',b.location_name,'fill_level',b.fill_level,'status',t.status,'rfid_managed',t.rfid_managed,'work_date',s.work_date)) from public.bin_clearance t join public.smart_bin b using(bin_code) left join public.collector_schedule s using(schedule_id) where t.status not in ('completed','cancelled'))
) as testability;
