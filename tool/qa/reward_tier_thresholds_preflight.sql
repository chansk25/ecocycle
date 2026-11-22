-- Read-only dependency and proposed tier-impact summary.
with earnings as (
 select a.reward_account_id,a.tier_level,
 coalesce(sum(case when t.transaction_type='earn' then t.points::bigint
 when t.transaction_type='adjust' and original.transaction_type='earn' then t.points::bigint else 0 end),0) as earned
 from public.reward_account a left join public.reward_transaction t using(reward_account_id)
 left join public.reward_transaction original on original.reward_transaction_id=t.reverses_transaction_id
 group by a.reward_account_id,a.tier_level
), proposed as (
 select *,case when earned>=200 then 'gold' when earned>=100 then 'silver' else 'basic' end as new_tier from earnings
)
select exists(select 1 from pg_proc where oid=to_regprocedure('reward_private.refresh_tier(uuid)') and md5(replace(prosrc,E'\r\n',E'\n'))='22108b9df8848711d019f52bbb59f865') as expected_tier_function,
  to_regclass('reward_private.tier_benefit_policy') is not null as level_benefits_present,
  count(*) as wallets,count(*) filter(where tier_level is distinct from new_tier) as tiers_to_change from proposed;
