begin;
set transaction read only;
-- Backend-enforced read-only item-type reward preflight/verification. No credentials or account IDs.
select jsonb_build_object(
  'checked_at',clock_timestamp(),
  'read_only',current_setting('transaction_read_only'),
  'database',current_database(),
  'reward_core',(select jsonb_build_object('signature',oid::regprocedure::text,'body_md5',md5(replace(prosrc,E'\r\n',E'\n'))) from pg_proc where oid=to_regprocedure('reward_private.post_verified_earn(uuid,text,uuid,text,timestamp with time zone,numeric,text)')),
  'demo_enabled',(select enabled from private.app_setting where setting_key='demo_arrival'),
  'demo_helper_postgres_execute',has_function_privilege('postgres','private.demo_enabled()','EXECUTE'),
  'demo_schema_exists',to_regnamespace('smart_bin_demo_private') is not null,
  'changed_functions',(select jsonb_agg(jsonb_build_object('signature',p.oid::regprocedure::text,'body_md5',md5(replace(p.prosrc,E'\r\n',E'\n')),'security_definer',p.prosecdef,'config',p.proconfig,'anon_execute',has_function_privilege('anon',p.oid,'EXECUTE'),'authenticated_execute',has_function_privilege('authenticated',p.oid,'EXECUTE'),'service_role_execute',has_function_privilege('service_role',p.oid,'EXECUTE')) order by p.oid::regprocedure::text) from pg_proc p where p.oid in (to_regprocedure('public.get_smart_bin_demo(uuid)'),to_regprocedure('public.smart_bin_demo_step(text,text,uuid,text,uuid,text,text,numeric,uuid)'),to_regprocedure('public.admin_create_reward_rule(jsonb)'),to_regprocedure('reward_private.post_verified_earn(uuid,text,uuid,text,timestamptz,numeric,text)'))),
  'demo_functions',(select coalesce(jsonb_agg(jsonb_build_object('signature',p.oid::regprocedure::text,'body_md5',md5(replace(p.prosrc,E'\r\n',E'\n')),'security_definer',p.prosecdef,'config',p.proconfig,'anon_execute',has_function_privilege('anon',p.oid,'EXECUTE'),'authenticated_execute',has_function_privilege('authenticated',p.oid,'EXECUTE'),'service_role_execute',has_function_privilege('service_role',p.oid,'EXECUTE')) order by p.proname),'[]'::jsonb) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('get_smart_bin_demo','admin_set_smart_bin_demo_access','smart_bin_demo_step')),
  'connected_columns',(select jsonb_agg(jsonb_build_object('table',table_name,'name',column_name,'type',data_type,'nullable',is_nullable,'default',column_default) order by table_name,ordinal_position) from information_schema.columns where table_schema='public' and table_name in ('qr_code_session','disposal_record')),
  'active_smart_bin_rules',(select count(*) from public.reward_rule where source_type='smart_bin_disposal' and is_active and effective_from<=now() and (effective_to is null or now()<effective_to)),
  'columns',(select jsonb_agg(jsonb_build_object('name',column_name,'type',data_type,'nullable',is_nullable) order by ordinal_position)
    from information_schema.columns where table_schema='public' and table_name='smart_bin'),
  'counts',jsonb_build_object('bins',(select count(*) from public.smart_bin),
    'archived',(select count(*) from public.smart_bin b where to_jsonb(b)->>'archived_at' is not null),
    'devices',(select count(*) from smart_bin_private.device),
    'qr_sessions',(select count(*) from public.qr_code_session),
    'disposals',(select count(*) from public.disposal_record)),
  'fingerprints',jsonb_build_object(
    'demo_access',(select md5(coalesce(jsonb_agg(to_jsonb(a) order by customer_id)::text,'[]')) from smart_bin_demo_private.access a),
    'reward_rules',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by rule_id)::text,'[]')) from public.reward_rule r),
    'old_demo_workspaces',(select md5(coalesce(jsonb_agg(to_jsonb(w) order by customer_id)::text,'[]')) from smart_bin_demo_private.workspace w),
    'bin_with_archive',(select md5(coalesce(jsonb_agg(to_jsonb(b) order by b.bin_code)::text,'[]')) from public.smart_bin b),
    'bin_attributes',(select md5(coalesce(jsonb_agg(to_jsonb(b)-'archived_at' order by b.bin_code)::text,'[]')) from public.smart_bin b),
    'devices',(select md5(coalesce(jsonb_agg(to_jsonb(d) order by device_id)::text,'[]')) from smart_bin_private.device d),
    'qr_sessions',(select md5(coalesce(jsonb_agg(to_jsonb(s)-'is_demo' order by qr_session_id)::text,'[]')) from public.qr_code_session s),
    'disposals',(select md5(coalesce(jsonb_agg(to_jsonb(d)-'is_demo' order by disposal_id)::text,'[]')) from public.disposal_record d),
    'wallets',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by reward_account_id)::text,'[]')) from public.reward_account r),
    'ledger',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by reward_transaction_id)::text,'[]')) from public.reward_transaction r),
    'profile_points',(select md5(coalesce(jsonb_agg(jsonb_build_array(id,reward_points) order by id)::text,'[]')) from public.profiles),
    'audits',(select md5(coalesce(jsonb_agg(to_jsonb(a) order by audit_id)::text,'[]')) from public.audit_log a),
    'existing_functions',(select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,'')||coalesce(p.proconfig::text,'')||p.prosecdef::text,'|' order by p.oid::regprocedure::text))
      from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private')
      and p.proname not in ('get_smart_bin_demo','smart_bin_demo_step','post_verified_earn','admin_create_reward_rule')),
    'all_table_columns',(select md5(string_agg(table_schema||'.'||table_name||'.'||column_name||':'||data_type||':'||is_nullable||':'||coalesce(column_default,''),'|' order by table_schema,table_name,ordinal_position)) from information_schema.columns where table_schema in ('public','private','reward_private','smart_bin_private','smart_bin_demo_private')),
    'all_constraints',(select md5(string_agg(c.conname||':'||pg_get_constraintdef(c.oid),'|' order by c.oid)) from pg_constraint c join pg_namespace n on n.oid=c.connamespace where n.nspname in ('public','private','reward_private','smart_bin_private','smart_bin_demo_private')),
    'other_table_columns',(select md5(string_agg(table_schema||'.'||table_name||'.'||column_name||':'||data_type||':'||is_nullable||':'||coalesce(column_default,''),'|' order by table_schema,table_name,ordinal_position))
      from information_schema.columns where table_schema in ('public','private','reward_private','smart_bin_private') and not(table_schema='public' and table_name in ('smart_bin','qr_code_session','disposal_record'))),
    'other_policies',(select md5(string_agg(schemaname||'.'||tablename||'.'||policyname||':'||permissive||':'||roles::text||':'||cmd||':'||coalesce(qual,'')||':'||coalesce(with_check,''),'|' order by schemaname,tablename,policyname))
      from pg_policies where schemaname in ('public','private','reward_private','smart_bin_private') and policyname<>'sb_directory_not_archived'),
    'foreign_keys',(select md5(string_agg(c.oid::regclass::text||c.conname||pg_get_constraintdef(c.oid),'|' order by c.oid))
      from pg_constraint c where c.contype='f' and c.confrelid='public.smart_bin'::regclass)
  ),
  'save_function',(select md5(replace(prosrc,E'\r\n',E'\n')) from pg_proc
    where oid=to_regprocedure('public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb)')),
  'archive_functions',(select coalesce(jsonb_agg(jsonb_build_object(
    'signature',p.oid::regprocedure::text,'name',p.proname,
    'body_md5',md5(replace(p.prosrc,E'\r\n',E'\n')),'security_definer',p.prosecdef,
    'empty_search_path',coalesce('search_path=""'=any(p.proconfig),false),
    'anon_execute',has_function_privilege('anon',p.oid,'EXECUTE'),
    'authenticated_execute',has_function_privilege('authenticated',p.oid,'EXECUTE'),
    'service_role_execute',has_function_privilege('service_role',p.oid,'EXECUTE')) order by p.proname),'[]'::jsonb)
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','smart_bin_private')
      and p.proname in ('admin_list_smart_bins','admin_archive_smart_bin','admin_delete_smart_bin','preserve_archived_bin','require_current_device_bin','admin_restore_smart_bin','admin_list_smart_bins_sorted','admin_list_smart_bin_disposals')),
  'triggers',(select jsonb_agg(jsonb_build_object('name',t.tgname,'enabled',t.tgenabled,'definition',pg_get_triggerdef(t.oid)) order by t.tgname)
    from pg_trigger t where not t.tgisinternal and t.tgrelid in ('public.smart_bin'::regclass,'smart_bin_private.device'::regclass)),
  'archive_policy',(select jsonb_build_object('mode',permissive,'roles',roles,'command',cmd,'condition',qual)
    from pg_policies where schemaname='public' and tablename='smart_bin' and policyname='sb_directory_not_archived'),
  'archive_constraint',(select pg_get_constraintdef(oid) from pg_constraint
    where conrelid='public.smart_bin'::regclass and conname='sb_archived_unavailable'),
  'rls_enabled',(select relrowsecurity from pg_class where oid='public.smart_bin'::regclass),
  'direct_writes_denied',(select bool_and(not has_table_privilege(r.name,'public.smart_bin','INSERT,UPDATE,DELETE')
    and not has_any_column_privilege(r.name,'public.smart_bin','INSERT,UPDATE')) from (values('anon'),('authenticated')) r(name))
) as item_type_reward_verification;




rollback;
