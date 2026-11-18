-- Run with Supabase db query --read-only. No customer rows emitted.
select jsonb_build_object(
  'new_function_present',to_regprocedure('public.admin_search_reward_accounts(text,uuid,integer)') is not null,
  'wallet_columns',(select jsonb_agg(jsonb_build_object('name',column_name,'type',data_type) order by ordinal_position)
    from information_schema.columns where table_schema='public' and table_name='reward_account'),
  'profile_search_columns',(select jsonb_agg(column_name order by column_name)
    from information_schema.columns where table_schema='public' and table_name='profiles' and column_name in ('email','display_name')),
  'function_metadata',(select jsonb_build_object('definition',pg_get_functiondef(p.oid),'security_definer',p.prosecdef,'configuration',p.proconfig,'grants',p.proacl)
    from pg_proc p where p.oid=to_regprocedure('public.admin_search_reward_accounts(text,uuid,integer)')),
  'original_read_function_md5',(select md5(pg_get_functiondef(p.oid)) from pg_proc p where p.oid=to_regprocedure('public.admin_reward_accounts(uuid,integer)')),
  'wallet_md5',(select md5(coalesce(jsonb_agg(to_jsonb(a) order by reward_account_id)::text,'[]')) from public.reward_account a),
  'ledger_md5',(select md5(coalesce(jsonb_agg(to_jsonb(t) order by reward_transaction_id)::text,'[]')) from public.reward_transaction t)
) as wallet_search_verification;
