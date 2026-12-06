-- Refurbishment records become visible where they are needed.
-- Run once in the Supabase SQL Editor, AFTER marketplace_report_scope_20261126.sql.
-- Safe to reapply. Adds no table or column: every value shown is read from the
-- existing refurbishment_record, marketplace_product, pickup_inspection and
-- order tables.
--
--   Buyers   see condition_after and repair_note on the product page.
--   Admins   see what each device cost (buyback price + refurbishment_cost)
--            beside its listing, and the margin on devices sold in a period
--            in Reports and in the "Resale margin" CSV export.
--   Nobody outside the admin role can read refurbishment_cost.
begin;

-- What the device was bought for: the inspected offer the customer accepted.
create or replace function private.item_buyback_price(p_item_id uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select i.proposed_price
  from public.booking_appointment b
  join public.pickup_inspection i on i.booking_id = b.booking_id
  where b.item_id = p_item_id and i.offer_status = 'accepted'
  order by i.responded_at desc nulls last limit 1;
$$;
revoke all on function private.item_buyback_price(uuid) from public, anon, authenticated;

-- 1. Buyers: the two descriptive refurbishment fields of a product they may see.
-- The rule matches the "Customers read published products" policy.
create or replace function public.marketplace_refurbishment_notes(p_product_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('condition_after', r.condition_after,
    'repair_note', r.repair_note)
  from public.marketplace_product p
  join public.refurbishment_record r on r.refurbishment_id = p.refurbishment_id
  where p.product_id = p_product_id and auth.uid() is not null and (
    public.current_app_role() = 'admin'::public.app_role
    or p.product_status = 'available'
    or exists (select 1 from public.order_item oi
      join public.orders o on o.order_id = oi.order_id
      join public.customer c on c.customer_id = o.customer_id
      where oi.product_id = p.product_id and c.user_id = auth.uid()));
$$;

-- 2. Admin Marketplace: cost of every listing.
create or replace function public.admin_marketplace_costs()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.' using errcode = '42501';
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'product_id', p.product_id,
      'buyback_price', private.item_buyback_price(p.item_id),
      'refurbishment_cost', r.refurbishment_cost)), '[]'::jsonb)
    from public.marketplace_product p
    join public.refurbishment_record r on r.refurbishment_id = p.refurbishment_id);
end;
$$;

-- 3. Reports: devices sold in the period. A sale counts on its payment day and
-- stops counting once the device is back in stock after a refund. Buyback cost
-- is null for a device that did not come through a collection (demo listings).
create or replace function private.resale_margin_rows(
  p_from date, p_to date, p_include_demo boolean)
returns table(order_id uuid, paid_at timestamptz, product_name text,
  sale_price numeric, buyback_price numeric, refurbishment_cost numeric,
  condition_after text, repair_note text, payment_source text)
language sql stable security definer set search_path = '' as $$
  select o.order_id, pay.paid_at, p.product_name, oi.price,
    private.item_buyback_price(p.item_id), r.refurbishment_cost,
    r.condition_after, r.repair_note,
    case when left(c.stripe_session_id, 8) = 'cs_live_' then 'Live' else 'Sandbox' end
  from public.order_item oi
  join public.orders o on o.order_id = oi.order_id
  join public.marketplace_checkout c on c.checkout_id = o.checkout_id
  join public.payment pay on pay.order_id = o.order_id
  join public.marketplace_product p on p.product_id = oi.product_id
  join public.refurbishment_record r on r.refurbishment_id = p.refurbishment_id
  where private.market_report_in_scope(c.stripe_session_id, p_include_demo)
    and pay.payment_status = 'paid' and oi.inventory_released_at is null
    and pay.paid_at >= p_from::timestamp at time zone 'Asia/Kuala_Lumpur'
    and pay.paid_at < (p_to + 1)::timestamp at time zone 'Asia/Kuala_Lumpur';
$$;
revoke all on function private.resale_margin_rows(date, date, boolean)
  from public, anon, authenticated;

-- The summary keeps every existing figure and adds one "resale" object.
create or replace function public.admin_scoped_report_summary(p_from date,p_to date,p_include_demo boolean)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare start_at timestamptz := p_from::timestamp at time zone 'Asia/Kuala_Lumpur';
declare end_at timestamptz := (p_to+1)::timestamp at time zone 'Asia/Kuala_Lumpur';
declare base jsonb;
declare marketplace jsonb;
declare resale jsonb;
begin
  -- The existing report checks active admin role and validates the requested period.
  base := public.admin_report_summary(p_from,p_to);
  with scoped as (
    select o.order_id,o.created_at from public.orders o
    join public.marketplace_checkout c using(checkout_id)
    where private.market_report_in_scope(c.stripe_session_id,p_include_demo)
  ), refunds as (
    select r.refund_amount from public.return_request r join scoped s using(order_id)
    where r.status='refunded' and r.refunded_at >= start_at and r.refunded_at < end_at
  )
  select jsonb_build_object(
    'orders',(select count(*) from scoped where created_at>=start_at and created_at<end_at),
    'revenue',(select coalesce(sum(p.amount),0) from public.payment p join scoped s using(order_id)
      where p.payment_status in ('paid','refunded') and p.paid_at>=start_at and p.paid_at<end_at),
    'refunds_count',(select count(*) from refunds),
    'refunds_amount',(select coalesce(sum(refund_amount),0) from refunds)
  ) into marketplace;
  select jsonb_build_object(
    'devices', count(*),
    'sales', coalesce(sum(m.sale_price), 0),
    'buyback_cost', coalesce(sum(m.buyback_price), 0),
    'refurbishment_cost', coalesce(sum(m.refurbishment_cost), 0),
    'gross_margin', coalesce(sum(m.sale_price - coalesce(m.buyback_price, 0)
      - m.refurbishment_cost), 0),
    'without_buyback', count(*) filter (where m.buyback_price is null)
  ) into resale
  from private.resale_margin_rows(p_from, p_to, p_include_demo) m;
  return base || marketplace || jsonb_build_object('resale', resale);
end $$;

-- CSV rows behind the same figures, one per device sold.
create or replace function public.admin_resale_margin_rows(
  p_from date, p_to date, p_include_demo boolean)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.' using errcode = '42501';
  end if;
  perform private.check_report_period(p_from, p_to);
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'order', private.ref_code('ORD', m.order_id),
      'paid_at', m.paid_at, 'product', m.product_name,
      'sale_price', m.sale_price, 'buyback_price', m.buyback_price,
      'refurbishment_cost', m.refurbishment_cost,
      'gross_margin', m.sale_price - coalesce(m.buyback_price, 0)
        - m.refurbishment_cost,
      'condition_after', m.condition_after, 'repair_note', m.repair_note,
      'payment_source', m.payment_source,
      'report_scope', case when p_include_demo then 'Live and Sandbox'
        else 'Live only' end
    ) order by m.paid_at), '[]'::jsonb)
    from private.resale_margin_rows(p_from, p_to, p_include_demo) m);
end;
$$;

revoke all on function public.marketplace_refurbishment_notes(uuid),
  public.admin_marketplace_costs(),
  public.admin_scoped_report_summary(date, date, boolean),
  public.admin_resale_margin_rows(date, date, boolean) from public, anon;
grant execute on function public.marketplace_refurbishment_notes(uuid),
  public.admin_marketplace_costs(),
  public.admin_scoped_report_summary(date, date, boolean),
  public.admin_resale_margin_rows(date, date, boolean) to authenticated;
notify pgrst, 'reload schema';
commit;
