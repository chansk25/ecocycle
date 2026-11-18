-- Read-only verification for administrator enablement corrections.
with directory as (
-- Read-only post-deployment checks. No identities, credentials or raw history.
select jsonb_build_object(
  'checked_at',clock_timestamp(),
  'columns',(select jsonb_agg(column_name order by ordinal_position) from information_schema.columns
    where table_schema='public' and table_name='smart_bin'),
  'primary_key',(select jsonb_agg(a.attname order by k.n) from pg_constraint c
    cross join unnest(c.conkey) with ordinality k(attnum,n)
    join pg_attribute a on a.attrelid=c.conrelid and a.attnum=k.attnum
    where c.conrelid='public.smart_bin'::regclass and c.contype='p'),
  'old_location_table_removed',to_regclass('public.bin_location') is null,
  'legacy_bin_columns',(select count(*) from information_schema.columns where
    (table_schema='public' and table_name in ('smart_bin','qr_code_session','disposal_record')
      or table_schema='smart_bin_private' and table_name='device')
    and column_name in ('bin_id','location_id','operating_status')),
  'old_uuid_rpc_removed',to_regprocedure('public.create_smart_bin_qr_session(uuid)') is null
    and to_regprocedure('public.provision_smart_bin_device(uuid,text)') is null,
  'code_rpc_ready',to_regprocedure('public.create_smart_bin_qr_session(text)') is not null
    and to_regprocedure('public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb)') is not null,
  'bin_summary',(select jsonb_agg(jsonb_build_object('bin_code',bin_code,'location_name',location_name,
    'address',address,'latitude',latitude,'longitude',longitude,
    'status',status,'fill_level',fill_level,'last_updated',last_updated) order by bin_code) from public.smart_bin),
  'invalid_codes',(select count(*) from public.smart_bin where bin_code !~ '^[A-Z0-9][A-Z0-9_-]{0,49}$'),
  'invalid_statuses',(select count(*) from public.smart_bin where status not in ('normal','almost_full','full','unavailable')),
  'counts',jsonb_build_object('bins',(select count(*) from public.smart_bin),
    'qr_sessions',(select count(*) from public.qr_code_session),
    'disposals',(select count(*) from public.disposal_record),
    'devices',(select count(*) from smart_bin_private.device)),
  'rls_enabled',(select bool_and(relrowsecurity) from pg_class where oid in
    ('public.smart_bin'::regclass,'public.qr_code_session'::regclass,'public.disposal_record'::regclass,'smart_bin_private.device'::regclass)),
  'active_role_restriction_installed',exists(select 1 from pg_policies where schemaname='public'
    and tablename='smart_bin' and policyname='sb_directory_active_role' and permissive='RESTRICTIVE'),
  'anonymous_directory_read_denied',not has_table_privilege('anon','public.smart_bin','SELECT'),
  'directory_policies',(select jsonb_agg(jsonb_build_object('name',policyname,'mode',permissive,'roles',roles,'qual',qual)
    order by policyname) from pg_policies where schemaname='public' and tablename='smart_bin'),
  'direct_app_writes_denied',(select bool_and(not has_table_privilege(r.name,'public.smart_bin','INSERT,UPDATE,DELETE')
    and not has_any_column_privilege(r.name,'public.smart_bin','INSERT,UPDATE')) from (values('anon'),('authenticated')) r(name)),
  'private_execute_grants',(select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    cross join (values('anon'),('authenticated'),('service_role')) r(name)
    where n.nspname='smart_bin_private' and has_function_privilege(r.name,p.oid,'EXECUTE')),
  'public_mutation_grants',(select jsonb_agg(to_jsonb(x)) from (
    select p.oid::regprocedure::text as signature,
      has_function_privilege('anon',p.oid,'EXECUTE') as anonymous,
      has_function_privilege('authenticated',p.oid,'EXECUTE') as authenticated,
      has_function_privilege('service_role',p.oid,'EXECUTE') as service_role,
      p.prosecdef,coalesce('search_path=""'=any(p.proconfig),false) as empty_search_path
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'
      and p.proname in ('admin_save_smart_bin','create_smart_bin_qr_session','provision_smart_bin_device',
        'smart_bin_device_telemetry','verify_smart_bin_qr_session','record_smart_bin_disposal')
    order by signature
  ) x),
  'fingerprints',jsonb_build_object(
    'wallet_rows',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by r.reward_account_id)::text,'[]')) from public.reward_account r),
    'reward_ledger',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by r.reward_transaction_id)::text,'[]')) from public.reward_transaction r),
    'profile_point_projection',(select md5(coalesce(jsonb_agg(jsonb_build_array(id,reward_points) order by id)::text,'[]')) from public.profiles)),
  'unrelated_functions_fingerprint',(select md5(string_agg(
    p.oid::regprocedure::text||coalesce(p.prosrc,'')||coalesce(p.proacl::text,''),'|' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private')
      and p.proname not in ('create_smart_bin_qr_session','provision_smart_bin_device','smart_bin_device_telemetry',
        'verify_smart_bin_qr_session','abort_smart_bin_session','record_smart_bin_disposal','admin_save_smart_bin','admin_save_smart_bin_location'))
) as verification
)
select jsonb_build_object(
  'directory',verification,
  'save_function',(
    select jsonb_build_object('signature',p.oid::regprocedure::text,
      'security_definer',p.prosecdef,
      'empty_search_path',coalesce('search_path=""'=any(p.proconfig),false),
      'anonymous_execute',has_function_privilege('anon',p.oid,'EXECUTE'),
      'authenticated_execute',has_function_privilege('authenticated',p.oid,'EXECUTE'),
      'service_role_execute',has_function_privilege('service_role',p.oid,'EXECUTE'),
      'normalized_source_fingerprint',md5(replace(p.prosrc,E'\r\n',E'\n')),
      'active_admin_guard',strpos(p.prosrc,'smart_bin_private.admin_actor()')>0,
      'requires_recent_fill_to_enable',strpos(p.prosrc,'perform smart_bin_private.require_fresh_monitoring(old_row)')>0,
      'requires_connected_device_to_enable',strpos(p.prosrc,'require_fresh_monitoring')>0
        or (strpos(p.prosrc,'connection_checked_at')>0 and strpos(p.prosrc,'d.last_seen_at')>0))
    from pg_proc p where p.oid=to_regprocedure('public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb)')
  ),
  'all_other_functions_fingerprint',(
    select md5(string_agg(p.oid::regprocedure::text||coalesce(p.prosrc,'')||
      coalesce(p.proacl::text,'')||coalesce(p.proconfig::text,'')||p.prosecdef::text,
      '|' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname in ('public','private','reward_private','smart_bin_private')
      and p.oid is distinct from to_regprocedure('public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb)')
  ),
  'qr_readiness_guard_present',exists(select 1 from pg_proc p where p.oid=to_regprocedure('smart_bin_private.lock_available_bin(text)') and strpos(p.prosrc,'require_fresh_monitoring')>0)
) as manual_enable_verification from directory;
