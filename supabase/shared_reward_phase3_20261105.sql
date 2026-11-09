-- LOCAL / REVIEW ONLY. Apply separately after deployment approval.
-- Requires the existing feedback_security_20261102 and admin operations setup.
-- No active rates, source adapters, redemption or customer award RPC is installed.
begin;
lock table public.profiles, public.customer in share row exclusive mode;
create schema if not exists reward_private;
revoke all on schema reward_private from public, anon, authenticated, service_role;

create table if not exists public.reward_account (
  reward_account_id uuid primary key default gen_random_uuid(),
  customer_id uuid not null unique references public.customer(customer_id),
  total_points integer not null default 0 check(total_points >= 0),
  tier_level varchar(30) not null default 'basic',
  updated_at timestamptz not null default now()
);
create table if not exists public.reward_rule (
  rule_id uuid primary key default gen_random_uuid(),
  rule_key varchar(100) not null check(length(trim(rule_key)) between 1 and 100),
  version integer not null check(version > 0),
  source_type varchar(50) not null check(source_type in ('smart_bin_disposal','home_collection','marketplace_order')),
  item_category varchar(100) not null check(item_category ~ '^[a-z][a-z0-9_]{0,99}$'),
  base_points integer not null check(base_points >= 0),
  weight_points_per_kg numeric(12,4) not null default 0 check(weight_points_per_kg >= 0 and weight_points_per_kg <> 'NaN'::numeric),
  campaign_bonus_points integer not null default 0 check(campaign_bonus_points >= 0),
  campaign_start_at timestamptz,
  campaign_end_at timestamptz,
  max_points integer not null check(max_points > 0),
  rounding_mode varchar(20) not null default 'floor' check(rounding_mode='floor'),
  effective_from timestamptz not null,
  effective_to timestamptz,
  is_active boolean not null default false,
  created_at timestamptz not null default now(),
  created_by uuid not null references public.profiles(id),
  unique(rule_key,version),
  check(isfinite(effective_from) and (effective_to is null or (isfinite(effective_to) and effective_to>effective_from))),
  check((campaign_start_at is null and campaign_end_at is null and campaign_bonus_points=0)
    or (campaign_start_at is not null and campaign_end_at is not null and
      isfinite(campaign_start_at) and isfinite(campaign_end_at) and campaign_end_at>campaign_start_at))
);
create table if not exists public.reward_transaction (
  reward_transaction_id uuid primary key default gen_random_uuid(),
  reward_account_id uuid not null references public.reward_account(reward_account_id),
  source_type varchar(50) not null check(source_type in ('smart_bin_disposal','home_collection','marketplace_order','legacy_opening_balance','reward_redemption','admin_adjustment')),
  source_id uuid,
  points integer not null default 0 check(points <> 0),
  transaction_type varchar(20) not null default 'earn' check(transaction_type in ('earn','redeem','adjust')),
  created_at timestamptz not null default now(),
  idempotency_key text not null unique check(length(trim(idempotency_key)) between 1 and 160),
  rule_id uuid references public.reward_rule(rule_id),
  balance_after integer not null check(balance_after >= 0),
  reverses_transaction_id uuid references public.reward_transaction(reward_transaction_id),
  actor_user_id uuid references public.profiles(id),
  reason text check(length(trim(reason)) between 1 and 500),
  calculation_breakdown jsonb not null default '{}' check(jsonb_typeof(calculation_breakdown)='object'),
  check(transaction_type <> 'earn' or (points>0 and source_id is not null and rule_id is not null
    and source_type in ('smart_bin_disposal','home_collection','marketplace_order'))),
  check(transaction_type <> 'redeem' or (points<0 and source_id is not null and source_type='reward_redemption')),
  check(transaction_type <> 'adjust' or reason is not null),
  check(reverses_transaction_id is null or transaction_type='adjust')
);
create unique index if not exists reward_earn_source_once on public.reward_transaction(source_type,source_id) where transaction_type='earn';
create unique index if not exists reward_reversal_once on public.reward_transaction(reverses_transaction_id) where reverses_transaction_id is not null;
create index if not exists reward_history_page on public.reward_transaction(reward_account_id,created_at desc,reward_transaction_id desc);

