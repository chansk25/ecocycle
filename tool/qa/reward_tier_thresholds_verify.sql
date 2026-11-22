-- Read-only exact installed-function and derived tier consistency checks.
select (select md5(replace(prosrc,E'\r\n',E'\n'))='01ede12d06f92593288102c68bfce0c9' and prosecdef and proconfig @> array['search_path=""']
 from pg_proc where oid=to_regprocedure('reward_private.refresh_tier(uuid)')) as approved_tier_function,
 not exists(select 1 from unnest(array['anon','authenticated','service_role']) r
 where has_function_privilege(r,'reward_private.refresh_tier(uuid)','execute')) as tier_function_private,
 not exists(select 1 from public.reward_account a where a.tier_level is distinct from (
 select case when coalesce(sum(case when t.transaction_type='earn' then t.points::bigint
 when t.transaction_type='adjust' and original.transaction_type='earn' then t.points::bigint else 0 end),0)>=200 then 'gold'
 when coalesce(sum(case when t.transaction_type='earn' then t.points::bigint
 when t.transaction_type='adjust' and original.transaction_type='earn' then t.points::bigint else 0 end),0)>=100 then 'silver' else 'basic' end
 from public.reward_transaction t left join public.reward_transaction original on original.reward_transaction_id=t.reverses_transaction_id
 where t.reward_account_id=a.reward_account_id)) as wallet_tiers_match_thresholds;
