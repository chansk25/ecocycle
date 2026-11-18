begin;
set transaction read only;
select jsonb_build_object(
  'read_only',current_setting('transaction_read_only'),
  'delete_functions',(select coalesce(jsonb_agg(jsonb_build_object('signature',p.oid::regprocedure::text,'body_md5',md5(replace(p.prosrc,E'\r\n',E'\n')),'security_definer',p.prosecdef,'config',p.proconfig,'anon_execute',has_function_privilege('anon',p.oid,'EXECUTE'),'authenticated_execute',has_function_privilege('authenticated',p.oid,'EXECUTE'),'service_role_execute',has_function_privilege('service_role',p.oid,'EXECUTE')) order by p.proname),'[]') from pg_proc p where p.pronamespace in ('public'::regnamespace,'reward_private'::regnamespace) and p.proname in ('admin_create_reward_rule','admin_list_reward_rules','admin_save_reward_rule','admin_change_reward_rule_state','guard_rule','admin_delete_reward_rule')),
  'reward_rule_columns',(select jsonb_agg(jsonb_build_object('name',column_name,'type',data_type,'nullable',is_nullable,'default',column_default) order by ordinal_position) from information_schema.columns where table_schema='public' and table_name='reward_rule'),
  'deleted_rows',(select count(*) from public.reward_rule r where to_jsonb(r)->>'deleted_at' is not null),
  'dependency_functions',(select jsonb_agg(jsonb_build_object('signature',p.oid::regprocedure::text,'body_md5',md5(replace(p.prosrc,E'\r\n',E'\n'))) order by p.proname) from pg_proc p where p.oid in (to_regprocedure('public.admin_create_reward_rule(jsonb)'),to_regprocedure('public.admin_set_reward_rule_active(uuid,boolean)'),to_regprocedure('reward_private.guard_rule()'))),
  'active_admins',(select count(*) from public.profiles where role::text='admin' and status='active' and deleted_at is null),
  'rules',(select coalesce(jsonb_agg(jsonb_build_object('rule_id',rule_id,'rule_key',rule_key,'version',version,
    'item_category',item_category,'base_points',base_points,'weight_points_per_kg',weight_points_per_kg,
    'campaign_bonus_points',campaign_bonus_points,'max_points',max_points,'is_active',is_active,
    'effective_from',effective_from,'effective_to',effective_to) order by item_category,version),'[]')
    from public.reward_rule where source_type='smart_bin_disposal'),
  'existing_rule_hashes',(select coalesce(jsonb_object_agg(rule_id,md5((to_jsonb(r)-'deleted_at')::text)),'{}') from public.reward_rule r),
  'audit_fingerprint',(select md5(coalesce(jsonb_agg(to_jsonb(a) order by audit_id)::text,'[]')) from public.audit_log a),
  'audit_count',(select count(*) from public.audit_log),
  'fingerprints',jsonb_build_object(
    'wallets',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by reward_account_id)::text,'[]')) from public.reward_account r),
    'ledger',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by reward_transaction_id)::text,'[]')) from public.reward_transaction r),
    'profile_points',(select md5(coalesce(jsonb_agg(jsonb_build_array(id,reward_points) order by id)::text,'[]')) from public.profiles),
    'qr_sessions',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by qr_session_id)::text,'[]')) from public.qr_code_session r),
    'disposals',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by disposal_id)::text,'[]')) from public.disposal_record r),
    'bins',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by bin_code)::text,'[]')) from public.smart_bin r),
    'devices',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by device_id)::text,'[]')) from smart_bin_private.device r),
    'demo_access',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by customer_id)::text,'[]')) from smart_bin_demo_private.access r),
    'demo_workspace',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by customer_id)::text,'[]')) from smart_bin_demo_private.workspace r),
    'functions',(select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,'')||coalesce(p.proconfig::text,'')||p.prosecdef::text,'|' order by p.oid::regprocedure::text))
      from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private','smart_bin_demo_private') and p.proname not in ('admin_create_reward_rule','admin_list_reward_rules','admin_save_reward_rule','admin_change_reward_rule_state','guard_rule','admin_delete_reward_rule')),
    'existing_constraints',(select md5(string_agg(c.conname||':'||pg_get_constraintdef(c.oid),'|' order by c.oid)) from pg_constraint c join pg_namespace n on n.oid=c.connamespace where n.nspname in ('public','private','reward_private','smart_bin_private','smart_bin_demo_private') and c.conname<>'reward_rule_deleted_inactive'),
    'columns',(select md5(string_agg(table_schema||'.'||table_name||'.'||column_name||':'||data_type||':'||is_nullable||':'||coalesce(column_default,''),'|' order by table_schema,table_name,ordinal_position))
      from information_schema.columns where table_schema in ('public','private','reward_private','smart_bin_private','smart_bin_demo_private') and not(table_schema='public' and table_name='reward_rule' and column_name='deleted_at'))
  )
) as rule_delete_verification;
rollback;
