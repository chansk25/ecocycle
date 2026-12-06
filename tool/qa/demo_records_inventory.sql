-- READ ONLY. Lists the demo and QA records in the Home Collection and
-- Marketplace data, with what depends on each, so the project owner can decide
-- what to keep. Nothing is changed. Run in the Supabase SQL Editor.
--
-- Groups
--   A seed     marketplace_demo_seed.sql: three "[DEMO]" listings and the
--              completed collection history behind each (ids ec0c0000-…).
--   B fixture  rows added by earlier QA runs: "[QA DEMO]" products, the
--              "QA DEMO" device, QA return and wipe-certificate flows.
--   C shortcut real flows finished with a Demo shortcut (handover code or
--              visit report skipped, demo arrival).
--   D sandbox  count of Stripe test-mode orders (every order paid with a test
--              card). Listed as a count only.
with demo_item as (
  select i.item_id,
    case when left(i.item_id::text, 24) = 'ec0c0000-0000-4000-8000-'
           or i.condition_status = 'demo_collected' then 'A seed'
         else 'B fixture' end as grp
  from public.e_waste_item i
  where left(i.item_id::text, 24) = 'ec0c0000-0000-4000-8000-'
     or i.condition_status = 'demo_collected'
     or i.brand in ('QA DEMO', '[QA DEMO]')
     or i.condition_status ilike 'QA %'
), demo_product as (
  select p.product_id,
    coalesce(d.grp, case when p.product_name like '[DEMO]%' then 'A seed'
                         else 'B fixture' end) as grp
  from public.marketplace_product p
  left join demo_item d on d.item_id = p.item_id
  where d.item_id is not null or p.product_name like '[DEMO]%'
     or p.product_name like '[QA DEMO]%'
), demo_booking as (
  select b.booking_id, coalesce(d.grp, 'B fixture') as grp
  from public.booking_appointment b
  left join demo_item d on d.item_id = b.item_id
  where d.item_id is not null or b.pickup_address ilike 'QA %'
     or b.pickup_address ilike 'EcoCycle DEMO%'
), demo_order as (
  select distinct o.order_id, dp.grp
  from public.orders o
  join public.order_item oi on oi.order_id = o.order_id
  join demo_product dp on dp.product_id = oi.product_id
)
select * from (
  select d.grp, 'device (e_waste_item)' as record, i.item_id::text as id,
    trim(i.brand || ' ' || i.model || ' ' || i.capacity) as label,
    i.condition_status as status, i.created_at,
    (select count(*) from public.price_appraisal a where a.item_id = i.item_id)
      || ' estimates, ' ||
    (select count(*) from public.booking_appointment b where b.item_id = i.item_id)
      || ' pickups, ' ||
    (select count(*) from public.refurbishment_record r where r.item_id = i.item_id)
      || ' refurbishments, ' ||
    (select count(*) from public.marketplace_product p where p.item_id = i.item_id)
      || ' listings' as depends_on_it
  from demo_item d join public.e_waste_item i using (item_id)

  union all
  select d.grp, 'pickup (booking_appointment)', b.booking_id::text,
    b.pickup_address, b.booking_status, b.created_at,
    (select count(*) from public.pickup_task t where t.booking_id = b.booking_id)
      || ' tasks, ' ||
    (select count(*) from public.pickup_inspection x where x.booking_id = b.booking_id)
      || ' inspections, ' ||
    (select count(*) from public.buyback_payout y where y.booking_id = b.booking_id)
      || ' payouts, ' ||
    (select count(*) from public.data_wipe_consent w where w.booking_id = b.booking_id)
      || ' wipe records, ' ||
    (select count(*) from public.notification n
      where n.related_type = 'booking' and n.related_id = b.booking_id)
      || ' notifications'
  from demo_booking d join public.booking_appointment b using (booking_id)

  union all
  select d.grp, 'listing (marketplace_product)', p.product_id::text,
    p.product_name || ' · RM ' || p.price, p.product_status, p.created_at,
    (select count(*) from public.order_item oi where oi.product_id = p.product_id)
      || ' order lines, ' ||
    (select count(*) from public.marketplace_checkout_item ci
      where ci.product_id = p.product_id) || ' checkout lines'
  from demo_product d join public.marketplace_product p using (product_id)

  union all
  select d.grp, 'order (orders)', o.order_id::text,
    'RM ' || o.total_amount || coalesce(' · ' || o.tracking_no, ''),
    o.order_status, o.created_at,
    (select count(*) from public.payment y where y.order_id = o.order_id)
      || ' payments, ' ||
    (select count(*) from public.return_request r where r.order_id = o.order_id)
      || ' returns, ' ||
    (select count(*) from public.notification n
      where n.related_type = 'order' and n.related_id = o.order_id)
      || ' notifications'
  from demo_order d join public.orders o using (order_id)

  union all
  select 'C shortcut', 'handover with Demo: skip code check', h.booking_id::text,
    coalesce(h.device_serial, ''), h.verify_method, h.verified_at, ''
  from public.pickup_handover h where h.verify_method = 'demo'

  union all
  select 'C shortcut', 'visit report with Demo: submit report', e.booking_id::text,
    e.reason_code, e.case_status, e.reported_at, ''
  from public.pickup_exception e where e.report_method = 'demo'

  union all
  select 'C shortcut', 'pickup with demo arrival or demo proof', t.booking_id::text,
    coalesce(t.proof_image_url, ''), t.task_status, t.completed_at, ''
  from public.pickup_task t
  where (t.arrival_method = 'demo' or t.proof_image_url like 'demo://%')
    and t.booking_id not in (select booking_id from demo_booking)

  union all
  select 'D sandbox', 'Stripe test-mode orders (count only)', '',
    count(*) || ' orders, RM ' || coalesce(sum(o.total_amount), 0), '',
    max(o.created_at), 'includes the orders listed above'
  from public.orders o
  join public.marketplace_checkout c on c.checkout_id = o.checkout_id
  where left(c.stripe_session_id, 8) = 'cs_test_'
) rows
order by grp, record, created_at nulls last;
