-- Local candidate. Separate owner approval required before live SQL.
-- Adds one private policy row and future tier-aware voucher redemption.
-- Installation changes no existing balances, offers, entitlements or rewards.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';

do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('public.get_reward_catalogue(uuid)') and md5(replace(prosrc,E'\r\n',E'\n'))='fb0eb520f93b1844bbab7525a6a70326')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.redeem_reward_offer(uuid,text)') and md5(replace(prosrc,E'\r\n',E'\n'))='b9e2f01e2e654975c58a770a733dd205') then
    raise exception 'Unexpected voucher functions. Review before adding tier benefits.';
  end if;
end $$;

create table reward_private.tier_benefit_policy (
  policy_id boolean primary key default true check(policy_id),
  silver_percent smallint not null check(silver_percent between 0 and 50),
  gold_percent smallint not null check(gold_percent between silver_percent and 50),
  revision bigint not null default 1 check(revision>0),
  updated_at timestamptz not null default now() check(isfinite(updated_at)),
  updated_by uuid
);
alter table reward_private.tier_benefit_policy enable row level security;
revoke all on reward_private.tier_benefit_policy from public,anon,authenticated,service_role;
insert into reward_private.tier_benefit_policy(policy_id,silver_percent,gold_percent) values(true,5,10);

create function public.get_reward_tier_benefits()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role
    and not exists(select 1 from public.customer c where c.user_id=auth.uid() and reward_private.eligible(c.customer_id)) then
    raise exception 'Active customer or administrator required.' using errcode='42501';
  end if;
  return (select jsonb_build_object('silver_percent',silver_percent,'gold_percent',gold_percent,'revision',revision)
    from reward_private.tier_benefit_policy where policy_id);
end $$;

create function public.admin_get_reward_tier_benefits()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Administrator required.' using errcode='42501'; end if;
  return (select to_jsonb(p) from reward_private.tier_benefit_policy p where policy_id);
end $$;

create function public.admin_save_reward_tier_benefits(p_silver_percent integer,p_gold_percent integer,p_expected_revision bigint)
returns jsonb language plpgsql security definer set search_path='' as $$
declare previous reward_private.tier_benefit_policy%rowtype; result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Administrator required.' using errcode='42501'; end if;
  if p_silver_percent is null or p_gold_percent is null or p_silver_percent not between 0 and 50
    or p_gold_percent not between p_silver_percent and 50 then
    raise exception 'Use whole percentages from 0 to 50. Gold must be at least Silver.' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(735031);
  select * into previous from reward_private.tier_benefit_policy where policy_id for update;
  if p_expected_revision is distinct from previous.revision then
    raise exception 'Level benefits changed. Refresh before editing.' using errcode='40001'; end if;
  if (previous.silver_percent,previous.gold_percent)=(p_silver_percent,p_gold_percent) then return to_jsonb(previous); end if;
  update reward_private.tier_benefit_policy set silver_percent=p_silver_percent,gold_percent=p_gold_percent,
    revision=revision+1,updated_at=now(),updated_by=auth.uid() where policy_id returning to_jsonb(tier_benefit_policy) into result;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
    values(auth.uid(),'admin','reward.tier_benefits_updated','tier_benefit_policy','global','Updated reward level benefits',
      jsonb_build_object('previous',to_jsonb(previous),'current',result));
  return result;
end $$;

create function reward_private.voucher_benefit_quote(p_account uuid,p_base_cost integer)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare policy reward_private.tier_benefit_policy%rowtype; tier text; percent integer; cost integer;
begin
  select * into policy from reward_private.tier_benefit_policy where policy_id;
  if policy.policy_id is null then raise exception 'Level benefits are unavailable.'; end if;
  select tier_level into tier from public.reward_account where reward_account_id=p_account;
  tier:=coalesce(tier,'basic');
  percent:=case tier when 'gold' then policy.gold_percent when 'silver' then policy.silver_percent else 0 end;
  cost:=greatest(1,((p_base_cost::bigint*(100-percent)+99)/100)::integer);
  return jsonb_build_object('base_points_cost',p_base_cost,'points_cost',cost,'tier_level',tier,
    'discount_percent',percent,'policy_revision',policy.revision);
end $$;

