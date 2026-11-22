-- Protected demonstration shortcut. Installation does not release any purchase.
-- One nullable private receipt attribute; original delivery/release dates remain.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('reward_private.settle_marketplace_purchase(uuid)')
    and md5(replace(prosrc,E'\r\n',E'\n'))='0bb02ad001ffb48db39803175cfb359f')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.get_marketplace_purchase_points(uuid)')
    and md5(replace(prosrc,E'\r\n',E'\n'))='49c9063daa9b39a22fc9d18ea5501c00') then
    raise exception 'Unexpected purchase reward function version. Review before replacing it.';
  end if;
  if to_regclass('smart_bin_demo_private.access') is null or to_regprocedure('private.demo_enabled()') is null
    or to_regclass('public.audit_log') is null then
    raise exception 'Existing demo account controls and audit logging are required.';
  end if;
end $$;

alter table reward_private.marketplace_purchase_reward add column demo_wait_skipped_at timestamptz
  check (isfinite(demo_wait_skipped_at));

-- Existing approved demo accounts, plus a global demo switch and demo-labelled
-- products. A product name alone is never sufficient authorization.
create function reward_private.marketplace_purchase_demo_access(p_order uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select private.demo_enabled() and exists(
    select 1 from public.orders o join public.customer c using(customer_id)
    join smart_bin_demo_private.access a using(customer_id)
    where o.order_id=p_order and c.user_id=auth.uid() and a.enabled
      and public.current_app_role()='customer' and reward_private.eligible(o.customer_id)
      and exists(select 1 from public.order_item i where i.order_id=o.order_id)
      and not exists(select 1 from public.order_item i left join public.marketplace_product p using(product_id)
        where i.order_id=o.order_id and (p.product_id is null or ltrim(p.product_name) not ilike '[DEMO]%'))
  );
$$;

create or replace function reward_private.settle_marketplace_purchase(p_order uuid)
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
  if purchase.order_status<>'completed' or purchase.completed_at is null or receipt.eligible_at is null
    or (receipt.demo_wait_skipped_at is null and (purchase.completed_at>=now()-interval '7 days' or receipt.eligible_at>now()))
    or not exists(select 1 from public.payment where order_id=p_order and payment_status='paid' and amount=purchase.total_amount)
    or not exists(select 1 from public.marketplace_checkout where checkout_id=purchase.checkout_id and checkout_status='paid')
    or exists(select 1 from public.return_request where order_id=p_order and status in ('requested','approved','refunded'))
    or not reward_private.eligible(purchase.customer_id) then return; end if;
  account:=reward_private.provision(purchase.customer_id);
  perform 1 from public.reward_account where reward_account_id=account for update;
  insert into public.reward_transaction(reward_account_id,source_type,source_id,points,transaction_type,idempotency_key,rule_id,balance_after,calculation_breakdown)
    values(account,'marketplace_order',p_order,receipt.points,'earn','marketplace-purchase:'||p_order,receipt.rule_id,0,
      jsonb_build_object('kind','marketplace_purchase','eligible_spend_cents',receipt.eligible_spend_cents,
        'points_per_rm10',receipt.points_per_rm10,'return_window_days',7,'points',receipt.points)
      || case when receipt.demo_wait_skipped_at is null then '{}'::jsonb else
        jsonb_build_object('demo_wait_skipped',true,'demo_wait_skipped_at',receipt.demo_wait_skipped_at) end)
    returning reward_transaction_id into entry;
  update reward_private.marketplace_purchase_reward set state='credited',transaction_id=entry,processed_at=now() where order_id=p_order;
end $$;

create or replace function public.get_marketplace_purchase_points(p_order_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare person uuid; demo_access boolean;
begin
  select customer_id into person from public.orders where order_id=p_order_id;
  if person is null or not reward_private.can_read(person) then
    raise exception 'Order reward access denied.' using errcode='42501'; end if;
  demo_access:=reward_private.marketplace_purchase_demo_access(p_order_id);
  return (select to_jsonb(r)||jsonb_build_object(
    'hold_for_return',exists(select 1 from public.return_request where order_id=p_order_id and status in ('requested','approved')),
    'demo_skip_available',demo_access and r.state='pending' and r.points>0,
    'can_skip_demo_wait',demo_access and r.state='pending' and r.points>0
      and o.order_status='completed' and o.completed_at is not null and r.eligible_at is not null
      and exists(select 1 from public.payment where order_id=p_order_id and payment_status='paid' and amount=o.total_amount)
      and exists(select 1 from public.marketplace_checkout where checkout_id=o.checkout_id and checkout_status='paid')
      and not exists(select 1 from public.return_request where order_id=p_order_id and status in ('requested','approved','refunded')))
    from reward_private.marketplace_purchase_reward r join public.orders o using(order_id) where r.order_id=p_order_id);
end $$;

create function public.demo_skip_marketplace_purchase_wait(p_order_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare purchase public.orders%rowtype; receipt reward_private.marketplace_purchase_reward%rowtype;
begin
  perform pg_advisory_xact_lock(735031);
  select o.* into purchase from public.orders o join public.customer c using(customer_id)
    where o.order_id=p_order_id and c.user_id=auth.uid() and reward_private.eligible(o.customer_id) for update of o;
  if purchase.order_id is null then raise exception 'Order reward access denied.' using errcode='42501'; end if;
  select * into receipt from reward_private.marketplace_purchase_reward where order_id=p_order_id for update;
  -- A retry of a completed demo is a read, even if the switch was turned off.
  if receipt.state='credited' and receipt.demo_wait_skipped_at is not null then
    return public.get_marketplace_purchase_points(p_order_id);
  end if;
  perform 1 from private.app_setting where setting_key='demo_arrival' and enabled for share;
  if not found then raise exception 'Demo shortcuts are off.' using errcode='42501'; end if;
  perform 1 from smart_bin_demo_private.access where customer_id=purchase.customer_id and enabled for share;
  if not found or not reward_private.marketplace_purchase_demo_access(p_order_id) then
    raise exception 'An approved demo account and demo purchase are required.' using errcode='42501'; end if;
  if receipt.order_id is null or receipt.state<>'pending' or receipt.points<=0 then
    raise exception 'Only pending purchase points can use this demo.' using errcode='22023'; end if;
  if purchase.order_status<>'completed' or purchase.completed_at is null or receipt.eligible_at is null then
    raise exception 'Complete delivery before skipping the seven-day wait.' using errcode='22023'; end if;
  if exists(select 1 from public.return_request where order_id=p_order_id and status in ('requested','approved','refunded')) then
    raise exception 'Resolve the return or refund before using this demo.' using errcode='22023'; end if;
  if not exists(select 1 from public.payment where order_id=p_order_id and payment_status='paid' and amount=purchase.total_amount)
    or not exists(select 1 from public.marketplace_checkout where checkout_id=purchase.checkout_id and checkout_status='paid') then
    raise exception 'This purchase no longer has a valid paid checkout.' using errcode='22023'; end if;
  update reward_private.marketplace_purchase_reward set demo_wait_skipped_at=now() where order_id=p_order_id;
  -- Uses the same settlement, wallet projection, level refresh and notification
  -- triggers as the scheduled seven-day credit. Failure rolls back everything.
  perform reward_private.settle_marketplace_purchase(p_order_id);
  select * into receipt from reward_private.marketplace_purchase_reward where order_id=p_order_id;
  if receipt.state<>'credited' then raise exception 'The demo credit could not be completed. Refresh and try again.' using errcode='22023'; end if;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
    values(auth.uid(),public.current_app_role()::text,'marketplace.purchase_wait_skipped','order',p_order_id::text,
      'Skipped the seven-day purchase points wait for a demo order',
      jsonb_build_object('order_id',p_order_id,'points',receipt.points,'transaction_id',receipt.transaction_id));
  return public.get_marketplace_purchase_points(p_order_id);
end $$;

revoke all on function reward_private.marketplace_purchase_demo_access(uuid),reward_private.settle_marketplace_purchase(uuid)
  from public,anon,authenticated,service_role;
revoke all on function public.get_marketplace_purchase_points(uuid),public.demo_skip_marketplace_purchase_wait(uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.get_marketplace_purchase_points(uuid),public.demo_skip_marketplace_purchase_wait(uuid) to authenticated;
notify pgrst,'reload schema';
commit;
