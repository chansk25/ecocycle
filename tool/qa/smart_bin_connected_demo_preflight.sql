-- Read-only schema/constraint review. No account identities or credentials.
select jsonb_build_object(
 'read_only',current_setting('transaction_read_only'),
 'constraints',(select jsonb_agg(jsonb_build_object('table',c.conrelid::regclass::text,'name',c.conname,
   'definition',pg_get_constraintdef(c.oid)) order by c.conrelid::regclass::text,c.conname)
   from pg_constraint c where c.conrelid in ('public.qr_code_session'::regclass,'public.disposal_record'::regclass)),
 'functions',(select jsonb_agg(jsonb_build_object('name',p.proname,'body_md5',md5(replace(p.prosrc,E'\r\n',E'\n'))) order by p.proname)
   from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'
     and p.proname in ('get_smart_bin_demo','smart_bin_demo_step','admin_set_smart_bin_demo_access')),
 'origin_triggers',(select jsonb_agg(jsonb_build_object('name',t.tgname,'definition',pg_get_triggerdef(t.oid),'enabled',t.tgenabled) order by t.tgname)
   from pg_trigger t where t.tgname in ('sb_session_keep_origin','sb_disposal_keep_origin') and not t.tgisinternal),
 'origin_function',(select jsonb_build_object('body_md5',md5(replace(p.prosrc,E'\r\n',E'\n')),
   'config',p.proconfig,'anon_execute',has_function_privilege('anon',p.oid,'EXECUTE'),
   'authenticated_execute',has_function_privilege('authenticated',p.oid,'EXECUTE'),
   'service_role_execute',has_function_privilege('service_role',p.oid,'EXECUTE'))
   from pg_proc p where p.oid=to_regprocedure('smart_bin_demo_private.keep_origin()')),
 'columns',(select jsonb_agg(jsonb_build_object('table',table_name,'name',column_name,'nullable',is_nullable) order by table_name,ordinal_position)
   from information_schema.columns where table_schema='public' and table_name in ('qr_code_session','disposal_record'))
) as connected_demo_preflight;
