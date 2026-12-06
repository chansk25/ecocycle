-- Removes the seeded "[DEMO]" listings and the "[QA DEMO]" / "QA DEMO" test
-- fixtures, each with everything recorded under it: estimate, pickup, task,
-- handover, inspection, payout, wipe record, refurbishment, listing, checkout,
-- order, payment, return and the notifications that point at them.
-- tool/qa/demo_records_inventory.sql lists the same records (groups A and B).
--
-- HOW TO RUN (Supabase SQL Editor, whole file each time)
--   1. Run as it is. Nothing is deleted: the deletion is carried out and
--      rolled back, so the result shows exactly what would go and proves the
--      database accepts it. Read the result.
--   2. On the `apply` line below, change false to true, then run again.
--      This cannot be undone; take a backup first (Database > Backups).
--
-- A REAL LISTING IN THE SAME ORDER AS A DEMO LISTING
--   The run stops and names the listing. tool/qa/demo_shared_orders.sql shows
--   the order. If it was a test purchase you do not need, set `shared_orders`
--   below to 'remove': the whole order goes (both lines, its payment and any
--   return) and the real listing is put back on sale. An abandoned checkout
--   that only once held the two together is removed without asking.
--
-- Not removed: audit log entries (history), reward points already credited
-- for a removed order, and records only finished with a Demo shortcut.
-- Data only: no table, column or function is changed.
-- Do not run marketplace_demo_seed.sql afterwards: it adds the listings back.

drop table if exists pg_temp.demo_cleanup_report;
create temp table demo_cleanup_report (
  line serial, section text, item text, detail text
);

do $$
declare
  apply constant boolean := false;
  -- 'stop' or 'remove'. See the note above.
  shared_orders constant text := 'remove';

  -- Tables this script may delete from. A dependent row in any other table
  -- stops the run, so nothing outside this list can be removed by surprise.
  expected constant text[] := array[
    'e_waste_item', 'price_appraisal', 'appraisal_image_check',
    'booking_appointment', 'pickup_task', 'pickup_handover',
    'pickup_inspection', 'inspection_image_check', 'pickup_contact_attempt',
    'pickup_exception', 'pickup_tracking', 'pickup_tracking_point',
    'buyback_payout', 'data_wipe_consent', 'collection_feedback',
    'refurbishment_record', 'marketplace_product', 'marketplace_checkout',
    'marketplace_checkout_item', 'orders', 'order_item', 'payment',
    'return_request', 'reward_voucher_reservation',
    'private.checkout_submission', 'private.collector_work_photo',
    'reward_private.marketplace_purchase_reward'
  ];

  fk record;
  target record;
  sql text;
  join_on text;
  added bigint;
  total bigint;
  pass integer := 0;
  parts text[] := '{}';
  counts text[] := '{}';
  removed jsonb := '{}'::jsonb;
  notices bigint := 0;
  credited bigint := 0;
  blocked text;
  released text[];
  n integer := 0;