-- Fail closed on unexplained old balances. A reviewed nonzero import must be
-- prepared separately; this migration never resets, invents or discards points.
do $$ begin
  if exists(select 1 from public.profiles p left join public.customer c on c.user_id=p.id
    left join public.reward_account a on a.customer_id=c.customer_id
    where (a.reward_account_id is null and p.reward_points<>0)
       or (p.role='customer' and p.deleted_at is null and c.customer_id is null)) then
    raise exception 'Reward preflight failed: review legacy balances/customer mappings before migration.';
  end if;
end $$;

create or replace function reward_private.eligible(p_customer uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.customer c join public.profiles p on p.id=c.user_id
    where c.customer_id=p_customer and c.customer_status='active' and p.role='customer'
      and p.status='active' and p.deleted_at is null);
$$;
create or replace function reward_private.can_read(p_customer uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.profiles p where p.id=auth.uid() and p.role='admin'
    and p.status='active' and p.deleted_at is null)
    or (reward_private.eligible(p_customer) and exists(select 1 from public.customer c
      where c.customer_id=p_customer and c.user_id=auth.uid()));
$$;

alter table public.reward_account enable row level security;
alter table public.reward_transaction enable row level security;
alter table public.reward_rule enable row level security;
-- RPC reads are deliberately used instead of table grants, so internal reasons,
-- actors and evidence JSON never leak through customer REST or Realtime.
revoke all on public.reward_account,public.reward_transaction,public.reward_rule from public,anon,authenticated,service_role;

create or replace function reward_private.provision(p_customer uuid)
returns uuid language plpgsql security definer set search_path='' as $$
declare a uuid; p public.profiles%rowtype;
begin
  select pr.* into p from public.profiles pr join public.customer c on c.user_id=pr.id
    where c.customer_id=p_customer for update of pr;
  perform 1 from public.customer where customer_id=p_customer for update;
  select reward_account_id into a from public.reward_account where customer_id=p_customer;
  if a is not null then return a; end if;
  if p.id is null or p.role<>'customer' or p.deleted_at is not null then return null; end if;
  if p.reward_points<>0 then raise exception 'Legacy reward balance requires a reviewed import.'; end if;
  insert into public.reward_account(customer_id) values(p_customer)
    on conflict(customer_id) do nothing;
  select reward_account_id into a from public.reward_account where customer_id=p_customer;
  return a;
end $$;
create or replace function reward_private.provision_trigger()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='customer' then perform reward_private.provision(new.customer_id);
  else perform reward_private.provision(c.customer_id) from public.customer c where c.user_id=new.id;
  end if;
  return new;
end $$;
drop trigger if exists reward_provision_customer on public.customer;
create trigger reward_provision_customer after insert on public.customer for each row execute function reward_private.provision_trigger();
drop trigger if exists zz_reward_provision_profile on public.profiles;
create trigger zz_reward_provision_profile after update of role on public.profiles for each row execute function reward_private.provision_trigger();
select reward_private.provision(c.customer_id) from public.customer c join public.profiles p on p.id=c.user_id
  where p.role='customer' and p.deleted_at is null;

-- Preserve the exact installed owner/admin/profile protections. Insert only a
-- reward-specific guard ahead of the existing body; abort on an unknown shape.
do $patch$
declare body text; definition text; prefix text := $guard$
  -- reward_projection_v1: only ledger -> wallet -> profile (three triggers).
  if new.reward_points is distinct from old.reward_points then
    if pg_trigger_depth() >= 3
      and (to_jsonb(new)-'reward_points'-'updated_at')=(to_jsonb(old)-'reward_points'-'updated_at')
      and exists(select 1 from public.reward_account a join public.customer c on c.customer_id=a.customer_id
        where c.user_id=new.id and a.total_points=new.reward_points) then
      return new;
    end if;
    raise exception 'Reward balances may only change through the reward ledger.';
  end if;
