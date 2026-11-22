-- Read-only operational readiness and current API definitions. No identities.
select jsonb_build_object(
 'task_columns',(select jsonb_agg(jsonb_build_object('name',column_name,'nullable',is_nullable,'default',column_default) order by ordinal_position) from information_schema.columns where table_schema='public' and table_name='bin_clearance'),
 'task_counts',(select coalesce(jsonb_object_agg(status,n),'{}') from (select status,count(*) n from public.bin_clearance group by status) s),
 'bin_counts',(select jsonb_build_object('nearly_full_70_89',count(*) filter(where fill_level>=70 and fill_level<90),'full_90_plus',count(*) filter(where fill_level>=90)) from public.smart_bin where archived_at is null),
 'working_shifts_today',(select count(*) from public.collector_schedule where work_date=(now() at time zone 'Asia/Kuala_Lumpur')::date and schedule_status='working'),
 'working_shifts_next_30_days',(select count(*) from public.collector_schedule where work_date between (now() at time zone 'Asia/Kuala_Lumpur')::date and (now() at time zone 'Asia/Kuala_Lumpur')::date+30 and schedule_status='working'),
 'apis',(select jsonb_object_agg(proname,prosrc) from pg_proc where oid in (to_regprocedure('public.advance_bin_clearance(uuid,integer,text,text)'),to_regprocedure('public.bin_clearance_list(text)')))
) as review;
