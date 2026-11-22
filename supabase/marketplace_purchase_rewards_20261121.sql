-- Local candidate: separate owner approval required before live SQL.
-- Future purchases only. No historical points/backfill or Edge deployment.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
select pg_advisory_xact_lock(735031);
do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('public.customer_request_return(uuid,text,text)') and md5(replace(prosrc,E'\r\n',E'\n'))='5eca5eb4c3efda8c121774b4d96a5303') then
    raise exception 'Unexpected return-window policy. Review before enabling purchase points.'; end if;
  if to_regprocedure('cron.schedule(text,text,text)') is null then
    raise exception 'Background scheduler is required for Marketplace points.'; end if;
  if exists(select 1 from public.reward_rule where rule_key='marketplace_purchase'
    or (source_type='marketplace_order' and item_category='purchase')) then
    raise exception 'A Marketplace purchase rule already exists. Review before installation.'; end if;
  if not exists(select 1 from public.profiles where role='admin' and status='active' and deleted_at is null) then
    raise exception 'An active administrator is required for the initial rule.'; end if;
end $$;

-- Reuse every existing rule attribute and the existing admin edit/state APIs.
insert into public.reward_rule(rule_key,version,source_type,item_category,base_points,
  weight_points_per_kg,campaign_bonus_points,max_points,effective_from,is_active,created_by)
select 'marketplace_purchase',1,'marketplace_order','purchase',1,0,0,2147483647,now(),true,id
from public.profiles where role='admin' and status='active' and deleted_at is null
order by created_at,id limit 1;

create table reward_private.marketplace_purchase_reward (
  order_id uuid primary key references public.orders(order_id),
  rule_id uuid not null references public.reward_rule(rule_id),
  points integer not null check(points>=0),
  eligible_spend_cents bigint not null check(eligible_spend_cents>=0),
  points_per_rm10 integer not null check(points_per_rm10>=0),
  created_at timestamptz not null default now() check(isfinite(created_at)),
  eligible_at timestamptz check(isfinite(eligible_at)),
  state text not null default 'pending' check(state in ('pending','credited','cancelled','no_points')),
  transaction_id uuid references public.reward_transaction(reward_transaction_id),
  processed_at timestamptz check(isfinite(processed_at)),
  check((state='credited')=(transaction_id is not null))
);
alter table reward_private.marketplace_purchase_reward enable row level security;
revoke all on reward_private.marketplace_purchase_reward from public,anon,authenticated,service_role;
create index marketplace_purchase_reward_pending on reward_private.marketplace_purchase_reward(eligible_at,order_id) where state='pending';

create function reward_private.capture_marketplace_purchase()
returns trigger language plpgsql security definer set search_path='' as $$
declare purchase public.orders%rowtype; rule public.reward_rule%rowtype; spend bigint; amount integer;
begin
  if new.payment_status<>'paid' or new.paid_at is null then return null; end if;
  select * into purchase from public.orders where order_id=new.order_id;
  if purchase.order_id is null or purchase.order_status not in ('processing','shipped','completed')
    or new.amount<>purchase.total_amount then return null; end if;
  select * into rule from public.reward_rule where source_type='marketplace_order' and item_category='purchase'
    and is_active and deleted_at is null and effective_from<=new.paid_at
    and (effective_to is null or effective_to>new.paid_at);
  if rule.rule_id is null then return null; end if;
  -- Snapshot the product lines minus the voucher discount. Delivery/other fees
  -- never increase qualifying spend, even if added to the paid total later.
  select greatest(0,least(coalesce(sum(subtotal*100),0)-purchase.discount_cents,new.amount*100))::bigint
    into spend from public.order_item where order_id=purchase.order_id;
  amount:=least(rule.max_points::bigint,(spend/1000)*rule.base_points)::integer;
  insert into reward_private.marketplace_purchase_reward(order_id,rule_id,points,eligible_spend_cents,points_per_rm10,eligible_at,state)
    values(purchase.order_id,rule.rule_id,amount,spend,rule.base_points,
      case when purchase.completed_at is not null and purchase.order_status='completed' then purchase.completed_at+interval '7 days' end,
      case when amount>0 then 'pending' else 'no_points' end)
    on conflict(order_id) do nothing;
  return null;
end $$;
create trigger reward_capture_marketplace_purchase after insert on public.payment
for each row execute function reward_private.capture_marketplace_purchase();

create function reward_private.marketplace_purchase_state()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.order_status in ('cancelled','refunded') then
    update reward_private.marketplace_purchase_reward set state='cancelled',processed_at=now()
      where order_id=new.order_id and state in ('pending','no_points');
  elsif new.order_status='completed' and old.order_status is distinct from 'completed' then
    update reward_private.marketplace_purchase_reward set eligible_at=new.completed_at+interval '7 days'
      where order_id=new.order_id and state='pending';
  end if;
  return null;
end $$;
create trigger reward_marketplace_purchase_state after update of order_status on public.orders
for each row execute function reward_private.marketplace_purchase_state();

create function reward_private.settle_marketplace_purchase(p_order uuid)
returns void language plpgsql security definer set search_path='' as $$
declare purchase public.orders%rowtype; receipt reward_private.marketplace_purchase_reward%rowtype;
  account uuid; entry uuid;