$guard$;
begin
  select prosrc,pg_get_functiondef(oid) into body,definition from pg_proc
    where oid='public.prevent_profile_role_escalation()'::regprocedure;
  if position('reward_projection_v1' in body)=0 then
    if body !~ '^\s*begin' or position('Only the owner administrator' in body)=0
      or position('old.reward_points is distinct from new.reward_points' in body)=0 then
      raise exception 'Unknown profile guard: review before installing reward projection.';
    end if;
    definition:=replace(definition,body,regexp_replace(body,'^\s*begin',E'begin\n'||prefix));
    execute definition;
  end if;
end $patch$;

create or replace function reward_private.project_balance()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  update public.profiles set reward_points=new.total_points
    where id=(select user_id from public.customer where customer_id=new.customer_id)
      and reward_points is distinct from new.total_points;
  return new;
end $$;
drop trigger if exists reward_project_balance on public.reward_account;
create trigger reward_project_balance after update of total_points on public.reward_account
  for each row execute function reward_private.project_balance();

create or replace function reward_private.apply_movement()
returns trigger language plpgsql security definer set search_path='' as $$
declare balance bigint; original public.reward_transaction%rowtype;
begin
  if tg_op<>'INSERT' then raise exception 'Reward history is immutable.'; end if;
  select total_points::bigint+new.points into balance from public.reward_account
    where reward_account_id=new.reward_account_id for update;
  if balance is null or balance<0 or balance>2147483647 then raise exception 'Reward balance outside permitted range.'; end if;
  if new.reverses_transaction_id is not null then
    select * into original from public.reward_transaction where reward_transaction_id=new.reverses_transaction_id;
    if original.reward_account_id is distinct from new.reward_account_id or original.reverses_transaction_id is not null
      or new.points::bigint <> -original.points::bigint or new.source_type<>original.source_type
      or new.source_id is distinct from original.source_id then raise exception 'Invalid full reversal.'; end if;
  end if;
  new.balance_after:=balance::integer;
  update public.reward_account set total_points=new.balance_after,updated_at=now() where reward_account_id=new.reward_account_id;
  return new;
end $$;
drop trigger if exists reward_apply_movement on public.reward_transaction;
create trigger reward_apply_movement before insert or update or delete on public.reward_transaction
  for each row execute function reward_private.apply_movement();

-- Private fixture/future-adapter core. Not granted to app, service-role or device.
-- A future adapter must lock its source and independently prove ownership,
-- acceptance time and calibrated weight before invoking this routine.
create or replace function reward_private.post_verified_earn(
  p_customer uuid,p_source text,p_source_id uuid,p_category text,p_completed_at timestamptz,
  p_verified_weight_kg numeric,p_key text
) returns uuid language plpgsql security definer set search_path='' as $$
declare account uuid; rule public.reward_rule%rowtype; prior public.reward_transaction%rowtype;
  amount integer; bonus integer; weight numeric; entry uuid; inputs jsonb;
