-- Read-only metadata and aggregate fingerprints; no customer identities/output.
select jsonb_build_object(
  'wallet_rpc_body_md5',(select md5(regexp_replace(prosrc,'[[:space:]]','','g'))
    from pg_proc where oid='public.get_reward_wallet()'::regprocedure),
  'rpc_security_definer',(select prosecdef from pg_proc where oid='public.get_reward_wallet()'::regprocedure),
  'rpc_config',(select proconfig from pg_proc where oid='public.get_reward_wallet()'::regprocedure),
  'authenticated_execute',has_function_privilege('authenticated','public.get_reward_wallet()','EXECUTE'),
  'anonymous_execute',has_function_privilege('anon','public.get_reward_wallet()','EXECUTE'),
  'service_role_execute',has_function_privilege('service_role','public.get_reward_wallet()','EXECUTE'),
  'wallet_count',(select count(*) from public.reward_account),
  'wallet_points',(select coalesce(sum(total_points::bigint),0) from public.reward_account),
  'wallet_fingerprint',(select md5(coalesce(jsonb_agg(to_jsonb(a) order by a.reward_account_id)::text,'[]')) from public.reward_account a),
  'ledger_count',(select count(*) from public.reward_transaction),
  'ledger_fingerprint',(select md5(coalesce(jsonb_agg(to_jsonb(t) order by t.reward_transaction_id)::text,'[]')) from public.reward_transaction t),
  'profile_points_fingerprint',(select md5(coalesce(jsonb_agg(jsonb_build_object('id',p.id,'points',p.reward_points) order by p.id)::text,'[]')) from public.profiles p),
  'other_function_fingerprint',(select md5(coalesce(string_agg(pg_get_functiondef(p.oid)||coalesce(p.proacl::text,''),E'\n' order by p.oid),'empty'))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where p.prokind='f'
      and n.nspname in ('public','reward_private','smart_bin_private') and p.oid<>'public.get_reward_wallet()'::regprocedure),
  'table_schema_fingerprint',(select md5(coalesce(jsonb_agg(to_jsonb(c) order by c.table_schema,c.table_name,c.ordinal_position)::text,'[]'))
    from information_schema.columns c where c.table_schema in ('public','reward_private','smart_bin_private')),
  'reconciliation_errors',(select count(*) from public.reward_account a join public.customer c using(customer_id)
    join public.profiles p on p.id=c.user_id where a.total_points<>p.reward_points or a.total_points<>
      (select coalesce(sum(t.points::bigint),0) from public.reward_transaction t where t.reward_account_id=a.reward_account_id))
) as verification;
