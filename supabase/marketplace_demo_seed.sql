-- TEST DATA ONLY. Run after marketplace_setup.sql and appraisal_catalog_seed.sql.
-- This creates three synthetic, already-completed collection histories and
-- ready-to-buy listings. No real collection or photo evidence is implied.
-- Re-running does not reset sold/reserved listings or change real records.
begin;

do $$
declare
  demo record;
  catalogue public.appraisal_price_reference%rowtype;
  demo_customer uuid;
  demo_admin uuid;
  demo_collector uuid;
  demo_address text;
  demo_lat double precision;
  demo_lng double precision;
  item_key uuid;
  appraisal_key uuid;
  booking_key uuid;
  task_key uuid;
  refurbishment_key uuid;
  product_key uuid;
  answers jsonb := '{
    "unlocked": true,
    "screen_condition": "minor_scratches",
    "body_condition": "minor_scratches",
    "battery": "reduced",
    "biometric_ok": true,
    "core_functions_ok": true,
    "cameras_ok": true,
    "issues": []
  }'::jsonb;
begin
  select c.customer_id, c.default_address, c.pickup_lat, c.pickup_lng
    into demo_customer, demo_address, demo_lat, demo_lng
  from public.customer c join public.profiles p on p.id = c.user_id
  where lower(p.email) = 'sunranchan8@gmail.com'
    and p.role = 'customer' and p.status = 'active'
    and c.customer_status = 'active';
  select a.admin_id into demo_admin
  from public.admin a join public.profiles p on p.id = a.user_id
  where lower(p.email) = 'admin@ecocycle.com'
    and p.role = 'admin' and p.status = 'active' and a.status = 'active';
  select c.collector_id into demo_collector
  from public.collector c join public.profiles p on p.id = c.user_id
  where lower(p.email) = 'chansoonkit1225@gmail.com'
    and p.role = 'collector' and p.status = 'active';
  if demo_customer is null or demo_admin is null or demo_collector is null then
    raise exception 'Create/sign in the active demo Customer (sunranchan8@gmail.com), Admin (admin@ecocycle.com), and Collector (chansoonkit1225@gmail.com) first.';
  end if;
  demo_address := coalesce(nullif(trim(demo_address), ''),
    'EcoCycle DEMO pickup, Batu Pahat, Johor');

  for demo in select * from (values
    (1, 1163, '[DEMO] Apple iPhone 15 Pro 256GB', 1600.00, 1650.00,
      2499.00, 180.00, 'A', 91, 3,
      'Display and buttons tested; battery replaced; all radios pass.',
      'Battery replaced, charging port cleaned, full diagnostics passed.'),
    (2, 851, '[DEMO] Samsung Galaxy S23 256GB', 510.00, 520.00,
      1199.00, 120.00, 'B', 86, 3,
      'Minor frame marks; screen, cameras and connectivity tested.',
      'Housing cleaned, charging port serviced, full diagnostics passed.'),
    (3, 1770, '[DEMO] Xiaomi Pad 6 128GB', 240.00, 250.00,
      699.00, 70.00, 'B', 88, 1,
      'Minor back-cover marks; display, speakers and charging tested.',
      'Cover cleaned, charging port serviced, full diagnostics passed.')
  ) as d(seq, reference_id, name, estimate_rm, buyback_rm, resale_rm,
    refurbishment_rm, grade, battery_pct, warranty_months,
    inspection, repair) loop
    select * into catalogue from public.appraisal_price_reference r
      where r.reference_id = demo.reference_id and r.active;
    if not found then
      raise exception 'Missing active appraisal catalogue reference %.', demo.reference_id;
    end if;
    item_key := ('ec0c0000-0000-4000-8000-' ||
      lpad((100 + demo.seq)::text, 12, '0'))::uuid;
    appraisal_key := ('ec0c0000-0000-4000-8000-' ||
      lpad((200 + demo.seq)::text, 12, '0'))::uuid;
    booking_key := ('ec0c0000-0000-4000-8000-' ||
      lpad((300 + demo.seq)::text, 12, '0'))::uuid;
    task_key := ('ec0c0000-0000-4000-8000-' ||
      lpad((400 + demo.seq)::text, 12, '0'))::uuid;
    refurbishment_key := ('ec0c0000-0000-4000-8000-' ||
      lpad((500 + demo.seq)::text, 12, '0'))::uuid;
    product_key := ('ec0c0000-0000-4000-8000-' ||
      lpad((600 + demo.seq)::text, 12, '0'))::uuid;

    insert into public.e_waste_item(item_id, customer_id, category, brand,
      model, condition_status, image_url, created_at, capacity, reference_id)
    values(item_key, demo_customer, catalogue.category, catalogue.brand,
      catalogue.model, 'demo_collected', null, now() - interval '65 days',
      catalogue.capacity, catalogue.reference_id)
    on conflict (item_id) do nothing;
    insert into public.price_appraisal(appraisal_id, item_id, estimated_price,
      final_price, appraisal_status, appraised_at, admin_note, grade,
      reference_price, rule_version, condition_answers, calculation_breakdown)
    values(appraisal_key, item_key, demo.estimate_rm, demo.buyback_rm,
      'confirmed', now() - interval '64 days',
      'Synthetic test record; not a real buyback.', demo.grade,
      catalogue.trade_in_reference_rm, 2, answers,
      '{"demo_seed":true,"components":{}}'::jsonb)
    on conflict (appraisal_id) do nothing;
    insert into public.booking_appointment(booking_id, customer_id, item_id,
      pickup_address, pickup_date, pickup_time, booking_status, created_at,
      pickup_lat, pickup_lng)
    values(booking_key, demo_customer, item_key, demo_address,
      current_date - 60, '09:00-11:00', 'completed',
      now() - interval '64 days', demo_lat, demo_lng)
    on conflict (booking_id) do nothing;
    insert into public.pickup_task(pickup_task_id, booking_id, collector_id,
      task_status, started_at, arrived_at, completed_at, proof_image_url)
    values(task_key, booking_key, demo_collector, 'completed',
      now() - interval '60 days', now() - interval '60 days' + interval '30 minutes',
      now() - interval '60 days' + interval '90 minutes',
      'demo://synthetic-no-proof-photo')
    on conflict (pickup_task_id) do nothing;
    insert into public.pickup_inspection(pickup_task_id, booking_id,
      condition_answers, battery_health_pct, inspection_report,
      proposed_price, proof_image_url, offer_status, inspected_at, responded_at)
    values(task_key, booking_key, answers, demo.battery_pct,
      'DEMO synthetic inspection: ' || demo.inspection,
      demo.buyback_rm, 'demo://synthetic-no-proof-photo', 'accepted',
      now() - interval '60 days' + interval '60 minutes',
      now() - interval '60 days' + interval '90 minutes')
    on conflict (pickup_task_id) do nothing;
    insert into public.refurbishment_record(refurbishment_id, item_id,
      admin_id, condition_before, condition_after, repair_note,
      refurbishment_cost, refurbishment_status, created_at)
    values(refurbishment_key, item_key, demo_admin,
      'DEMO synthetic inspection: ' || demo.inspection,
      'Cleaned, tested and prepared for resale.', demo.repair,
      demo.refurbishment_rm, 'listed', now() - interval '59 days')
    on conflict (refurbishment_id) do nothing;
    insert into public.marketplace_product(product_id, item_id,
      refurbishment_id, product_name, price, product_status, stock_quantity,
      category, brand, model, capacity, grade, battery_health_pct,
      diagnostics, warranty_months, image_path)
    values(product_key, item_key, refurbishment_key, demo.name,
      demo.resale_rm, 'available', 1, catalogue.category, catalogue.brand,
      catalogue.model, catalogue.capacity, demo.grade, demo.battery_pct,
      demo.inspection || ' DEMO representative image; not the actual device.',
      demo.warranty_months, null)
    on conflict (product_id) do nothing;
  end loop;
end $$;

commit;