begin
  if p_source is null or p_source not in ('smart_bin_disposal','home_collection','marketplace_order')
    or p_source_id is null or p_completed_at is null or not isfinite(p_completed_at) or p_completed_at>now()
    or p_key is null or length(trim(p_key)) not between 1 and 160
    or (p_verified_weight_kg is not null and (p_verified_weight_kg<0 or p_verified_weight_kg>1000
      or p_verified_weight_kg='NaN'::numeric)) then raise exception 'Invalid trusted reward inputs.'; end if;
  -- Global ordering before profile/customer/wallet locks also serializes retries
  -- across wallets. Foundation prioritizes correctness over posting throughput.
  perform pg_advisory_xact_lock(735031);
  account:=reward_private.provision(p_customer);
  if account is null or not reward_private.eligible(p_customer) then raise exception 'Active customer required.'; end if;
  perform 1 from public.reward_account where reward_account_id=account for update;
  inputs:=jsonb_build_object('category',p_category,'completed_at',p_completed_at,'verified_weight_kg',p_verified_weight_kg);
  select * into prior from public.reward_transaction where idempotency_key=p_key;
  if prior.reward_transaction_id is null then
    select * into prior from public.reward_transaction where source_type=p_source and source_id=p_source_id and transaction_type='earn';
  end if;
  if prior.reward_transaction_id is not null then
    if prior.reward_account_id<>account or prior.source_type<>p_source or prior.source_id is distinct from p_source_id
      or prior.transaction_type<>'earn' or prior.calculation_breakdown->'inputs' is distinct from inputs then
      raise exception 'Conflicting reward retry.';
    end if;
    return prior.reward_transaction_id;
  end if;
  select * into rule from public.reward_rule where is_active and source_type=p_source and item_category=p_category
    and effective_from<=p_completed_at and (effective_to is null or p_completed_at<effective_to);
  if rule.rule_id is null then raise exception 'No approved active reward rule.'; end if;
  weight:=coalesce(p_verified_weight_kg,0)*rule.weight_points_per_kg;
  bonus:=case when p_completed_at>=rule.campaign_start_at and p_completed_at<rule.campaign_end_at then rule.campaign_bonus_points else 0 end;
  amount:=least(rule.max_points::numeric,floor(rule.base_points::numeric+weight+bonus))::integer;
  if amount=0 then return null; end if;
  insert into public.reward_transaction(reward_account_id,source_type,source_id,points,idempotency_key,rule_id,balance_after,calculation_breakdown)
    values(account,p_source,p_source_id,amount,p_key,rule.rule_id,0,
      jsonb_build_object('inputs',inputs,'base_points',rule.base_points,'weight_points',weight,'campaign_points',bonus,'points',amount))
    returning reward_transaction_id into entry;
  return entry;
end $$;