begin
  perform pg_advisory_xact_lock(735031);
  select * into purchase from public.orders where order_id=p_order for update;
  select * into receipt from reward_private.marketplace_purchase_reward where order_id=p_order for update;
  if receipt.order_id is null or receipt.state<>'pending' then return; end if;
  if purchase.order_status in ('refunded','cancelled') or exists(select 1 from public.payment where order_id=p_order and payment_status='refunded') then
    update reward_private.marketplace_purchase_reward set state='cancelled',processed_at=now() where order_id=p_order;
    return;
  end if;
  if purchase.order_status<>'completed' or purchase.completed_at is null or purchase.completed_at>=now()-interval '7 days'
    or receipt.eligible_at is null or receipt.eligible_at>now()
    or not exists(select 1 from public.payment where order_id=p_order and payment_status='paid' and amount=purchase.total_amount)
    or not exists(select 1 from public.marketplace_checkout where checkout_id=purchase.checkout_id and checkout_status='paid')
    or exists(select 1 from public.return_request where order_id=p_order and status in ('requested','approved','refunded'))
    or not reward_private.eligible(purchase.customer_id) then return; end if;
  account:=reward_private.provision(purchase.customer_id);
  perform 1 from public.reward_account where reward_account_id=account for update;
  insert into public.reward_transaction(reward_account_id,source_type,source_id,points,transaction_type,idempotency_key,rule_id,balance_after,calculation_breakdown)
    values(account,'marketplace_order',p_order,receipt.points,'earn','marketplace-purchase:'||p_order,receipt.rule_id,0,
      jsonb_build_object('kind','marketplace_purchase','eligible_spend_cents',receipt.eligible_spend_cents,
        'points_per_rm10',receipt.points_per_rm10,'return_window_days',7,'points',receipt.points))
    returning reward_transaction_id into entry;
  update reward_private.marketplace_purchase_reward set state='credited',transaction_id=entry,processed_at=now() where order_id=p_order;
end $$;

-- Serialize a late return request against settlement of this same order. This
-- also covers a transaction started inside the window but delayed on a lock.
create function reward_private.guard_credited_purchase_return()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform 1 from public.orders where order_id=new.order_id for update;
  if exists(select 1 from reward_private.marketplace_purchase_reward where order_id=new.order_id and state='credited') then
    raise exception 'The return window for this order has closed.' using errcode='22023'; end if;
  return null;
end $$;
create trigger reward_guard_credited_purchase_return after insert on public.return_request
for each row execute function reward_private.guard_credited_purchase_return();

create function reward_private.monitor_marketplace_purchases()
returns void language plpgsql security definer set search_path='' as $$
declare item record;
begin
  for item in select r.order_id from reward_private.marketplace_purchase_reward r
    join public.orders o using(order_id)
    where r.state='pending' and r.eligible_at<now() and o.order_status='completed'
      and o.completed_at<now()-interval '7 days' and reward_private.eligible(o.customer_id)
      and not exists(select 1 from public.return_request where order_id=r.order_id and status in ('requested','approved','refunded'))
    order by coalesce(r.processed_at,r.eligible_at),r.order_id limit 200 loop
    begin
      perform reward_private.settle_marketplace_purchase(item.order_id);
    exception when others then
      -- A single wallet/notification issue must not lose the pending receipt or
      -- prevent the rest of the batch from being processed on the next run.
      raise warning 'Marketplace points pending for order %: %',item.order_id,sqlstate;
      update reward_private.marketplace_purchase_reward set processed_at=clock_timestamp()
        where order_id=item.order_id and state='pending';
    end;
  end loop;
end $$;

create function public.get_marketplace_purchase_points(p_order_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare person uuid;
begin
  select customer_id into person from public.orders where order_id=p_order_id;
  if person is null or not reward_private.can_read(person) then
    raise exception 'Order reward access denied.' using errcode='42501'; end if;
  return (select to_jsonb(r)||jsonb_build_object('hold_for_return',exists(select 1 from public.return_request where order_id=p_order_id and status in ('requested','approved')))
    from reward_private.marketplace_purchase_reward r where r.order_id=p_order_id);
end $$;

revoke all on function reward_private.capture_marketplace_purchase(),reward_private.marketplace_purchase_state(),
  reward_private.settle_marketplace_purchase(uuid),reward_private.monitor_marketplace_purchases(),
  reward_private.guard_credited_purchase_return()
  from public,anon,authenticated,service_role;
revoke all on function public.get_marketplace_purchase_points(uuid) from public,anon,authenticated,service_role;
grant execute on function public.get_marketplace_purchase_points(uuid) to authenticated;
do $$ begin
  if exists(select 1 from cron.job where jobname='ecocycle-marketplace-purchase-points') then
    raise exception 'A Marketplace points job already exists. Review before replacing it.'; end if;
  perform cron.schedule('ecocycle-marketplace-purchase-points','* * * * *','select reward_private.monitor_marketplace_purchases()');
end $$;
notify pgrst,'reload schema';
commit;
