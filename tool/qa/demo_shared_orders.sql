-- READ ONLY. Shows every order and checkout in which a demo / QA listing sits
-- together with a real listing. remove_demo_records_20261206.sql stops on
-- these; this lists them so the project owner can decide what to do.
-- Nothing is changed. Run in the Supabase SQL Editor.
with demo_item as (
  select i.item_id from public.e_waste_item i
  where left(i.item_id::text, 24) = 'ec0c0000-0000-4000-8000-'
     or i.condition_status = 'demo_collected'
     or i.brand in ('QA DEMO', '[QA DEMO]')
     or i.condition_status ilike 'QA %'
     or exists (select 1 from public.marketplace_product p
                where p.item_id = i.item_id
                  and (p.product_name like '[DEMO]%'
                    or p.product_name like '[QA DEMO]%'))
), line as (
  -- every product line of every checkout, and the order made from it
  select c.checkout_id, o.order_id, p.product_id, p.product_name,
    p.product_status, p.price,
    (p.item_id in (select item_id from demo_item)) as is_demo,
    (p.reservation_checkout_id = c.checkout_id) as held_now
  from public.marketplace_checkout c
  join public.marketplace_checkout_item ci on ci.checkout_id = c.checkout_id
  join public.marketplace_product p on p.product_id = ci.product_id
  left join public.orders o on o.checkout_id = c.checkout_id
  union
  select o.checkout_id, o.order_id, p.product_id, p.product_name,
    p.product_status, p.price,
    (p.item_id in (select item_id from demo_item)),
    (p.reservation_checkout_id = o.checkout_id)
  from public.orders o
  join public.order_item oi on oi.order_id = o.order_id
  join public.marketplace_product p on p.product_id = oi.product_id
), shared as (
  select checkout_id from line group by checkout_id
  having bool_or(is_demo) and bool_or(not is_demo)
)
select
  case when o.order_id is null then 'checkout only (no order)' else 'order' end as kind,
  coalesce(o.order_id, c.checkout_id)::text as id,
  c.checkout_status,
  o.order_status,
  (select string_agg(y.payment_status || ' RM ' || y.amount, ', ')
     from public.payment y where y.order_id = o.order_id) as payment,
  (select string_agg(r.request_type || ' ' || r.status, ', ')
     from public.return_request r where r.order_id = o.order_id) as returns,
  left(coalesce(c.stripe_session_id, ''), 8) as stripe,
  c.created_at,
  (select p.email from public.customer cu join public.profiles p on p.id = cu.user_id
     where cu.customer_id = c.customer_id) as buyer,
  (select string_agg(
       case when l.is_demo then 'DEMO: ' else 'REAL: ' end || l.product_name ||
       ' (RM ' || l.price || ', now ' || l.product_status ||
       case when l.held_now then ', held by this checkout' else '' end || ')',
       '  |  ' order by l.is_demo, l.product_name)
     from line l where l.checkout_id = c.checkout_id) as listings
from shared s
join public.marketplace_checkout c on c.checkout_id = s.checkout_id
left join public.orders o on o.checkout_id = c.checkout_id
order by c.created_at;