create or replace function reward_private.reverse_movement(p_transaction uuid,p_key text,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare original public.reward_transaction%rowtype; prior public.reward_transaction%rowtype; entry uuid; customer uuid;
begin
  if p_key is null or length(trim(p_key)) not between 1 and 160 or p_reason is null or length(trim(p_reason)) not between 1 and 500 then
    raise exception 'A valid correction key and reason are required.'; end if;
  perform pg_advisory_xact_lock(735031);
  select * into original from public.reward_transaction where reward_transaction_id=p_transaction;
  if original.reward_transaction_id is null or original.reverses_transaction_id is not null then raise exception 'Invalid reversal target.'; end if;
  select customer_id into customer from public.reward_account where reward_account_id=original.reward_account_id;
  perform reward_private.provision(customer);
  perform 1 from public.reward_account where reward_account_id=original.reward_account_id for update;
  select * into prior from public.reward_transaction where idempotency_key=p_key;
  if prior.reward_transaction_id is not null then
    if prior.reverses_transaction_id is distinct from p_transaction or prior.reason is distinct from p_reason then raise exception 'Conflicting correction retry.'; end if;
    return prior.reward_transaction_id;
  end if;
  if exists(select 1 from public.reward_transaction where reverses_transaction_id=p_transaction) then raise exception 'Movement already reversed.'; end if;
  insert into public.reward_transaction(reward_account_id,source_type,source_id,points,transaction_type,idempotency_key,
    rule_id,balance_after,reverses_transaction_id,reason)
    values(original.reward_account_id,original.source_type,original.source_id,-original.points,'adjust',p_key,original.rule_id,0,p_transaction,p_reason)
    returning reward_transaction_id into entry;
  return entry;
end $$;

-- Explicit safe read shapes. Internal actor/reason/evidence fields are admin-only.
create or replace function public.get_reward_wallet()
returns jsonb language plpgsql security definer set search_path='' as $$
declare customer uuid; account uuid; result jsonb;
begin
  select c.customer_id into customer from public.customer c where c.user_id=auth.uid() and reward_private.eligible(c.customer_id);
  if customer is null then raise exception 'Active customer required.'; end if;
  account:=reward_private.provision(customer);
  select to_jsonb(a)||jsonb_build_object('display_name',p.display_name) into result from public.reward_account a
    join public.customer c on c.customer_id=a.customer_id join public.profiles p on p.id=c.user_id where a.reward_account_id=account;
  return result;
end $$;
create or replace function public.get_reward_history(
  p_account_id uuid,p_before_at timestamptz default null,p_before_id uuid default null,
  p_source text default null,p_type text default null,p_from timestamptz default null,p_to timestamptz default null,p_limit integer default 20
) returns jsonb language plpgsql security definer set search_path='' as $$
declare customer uuid; result jsonb; admin_actor boolean;
begin
  if p_limit is null or p_limit not between 1 and 50 or ((p_before_at is null)<>(p_before_id is null))
    or (p_from is not null and p_to is not null and p_from>=p_to) then raise exception 'Invalid history page.'; end if;
  select customer_id into customer from public.reward_account where reward_account_id=p_account_id;
  if customer is null or not reward_private.can_read(customer) then raise exception 'Reward account access denied.'; end if;
  admin_actor:=public.current_app_role()='admin';
  select coalesce(jsonb_agg(case when admin_actor then to_jsonb(t) else to_jsonb(t)-'actor_user_id'-'reason'-'calculation_breakdown' end
    order by t.created_at desc,t.reward_transaction_id desc),'[]'::jsonb) into result from (
    select * from public.reward_transaction where reward_account_id=p_account_id
      and (p_before_at is null or (created_at,reward_transaction_id)<(p_before_at,p_before_id))
      and (p_source is null or source_type=p_source) and (p_type is null or transaction_type=p_type)
      and (p_from is null or created_at>=p_from) and (p_to is null or created_at<p_to)
      order by created_at desc,reward_transaction_id desc limit p_limit+1) t;
  return jsonb_build_object('rows',result);
end $$;
create or replace function public.admin_reward_accounts(p_after uuid default null,p_limit integer default 20)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.'; end if;
  if p_limit is null or p_limit not between 1 and 50 then raise exception 'Invalid wallet page.'; end if;
  select coalesce(jsonb_agg(to_jsonb(t) order by t.reward_account_id),'[]') into result from (
    select a.*,p.display_name,p.status as profile_status,p.role as profile_role from public.reward_account a
    join public.customer c on c.customer_id=a.customer_id join public.profiles p on p.id=c.user_id
    where p_after is null or a.reward_account_id>p_after order by a.reward_account_id limit p_limit+1) t;
  return result;
end $$;
create or replace function public.get_reward_rules(p_before timestamptz default null,p_before_id uuid default null,p_limit integer default 20)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.'; end if;
  if p_limit is null or p_limit not between 1 and 50 or ((p_before is null)<>(p_before_id is null)) then raise exception 'Invalid rule page.'; end if;
  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc,t.rule_id desc),'[]') into result from (
    select * from public.reward_rule where p_before is null or (created_at,rule_id)<(p_before,p_before_id)
    order by created_at desc,rule_id desc limit p_limit+1) t;
  return result;
end $$;

