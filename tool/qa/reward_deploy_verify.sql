-- Aggregate metadata only; no identities, credentials or transaction contents.
select jsonb_build_object(
  'checked_at',now(),
  'wallet_count',(select count(*) from public.reward_account),
  'transaction_count',(select count(*) from public.reward_transaction),
  'rule_count',(select count(*) from public.reward_rule),
  'wallet_points',(select coalesce(sum(total_points),0) from public.reward_account),
  'nonzero_profile_count',(select count(*) from public.profiles where reward_points<>0),
  'reconciliation_failures',(select count(*) from public.reward_account a
    join public.customer c using(customer_id) join public.profiles p on p.id=c.user_id
    where a.total_points<>p.reward_points or a.total_points<>(select coalesce(sum(t.points),0)
      from public.reward_transaction t where t.reward_account_id=a.reward_account_id)),
  'rls_enabled',(select bool_and(relrowsecurity) from pg_class where oid in
    ('public.reward_account'::regclass,'public.reward_transaction'::regclass,'public.reward_rule'::regclass)),
  'direct_table_access_denied',(select bool_and(not has_table_privilege(r.name,t.name,'SELECT,INSERT,UPDATE,DELETE'))
    from (values('anon'),('authenticated'),('service_role')) r(name)
    cross join (values('public.reward_account'),('public.reward_transaction'),('public.reward_rule')) t(name)),
  'private_execute_grants',(select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    cross join (values('anon'),('authenticated'),('service_role')) r(name)
    where n.nspname='reward_private' and has_function_privilege(r.name,p.oid,'EXECUTE')),
  'wallet_rpc_ready',to_regprocedure('public.get_reward_wallet()') is not null,
  'profile_guard_patched',(select position('reward_projection_v1' in prosrc)>0 from pg_proc
    where oid='public.prevent_profile_role_escalation()'::regprocedure)
) as deployment_verification;