create or replace function public.get_reward_catalogue(p_after uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare admin_actor boolean; account uuid;
begin
  admin_actor:=public.current_app_role()='admin'::public.app_role;
  if not coalesce(admin_actor,false) and not exists(select 1 from public.customer c where c.user_id=auth.uid() and reward_private.eligible(c.customer_id)) then
    raise exception 'Active customer required.'; end if;
  select a.reward_account_id into account from public.reward_account a join public.customer c using(customer_id) where c.user_id=auth.uid();
  return (select coalesce(jsonb_agg(to_jsonb(t)||case when admin_actor then '{}'::jsonb
    else jsonb_build_object('benefit_quote',reward_private.voucher_benefit_quote(account,t.points_cost)) end order by t.offer_id),'[]')
    from (select * from public.reward_offer o
      where o.deleted_at is null and not exists(select 1 from public.reward_offer newer where newer.offer_key=o.offer_key and newer.version>o.version)
        and (admin_actor or (o.is_active and o.available_from<=now() and (o.available_to is null or o.available_to>now())))
        and (p_after is null or o.offer_id>p_after) order by o.offer_id limit 21) t);
end $$;

create function reward_private.redeem_with_tier_benefit(p_offer_id uuid,p_key text,p_expected_points integer,p_expected_revision bigint,p_expected_tier text)
returns uuid language plpgsql security definer set search_path='' as $$
declare customer uuid; account uuid; offer public.reward_offer%rowtype; previous public.reward_redemption%rowtype;
  entitlement uuid:=gen_random_uuid(); movement uuid:=gen_random_uuid(); quote jsonb; cost integer;
begin
  if p_key is null or length(trim(p_key)) not between 1 and 160 then raise exception 'Invalid redemption request.'; end if;
  perform pg_advisory_xact_lock(735031);
  select c.customer_id into customer from public.customer c where c.user_id=auth.uid() and reward_private.eligible(c.customer_id);
  if customer is null then raise exception 'Active customer required.'; end if;
  account:=reward_private.provision(customer);
  perform 1 from public.reward_account where reward_account_id=account for update;
  select * into previous from public.reward_redemption where idempotency_key=p_key;
  if previous.redemption_id is not null then
    if previous.reward_account_id<>account or previous.offer_id is distinct from p_offer_id then raise exception 'Conflicting redemption retry.'; end if;
    return previous.redemption_id;
  end if;
  select * into offer from public.reward_offer where offer_id=p_offer_id for update;
  if offer.offer_id is null or offer.deleted_at is not null or not offer.is_active or offer.available_from>now() or offer.available_to<=now()
    or (offer.stock_limit is not null and offer.redeemed_count>=offer.stock_limit) then raise exception 'Voucher is unavailable.'; end if;
  quote:=reward_private.voucher_benefit_quote(account,offer.points_cost);
  cost:=(quote->>'points_cost')::integer;
  if p_expected_points is not null and (p_expected_points<>cost or p_expected_revision is distinct from (quote->>'policy_revision')::bigint
    or p_expected_tier is distinct from quote->>'tier_level') then
    raise exception 'Voucher point cost changed. Refresh and confirm again.' using errcode='40001'; end if;
  if (select total_points from public.reward_account where reward_account_id=account)<cost then raise exception 'Not enough reward points.'; end if;
  insert into public.reward_redemption(redemption_id,reward_account_id,offer_id,reward_transaction_id,idempotency_key,expires_at)
    values(entitlement,account,p_offer_id,movement,p_key,now()+make_interval(days=>offer.validity_days));
  insert into public.reward_transaction(reward_transaction_id,reward_account_id,source_type,source_id,points,transaction_type,
    idempotency_key,balance_after,actor_user_id,calculation_breakdown)
    values(movement,account,'reward_redemption',entitlement,-cost,'redeem','redeem:'||entitlement,0,auth.uid(),
      jsonb_build_object('kind','tier_voucher_redemption','benefit',quote));
  update public.reward_offer set redeemed_count=redeemed_count+1 where offer_id=p_offer_id;
  return entitlement;
end $$;

create function public.redeem_reward_offer_with_benefit(p_offer_id uuid,p_key text,p_expected_points integer,p_expected_revision bigint,p_expected_tier text)
returns uuid language plpgsql security definer set search_path='' as $$
begin
  if p_expected_points is null or p_expected_points<1 or p_expected_revision is null or p_expected_tier is null then
    raise exception 'Refresh the voucher point cost before redeeming.' using errcode='22023'; end if;
  return reward_private.redeem_with_tier_benefit(p_offer_id,p_key,p_expected_points,p_expected_revision,p_expected_tier);
end $$;

-- Earlier clients consented to the standard cost. They receive the server's
-- current benefit as well, which can never charge more than that standard cost.
create or replace function public.redeem_reward_offer(p_offer_id uuid,p_key text)
returns uuid language plpgsql security definer set search_path='' as $$
begin
  return reward_private.redeem_with_tier_benefit(p_offer_id,p_key,null,null,null);
end $$;

revoke all on function reward_private.voucher_benefit_quote(uuid,integer),reward_private.redeem_with_tier_benefit(uuid,text,integer,bigint,text)
  from public,anon,authenticated,service_role;
revoke all on function public.get_reward_tier_benefits(),public.admin_get_reward_tier_benefits(),
  public.admin_save_reward_tier_benefits(integer,integer,bigint),public.redeem_reward_offer_with_benefit(uuid,text,integer,bigint,text)
  from public,anon,authenticated,service_role;
grant execute on function public.get_reward_tier_benefits(),public.admin_get_reward_tier_benefits(),
  public.admin_save_reward_tier_benefits(integer,integer,bigint),public.redeem_reward_offer_with_benefit(uuid,text,integer,bigint,text)
  to authenticated;
notify pgrst,'reload schema';
commit;