-- New versions are always inactive. No business rates or caps are seeded.
create or replace function public.admin_create_reward_rule(p_rule jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare rule public.reward_rule%rowtype; id uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.'; end if;
  if p_rule is null or jsonb_typeof(p_rule)<>'object' then raise exception 'Invalid rule.'; end if;
  perform pg_advisory_xact_lock(735032);
  rule:=jsonb_populate_record(null::public.reward_rule,p_rule);
  insert into public.reward_rule(rule_key,version,source_type,item_category,base_points,weight_points_per_kg,
    campaign_bonus_points,campaign_start_at,campaign_end_at,max_points,effective_from,effective_to,created_by)
  values(rule.rule_key,(select coalesce(max(version),0)+1 from public.reward_rule where rule_key=rule.rule_key),rule.source_type,
    rule.item_category,rule.base_points,coalesce(rule.weight_points_per_kg,0),coalesce(rule.campaign_bonus_points,0),
    rule.campaign_start_at,rule.campaign_end_at,rule.max_points,rule.effective_from,rule.effective_to,auth.uid()) returning rule_id into id;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
    values(auth.uid(),'admin','reward.rule_created','reward_rule',id::text,'Created inactive reward rule version',jsonb_build_object('rule_id',id));
  return id;
end $$;
create or replace function public.admin_set_reward_rule_active(p_rule_id uuid,p_active boolean)
returns void language plpgsql security definer set search_path='' as $$
declare rule public.reward_rule%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.'; end if;
  if p_active is null then raise exception 'Choose rule state.'; end if;
  perform pg_advisory_xact_lock(735032);
  select * into rule from public.reward_rule where rule_id=p_rule_id for update;
  if rule.rule_id is null then raise exception 'Rule not found.'; end if;
  if p_active and exists(select 1 from public.reward_rule r where r.rule_id<>p_rule_id and r.is_active
    and r.source_type=rule.source_type and r.item_category=rule.item_category
    and tstzrange(r.effective_from,r.effective_to,'[)') && tstzrange(rule.effective_from,rule.effective_to,'[)')) then
    raise exception 'An active reward rule overlaps this source/category period.';
  end if;
  update public.reward_rule set is_active=p_active where rule_id=p_rule_id;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
    values(auth.uid(),'admin','reward.rule_state','reward_rule',p_rule_id::text,'Changed reward rule publication',jsonb_build_object('is_active',p_active));
end $$;
create or replace function reward_private.guard_rule()
returns trigger language plpgsql set search_path='' as $$
begin
  if tg_op='DELETE' then raise exception 'Reward rule versions are retained.'; end if;
  if (to_jsonb(new)-'is_active')<>(to_jsonb(old)-'is_active') then raise exception 'Create a new reward rule version.'; end if;
  return new;
end $$;
drop trigger if exists reward_rule_immutable on public.reward_rule;
create trigger reward_rule_immutable before update or delete on public.reward_rule for each row execute function reward_private.guard_rule();

revoke all on all functions in schema reward_private from public,anon,authenticated,service_role;
revoke all on function public.get_reward_wallet(), public.get_reward_history(uuid,timestamptz,uuid,text,text,timestamptz,timestamptz,integer),
  public.admin_reward_accounts(uuid,integer),public.get_reward_rules(timestamptz,uuid,integer),
  public.admin_create_reward_rule(jsonb),public.admin_set_reward_rule_active(uuid,boolean) from public,anon,service_role;
grant execute on function public.get_reward_wallet(),public.get_reward_history(uuid,timestamptz,uuid,text,text,timestamptz,timestamptz,integer),
  public.admin_reward_accounts(uuid,integer),public.get_reward_rules(timestamptz,uuid,integer),
  public.admin_create_reward_rule(jsonb),public.admin_set_reward_rule_active(uuid,boolean) to authenticated;

do $$ begin
  if exists(select 1 from public.reward_account a join public.customer c on c.customer_id=a.customer_id
    join public.profiles p on p.id=c.user_id where a.total_points<>p.reward_points or
    a.total_points<>(select coalesce(sum(t.points),0) from public.reward_transaction t where t.reward_account_id=a.reward_account_id)) then
    raise exception 'Reward reconciliation failed; migration rolled back.';
  end if;
end $$;
notify pgrst,'reload schema';
commit;
