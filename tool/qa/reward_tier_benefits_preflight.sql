-- Read only. Dependencies and unused names for tier benefit settings.
select
  exists(select 1 from pg_proc where oid=to_regprocedure('public.get_reward_catalogue(uuid)') and md5(replace(prosrc,E'\r\n',E'\n'))='fb0eb520f93b1844bbab7525a6a70326') as expected_0,
  exists(select 1 from pg_proc where oid=to_regprocedure('public.redeem_reward_offer(uuid,text)') and md5(replace(prosrc,E'\r\n',E'\n'))='b9e2f01e2e654975c58a770a733dd205') as expected_1,
  to_regclass('reward_private.tier_benefit_policy') is null as policy_name_unused,
  to_regprocedure('public.get_reward_tier_benefits()') is null as read_name_unused,
  to_regprocedure('public.redeem_reward_offer_with_benefit(uuid,text,integer,bigint,text)') is null as redeem_name_unused,
  to_regprocedure('reward_private.refresh_tier(uuid)') is not null as tier_calculation_present;