begin
  if shared_orders not in ('stop', 'remove') then
    raise exception 'shared_orders must be ''stop'' or ''remove''.';
  end if;
  create temp table demo_doomed (tbl regclass not null, row_id tid not null)
    on commit drop;

  -- 1. The records themselves.
  -- Devices: the seeded histories (ids ec0c0000-...) and the QA fixtures.
  insert into demo_doomed
  select 'public.e_waste_item'::regclass, i.ctid from public.e_waste_item i
  where left(i.item_id::text, 24) = 'ec0c0000-0000-4000-8000-'
     or i.condition_status = 'demo_collected'
     or i.brand in ('QA DEMO', '[QA DEMO]')
     or i.condition_status ilike 'QA %'
     or exists (select 1 from public.marketplace_product p
                where p.item_id = i.item_id
                  and (p.product_name like '[DEMO]%'
                    or p.product_name like '[QA DEMO]%'));
  -- Pickups booked to a QA or demo address.
  insert into demo_doomed
  select 'public.booking_appointment'::regclass, b.ctid
  from public.booking_appointment b
  where b.pickup_address ilike 'QA %' or b.pickup_address ilike 'EcoCycle DEMO%';
  -- Orders and checkouts that contain one of those devices' listings.
  insert into demo_doomed
  select 'public.orders'::regclass, o.ctid from public.orders o
  where exists (select 1 from public.order_item oi
    join public.marketplace_product p on p.product_id = oi.product_id
    join public.e_waste_item i on i.item_id = p.item_id
    join demo_doomed d on d.tbl = 'public.e_waste_item'::regclass and d.row_id = i.ctid
    where oi.order_id = o.order_id);
  insert into demo_doomed
  select 'public.marketplace_checkout'::regclass, c.ctid
  from public.marketplace_checkout c
  where exists (select 1 from public.marketplace_checkout_item ci
      join public.marketplace_product p on p.product_id = ci.product_id
      join public.e_waste_item i on i.item_id = p.item_id
      join demo_doomed d on d.tbl = 'public.e_waste_item'::regclass and d.row_id = i.ctid
      where ci.checkout_id = c.checkout_id)
     or exists (select 1 from public.orders o
      join demo_doomed d on d.tbl = 'public.orders'::regclass and d.row_id = o.ctid
      where o.checkout_id = c.checkout_id);

  -- Real listings caught up with a demo one: sold in the same order, or held
  -- right now by a checkout that is going. A line in an abandoned checkout is
  -- not a sale and needs nothing.
  create temp table demo_shared on commit drop as
  select p.product_id, p.product_name,
    exists (select 1 from public.order_item oi
      join public.orders o on o.order_id = oi.order_id
      join demo_doomed d on d.tbl = 'public.orders'::regclass and d.row_id = o.ctid
      where oi.product_id = p.product_id) as in_order
  from public.marketplace_product p
  join public.e_waste_item i on i.item_id = p.item_id
  where not exists (select 1 from demo_doomed d
      where d.tbl = 'public.e_waste_item'::regclass and d.row_id = i.ctid)
    and (exists (select 1 from public.order_item oi
        join public.orders o on o.order_id = oi.order_id
        join demo_doomed d on d.tbl = 'public.orders'::regclass and d.row_id = o.ctid
        where oi.product_id = p.product_id)
      or exists (select 1 from public.marketplace_checkout c
        join demo_doomed d on d.tbl = 'public.marketplace_checkout'::regclass and d.row_id = c.ctid
        where c.checkout_id = p.reservation_checkout_id));
  select string_agg(distinct x.product_name, ', ') into blocked
  from demo_shared x where x.in_order;
  if blocked is not null and shared_orders = 'stop' then
    raise exception 'Stopped, nothing deleted: these real listings were sold in the same order as a demo listing: %. Run tool/qa/demo_shared_orders.sql to see the order. To remove that order too and put the real listing back on sale, set shared_orders to ''remove'' and run again.', blocked;
  end if;

  -- 2. Everything recorded under them, found through the foreign keys.
  loop
    pass := pass + 1;
    total := 0;
    for fk in
      select c.oid, c.conrelid::regclass as child, c.confrelid::regclass as parent,
        c.conkey, c.confkey, c.conrelid, c.confrelid
      from pg_constraint c
      where c.contype = 'f' and c.confdeltype in ('a', 'r', 'c')
        and c.confrelid in (select d.tbl::oid from demo_doomed d)
        -- A listing's reservation is a pointer, not a record under the checkout.
        and not (c.conrelid = 'public.marketplace_product'::regclass
             and c.confrelid = 'public.marketplace_checkout'::regclass)
    loop
      select string_agg(format('ch.%I = pa.%I', ca.attname, pa.attname), ' and ')
        into join_on
      from unnest(fk.conkey, fk.confkey) as k(child_col, parent_col)
      join pg_attribute ca on ca.attrelid = fk.conrelid and ca.attnum = k.child_col
      join pg_attribute pa on pa.attrelid = fk.confrelid and pa.attnum = k.parent_col;
      sql := format(
        'insert into demo_doomed select %L::regclass, ch.ctid from %s ch
           join %s pa on %s
           join demo_doomed d on d.tbl = %L::regclass and d.row_id = pa.ctid
         where not exists (select 1 from demo_doomed x
           where x.tbl = %L::regclass and x.row_id = ch.ctid)
         group by ch.ctid',
        fk.child, fk.child, fk.parent, join_on, fk.parent, fk.child);
      execute sql;
      get diagnostics added = row_count;
      total := total + added;
    end loop;
    exit when total = 0 or pass > 30;
  end loop;

  select string_agg(distinct d.tbl::text, ', ') into blocked from demo_doomed d
  where not (regexp_replace(d.tbl::text, '^public\.', '') = any(expected));
  if blocked is not null then
    raise exception 'Stopped, nothing deleted: records in unexpected tables depend on the demo records: %', blocked;
  end if;

  -- 3. What will go, by name.
  insert into demo_cleanup_report(section, item, detail)
  select 'device', trim(i.brand || ' ' || i.model || ' ' || i.capacity),
    i.item_id::text || ' · ' || i.condition_status
  from public.e_waste_item i join demo_doomed d
    on d.tbl = 'public.e_waste_item'::regclass and d.row_id = i.ctid
  order by i.created_at;
  insert into demo_cleanup_report(section, item, detail)
  select 'pickup', left(b.pickup_address, 80),
    b.booking_id::text || ' · ' || b.pickup_date || ' · ' || b.booking_status
  from public.booking_appointment b join demo_doomed d
    on d.tbl = 'public.booking_appointment'::regclass and d.row_id = b.ctid
  order by b.created_at;
  insert into demo_cleanup_report(section, item, detail)
  select 'listing', p.product_name,
    p.product_id::text || ' · RM ' || p.price || ' · ' || p.product_status
  from public.marketplace_product p join demo_doomed d
    on d.tbl = 'public.marketplace_product'::regclass and d.row_id = p.ctid
  order by p.created_at;
  insert into demo_cleanup_report(section, item, detail)
  select 'order', 'RM ' || o.total_amount || ' · ' || o.order_status,
    o.order_id::text || ' · ' || o.created_at::date
  from public.orders o join demo_doomed d
    on d.tbl = 'public.orders'::regclass and d.row_id = o.ctid
  order by o.created_at;

  if to_regclass('reward_private.marketplace_purchase_reward') is not null then
    execute 'select count(*) from reward_private.marketplace_purchase_reward r
      join demo_doomed d on d.tbl = ''reward_private.marketplace_purchase_reward''::regclass
        and d.row_id = r.ctid where r.state = ''credited''' into credited;
  end if;

  -- 4. Delete everything in one statement, so the order between tables does
  --    not matter. In a preview the deletion is rolled back straight away.
  for target in select d.tbl, count(*) as n from demo_doomed d group by d.tbl order by d.tbl::text loop
    n := n + 1;
    parts := parts || format(
      'd%s as (delete from %s t using demo_doomed d
         where d.tbl = %L::regclass and t.ctid = d.row_id returning 1)',
      n, target.tbl, target.tbl);
    counts := counts || format('%L, (select count(*) from d%s)', target.tbl::text, n);
  end loop;

  begin
    -- A real listing held by a checkout that is going is let go first.
    update public.marketplace_product p
    set product_status = 'available', reservation_checkout_id = null, updated_at = now()
    where p.product_id in (select x.product_id from demo_shared x)
      and p.product_status = 'reserved'
      and exists (select 1 from public.marketplace_checkout c
        join demo_doomed d on d.tbl = 'public.marketplace_checkout'::regclass and d.row_id = c.ctid
        where c.checkout_id = p.reservation_checkout_id);
    -- Notifications point at a pickup or an order by id, without a foreign key.
    with gone as (
      delete from public.notification nt
      where (nt.related_type = 'booking' and nt.related_id in (
          select b.booking_id from public.booking_appointment b join demo_doomed d
            on d.tbl = 'public.booking_appointment'::regclass and d.row_id = b.ctid))
         or (nt.related_type = 'order' and nt.related_id in (
          select o.order_id from public.orders o join demo_doomed d
            on d.tbl = 'public.orders'::regclass and d.row_id = o.ctid))
         or nt.title like '[QA]%'
      returning 1)
    select count(*) into notices from gone;
    if n > 0 then
      execute 'with ' || array_to_string(parts, ', ') ||
        ' select jsonb_build_object(' || array_to_string(counts, ', ') || ')'
        into removed;
    end if;
    -- A real listing whose only sale was a removed order goes back on sale.
    -- One that was archived after a refund stays archived, ready to relist.
    with back as (
      update public.marketplace_product p
      set product_status = case when p.product_status = 'archived' then 'archived' else 'available' end,
        stock_quantity = 1, reservation_checkout_id = null, return_state = 'none',
        updated_at = now()
      where p.product_id in (select x.product_id from demo_shared x where x.in_order)
        and p.product_status in ('sold', 'archived')
        and not exists (select 1 from public.order_item oi where oi.product_id = p.product_id)
      returning p.product_name || ' · RM ' || p.price || ' · now ' || p.product_status as label)
    select array_agg(label) into released from back;
    if not apply then raise exception sqlstate 'EC001'; end if;
  exception when sqlstate 'EC001' then
    null;  -- preview: the deletions above are undone
  end;

  insert into demo_cleanup_report(section, item, detail)
  select case when apply then 'removed' else 'would remove' end,
    e.key, e.value || ' rows'
  from jsonb_each_text(removed) e order by e.key;
  insert into demo_cleanup_report(section, item, detail)
  values (case when apply then 'removed' else 'would remove' end,
    'notification', notices || ' rows');
  insert into demo_cleanup_report(section, item, detail)
  select case when apply then 'back on sale' else 'would go back on sale' end,
    split_part(label, ' · ', 1), label
  from unnest(coalesce(released, '{}')) as label;
  if credited > 0 then
    insert into demo_cleanup_report(section, item, detail)
    values ('kept', 'reward points',
      credited || ' removed orders had already credited points; the points stay in the wallet');
  end if;
  insert into demo_cleanup_report(section, item, detail)
  values ('result',
    case when apply then 'DELETED' else 'PREVIEW ONLY - nothing was deleted' end,
    case when apply then 'The records above are gone.'
         else 'To delete, set apply to true near the top and run again.' end);
end $$;

select section, item, detail from demo_cleanup_report order by line;
