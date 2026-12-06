-- Adds 22 completed home collections, each from the customer's estimate to a
-- marketplace listing: device, estimate, pickup booking, data-wipe consent,
-- collector task, handover code, inspection, cash payout with receipt, rating,
-- refurbishment and listing. 16 smartphones and 6 tablets; listing grades
-- A x10, B x10, C x1, D x1.
--
-- Run once in the Supabase SQL Editor, after appraisal_pricing_tune_20261206.sql
-- and remove_demo_records_20261206.sql. Safe to run again: a record that is
-- already there is skipped. One statement, so an error leaves nothing behind.
--
-- Prices are not typed in: each estimate and final offer is worked out by the
-- live pricing rules (private.condition_quote) from the catalogue reference,
-- exactly as the app does. Pickup dates run back from three days ago, one
-- visit every second day, never on a Sunday.
--
-- The rows are written directly, without an app session, so:
--   * no notification or e-mail is sent;
--   * there are no photos. A pickup shows no proof photo and a listing shows
--     the placeholder until an administrator adds one (Marketplace > Edit
--     listing > Product photo);
--   * every payout is cash on collection.
-- Data only: no table, column or function is changed.

drop table if exists pg_temp.collection_records_report;
create temp table collection_records_report (
  line serial, booking text, pickup_date date, device text, listing_grade text,
  estimate_rm numeric, paid_rm numeric, resale_rm numeric, note text
);

do $$
declare
  -- Accounts. The customer owns every device; change the e-mails if needed.
  customer_email constant text := 'sunranchan8@gmail.com';
  collector_email constant text := 'chansoonkit1225@gmail.com';
  admin_emails constant text[] := array['ecocycle081@gmail.com', 'admin@ecocycle.com'];
  zone constant text := 'Asia/Kuala_Lumpur';
  series constant text := 'ecocycle-home-collection-2026-12:';

  today date := (now() at time zone 'Asia/Kuala_Lumpur')::date;
  owner_id uuid;          -- customer.customer_id
  admin_key uuid;         -- admin.admin_id
  admin_user uuid;        -- profiles.id of that administrator
  collector_key uuid;     -- collector.collector_id
  collector_user uuid;    -- profiles.id of that collector
  rules jsonb;
  visits date[] := '{}';
  day date;
  r record;
  place record;
  catalogue public.appraisal_price_reference%rowtype;
  estimate record;
  offer record;
  payout public.buyback_payout;
  item_key uuid; appraisal_key uuid; booking_key uuid; task_key uuid;
  refurbishment_key uuid; product_key uuid;
  declared jsonb; inspected jsonb; snapshot jsonb;
  visit date; slot text; hour integer; turn integer; digest text;
  created_at timestamptz; started_at timestamptz; arrived_at timestamptz;
  verified_at timestamptz; inspected_at timestamptz; responded_at timestamptz;
  paid_at timestamptz; received_at timestamptz; wiped_at timestamptz;
  listed_at timestamptz;
  area uuid;
  added integer := 0;
begin
  select c.customer_id into owner_id
  from public.customer c join public.profiles p on p.id = c.user_id
  where lower(p.email) = lower(customer_email) and p.role = 'customer'
    and p.status = 'active' and c.customer_status = 'active';
  select col.collector_id, col.user_id into collector_key, collector_user
  from public.collector col join public.profiles p on p.id = col.user_id
  where lower(p.email) = lower(collector_email) and p.role = 'collector'
    and p.status = 'active';
  select a.admin_id, a.user_id into admin_key, admin_user
  from public.admin a join public.profiles p on p.id = a.user_id
  where p.role = 'admin' and p.status = 'active' and a.status = 'active'
    and lower(p.email) = any(admin_emails)
  order by array_position(admin_emails, lower(p.email)) limit 1;
  if owner_id is null or collector_key is null or admin_key is null then
    raise exception 'Active accounts needed: customer %, collector %, and one administrator of %. Edit the e-mails at the top of this file.',
      customer_email, collector_email, admin_emails;
  end if;
  if to_regprocedure('private.condition_quote(jsonb,numeric,jsonb)') is null
     or to_regprocedure('private.appraisal_rule_snapshot()') is null
     or to_regprocedure('private.make_buyback_receipt(public.buyback_payout)') is null then
    raise exception 'Run onsite_appraisal_20261116.sql and collector_accounts_buyback_20261117.sql first.';
  end if;
  rules := private.appraisal_rule_snapshot();

  -- Visit days, newest first: every second day back from three days ago,
  -- stepping over Sundays (no collection service).
  day := today - 3;
  for turn in 1..22 loop
    if extract(isodow from day) = 7 then day := day - 1; end if;
    visits := visits || day;
    day := day - 2;
  end loop;

  for r in select * from (values
    -- seq, catalogue row (id, brand, model, capacity), listing name,
    -- customer's answers (screen, body, battery, biometric),
    -- collector's findings (screen, body, battery, biometric), battery %,
    -- data removal, certificate asked, ratings (process, collector), comment,
    -- inspection report, condition after, repair note, refurbishment cost,
    -- listing grade, listing battery %, diagnostics, resale price, warranty,
    -- slot, address number
    (1, 1157, 'Apple', 'iPhone 15', '256GB', 'Apple iPhone 15 256GB',
      'minor_scratches', 'flawless', 'healthy', true,
      'minor_scratches', 'flawless', 'healthy', true, 94,
      'customer_removed', false, 5, 5, 'Collector arrived on time and explained the price clearly.',
      'Light hairline marks on the display, frame clean. Face ID, cameras, speakers and charging tested. Battery health 94%.',
      'Cleaned, sanitised and fully tested. No parts replaced.',
      'Display polished, ports cleaned, full diagnostics passed.', 35.00,
      'A', 94, 'Face ID, cameras, speakers, microphones and charging tested. Light hairline marks on the display.',
      2099.00, 6, '09:00-11:00', 1),
    (2, 720, 'Apple', 'iPhone 14 Pro', '256GB', 'Apple iPhone 14 Pro 256GB',
      'minor_scratches', 'minor_scratches', 'reduced', true,
      'minor_scratches', 'minor_scratches', 'reduced', true, 86,
      'reset_at_facility', true, 5, 4, null,
      'Minor marks on the display and the steel frame. Face ID, all three cameras and charging tested. Battery health 86%.',
      'Battery replaced, cleaned and fully tested.',
      'Battery replaced with a new cell, frame polished, full diagnostics passed.', 180.00,
      'B', 100, 'New battery fitted. Minor marks on the display and frame. Face ID and all cameras tested.',
      1949.00, 6, '11:00-13:00', 2),
    (3, 713, 'Apple', 'iPhone 14', '128GB', 'Apple iPhone 14 128GB',
      'minor_scratches', 'minor_scratches', 'healthy', true,
      'minor_scratches', 'minor_scratches', 'healthy', true, 91,
      'customer_removed', false, 5, 5, 'Fast and friendly.',
      'Light marks on the display and back glass. Face ID, cameras, speakers and charging tested. Battery health 91%.',
      'Cleaned, sanitised and fully tested. No parts replaced.',
      'Housing cleaned, charging port serviced, full diagnostics passed.', 40.00,
      'A', 91, 'Face ID, cameras, speakers and charging tested. Light marks on the display and back.',
      1349.00, 3, '14:00-16:00', 3),
    (4, 571, 'Apple', 'iPhone 13', '128GB', 'Apple iPhone 13 128GB',
      'minor_scratches', 'minor_scratches', 'reduced', true,
      'minor_scratches', 'minor_scratches', 'reduced', true, 87,
      'customer_removed', true, 4, 5, null,
      'Screen, cameras, speakers and charging tested. Light marks on the frame. Battery health 87%.',
      'Cleaned, tested and prepared for resale.',
      'Housing cleaned, charging port serviced, full diagnostics passed.', 60.00,
      'B', 87, 'Minor frame marks. Screen, cameras and connectivity tested. Battery 87%.',
      1099.00, 3, '16:00-18:00', 4),
    (5, 578, 'Apple', 'iPhone 13 Pro', '256GB', 'Apple iPhone 13 Pro 256GB',
      'flawless', 'minor_scratches', 'healthy', true,
      'flawless', 'minor_scratches', 'healthy', true, 90,
      'reset_at_facility', true, 5, 5, 'Very smooth, the certificate arrived the next day.',
      'Display clean, light marks on the steel frame. Face ID, cameras, speakers and charging tested. Battery health 90%.',
      'Cleaned, sanitised and fully tested. No parts replaced.',
      'Frame polished, ports cleaned, full diagnostics passed.', 45.00,
      'A', 90, 'Display clean, light frame marks. Face ID, all cameras and charging tested.',
      1599.00, 3, '09:00-11:00', 5),
    (6, 486, 'Apple', 'iPhone 12', '128GB', 'Apple iPhone 12 128GB',
      'flawless', 'minor_scratches', 'reduced', true,
      'flawless', 'minor_scratches', 'weak', true, 78,
      'customer_removed', false, 4, 4, 'The battery was weaker than I thought, but the new price was explained.',
      'Display clean, light marks on the frame. Battery health measured at 78%, lower than declared. All functions tested.',
      'Battery replaced, cleaned and fully tested.',
      'Battery replaced with a new cell, ports cleaned, full diagnostics passed.', 150.00,
      'B', 100, 'New battery fitted. Light frame marks. Face ID, cameras and charging tested.',
      849.00, 3, '11:00-13:00', 6),
    (7, 45, 'Apple', 'iPhone 11', '128GB', 'Apple iPhone 11 128GB',
      'heavy_scratches', 'heavy_scratches', 'weak', true,
      'heavy_scratches', 'heavy_scratches', 'weak', true, 76,
      'customer_removed', false, null, null, null,
      'Heavy scratches across the display and back glass. Battery health 76%. Face ID, cameras and charging work.',
      'Deep cleaned and fully tested. Cosmetic wear remains.',
      'Ports and speakers cleaned, full diagnostics passed. No parts replaced.', 30.00,
      'C', 76, 'Heavy scratches on the display and back. Battery 76%. All functions tested and working.',
      499.00, 1, '14:00-16:00', 7),
    (8, 1442, 'Samsung', 'S24', '256GB', 'Samsung Galaxy S24 256GB',
      'flawless', 'flawless', 'healthy', true,
      'flawless', 'flawless', 'healthy', true, 97,
      'customer_removed', false, 5, 5, null,
      'No marks on the display or frame. Fingerprint reader, cameras, speakers and charging tested. Battery health 97%.',
      'Cleaned, sanitised and fully tested. No parts replaced.',
      'Ports cleaned, software reset, full diagnostics passed.', 30.00,
      'A', 97, 'No visible marks. Fingerprint reader, cameras, speakers and charging tested.',
      1299.00, 6, '09:00-11:00', 8),
    (9, 851, 'Samsung', 'S23', '256GB', 'Samsung Galaxy S23 256GB',
      'minor_scratches', 'flawless', 'reduced', true,
      'minor_scratches', 'flawless', 'reduced', true, 85,
      'reset_at_facility', true, 5, 5, null,
      'Light marks on the display, frame clean. Fingerprint reader, cameras and charging tested. Battery health 85%.',
      'Cleaned, tested and prepared for resale.',
      'Housing cleaned, charging port serviced, full diagnostics passed.', 50.00,
      'B', 85, 'Light display marks. Screen, cameras and connectivity tested. Battery 85%.',
      999.00, 3, '16:00-18:00', 1),
    (10, 854, 'Samsung', 'S23 Ultra', '256GB', 'Samsung Galaxy S23 Ultra 256GB',
      'flawless', 'flawless', 'reduced', true,
      'flawless', 'flawless', 'reduced', true, 88,
      'customer_removed', true, 5, 4, null,
      'No marks on the display or frame. S Pen, cameras, speakers and charging tested. Battery health 88%.',
      'Cleaned, sanitised and fully tested. No parts replaced.',
      'S Pen slot and ports cleaned, full diagnostics passed.', 60.00,
      'A', 88, 'No visible marks. S Pen, all cameras, speakers and charging tested.',
      1599.00, 6, '11:00-13:00', 2),
    (11, 666, 'Samsung', 'S22', '128GB', 'Samsung Galaxy S22 128GB',
      'minor_scratches', 'minor_scratches', 'healthy', true,
      'heavy_scratches', 'minor_scratches', 'healthy', true, 89,
      'customer_removed', false, 3, 4, 'The final price was lower than the estimate because of the screen scratches.',
      'Deeper scratches on the display than declared, visible with the screen on. Light marks on the frame. Fingerprint reader, cameras and charging tested.',
      'Cleaned, tested and prepared for resale. Display scratches remain.',
      'Display polished, housing cleaned, full diagnostics passed.', 55.00,
      'B', 89, 'Visible display scratches, light frame marks. Fingerprint reader, cameras and charging tested.',
      749.00, 3, '14:00-16:00', 3),
    (12, 1097, 'Samsung', 'A54', '256GB', 'Samsung Galaxy A54 256GB',
      'flawless', 'minor_scratches', 'healthy', true,
      'flawless', 'minor_scratches', 'healthy', true, 93,
      'customer_removed', false, null, null, null,
      'Display clean, light marks on the back cover. Fingerprint reader, cameras and charging tested. Battery health 93%.',
      'Cleaned, sanitised and fully tested. No parts replaced.',
      'Back cover cleaned, ports cleaned, full diagnostics passed.', 25.00,
      'A', 93, 'Display clean, light marks on the back. Cameras, speakers and charging tested.',
      699.00, 3, '09:00-11:00', 4),
    (13, 602, 'Samsung', 'S21 FE', '128GB', 'Samsung Galaxy S21 FE 128GB',
      'heavy_scratches', 'dented', 'weak', false,
      'heavy_scratches', 'dented', 'weak', false, 72,
      'reset_at_facility', true, 4, 5, null,
      'Heavy display scratches and a dent on the lower frame. Fingerprint reader does not respond. Battery drains quickly. Calls, cameras and charging work.',
      'Cleaned and tested. Sold as functional with the faults listed.',
      'Deep cleaned, charging port cleaned, diagnostics run. Fingerprint reader not repaired.', 20.00,
      'D', 72, 'Fingerprint reader does not work; unlock by PIN. Dent on the frame, heavy display scratches, battery 72%. Calls, cameras and charging work.',
      329.00, 0, '11:00-13:00', 5),
    (14, 1783, 'Xiaomi', 'Redmi Note 13 Pro 5G', '256GB', 'Xiaomi Redmi Note 13 Pro 5G 256GB',
      'minor_scratches', 'heavy_scratches', 'healthy', true,
      'minor_scratches', 'heavy_scratches', 'healthy', true, 90,
      'customer_removed', false, 5, 5, null,
      'Light marks on the display, heavier scratches on the back cover. Fingerprint reader, cameras and charging tested. Battery health 90%.',
      'Cleaned, tested and prepared for resale.',
      'Back cover polished, ports cleaned, full diagnostics passed.', 35.00,
      'B', 90, 'Scratches on the back cover, light display marks. Cameras, speakers and charging tested.',
      529.00, 3, '16:00-18:00', 6),
    (15, 1582, 'Google', 'Pixel 8', '128GB', 'Google Pixel 8 128GB',
      'minor_scratches', 'flawless', 'healthy', true,
      'minor_scratches', 'flawless', 'healthy', true, 92,
      'customer_removed', true, 5, 5, 'Easy process from booking to payment.',
      'Light marks on the display, frame clean. Fingerprint reader, cameras, speakers and charging tested. Battery health 92%.',
      'Cleaned, sanitised and fully tested. No parts replaced.',
      'Display polished, ports cleaned, full diagnostics passed.', 30.00,
      'A', 92, 'Light display marks. Fingerprint reader, cameras, speakers and charging tested.',
      1099.00, 3, '14:00-16:00', 7),
    (16, 1323, 'Honor', 'Honor 90', '256GB', 'Honor 90 256GB',
      'heavy_scratches', 'flawless', 'reduced', true,
      'heavy_scratches', 'flawless', 'reduced', true, 84,
      'customer_removed', false, 4, 4, null,
      'Visible scratches on the curved display, back clean. Fingerprint reader, cameras and charging tested. Battery health 84%.',
      'Cleaned, tested and prepared for resale. Display scratches remain.',
      'Display polished, ports cleaned, full diagnostics passed.', 45.00,
      'B', 84, 'Visible display scratches, back clean. Cameras, speakers and charging tested. Battery 84%.',
      749.00, 3, '09:00-11:00', 8),
    (17, 1406, 'Apple', 'iPad Air 5', '64GB Wi-Fi', 'Apple iPad Air 5 64GB Wi-Fi',
      'minor_scratches', 'flawless', 'healthy', true,
      'minor_scratches', 'flawless', 'healthy', true, 93,
      'reset_at_facility', true, 5, 5, null,
      'Light marks on the display, aluminium back clean. Touch ID, cameras, speakers and charging tested. Battery health 93%.',
      'Cleaned, sanitised and fully tested. No parts replaced.',
      'Display polished, speaker grilles cleaned, full diagnostics passed.', 40.00,
      'A', 93, 'Light display marks. Touch ID, cameras, speakers and charging tested.',
      1349.00, 6, '11:00-13:00', 1),
    (18, 1691, 'Apple', 'iPad 10 10.9-inch Wi-Fi', '64GB', 'Apple iPad 10 10.9-inch Wi-Fi 64GB',
      'minor_scratches', 'minor_scratches', 'reduced', true,
      'minor_scratches', 'minor_scratches', 'reduced', true, 86,
      'customer_removed', false, null, null, null,
      'Minor marks on the display and the back. Touch ID, cameras, speakers and charging tested. Battery health 86%.',
      'Cleaned, tested and prepared for resale.',
      'Housing cleaned, charging port serviced, full diagnostics passed.', 50.00,
      'B', 86, 'Minor marks on the display and back. Touch ID, speakers and charging tested. Battery 86%.',
      999.00, 3, '16:00-18:00', 2),
    (19, 698, 'Apple', 'iPad 9 10.2-inch', '64GB Wi-Fi', 'Apple iPad 9 10.2-inch 64GB Wi-Fi',
      'minor_scratches', 'minor_scratches', 'healthy', true,
      'minor_scratches', 'minor_scratches', 'healthy', true, 91,
      'customer_removed', false, 5, 5, null,
      'Light marks on the display and back. Home button, Touch ID, cameras and charging tested. Battery health 91%.',
      'Cleaned, sanitised and fully tested. No parts replaced.',
      'Housing cleaned, Lightning port serviced, full diagnostics passed.', 30.00,
      'A', 91, 'Light marks on the display and back. Touch ID, speakers and charging tested.',
      649.00, 3, '09:00-11:00', 3),
    (20, 1683, 'Samsung', 'Tab S9 FE Wi-Fi', '128GB', 'Samsung Galaxy Tab S9 FE Wi-Fi 128GB',
      'flawless', 'minor_scratches', 'healthy', true,
      'flawless', 'minor_scratches', 'healthy', true, 95,
      'customer_removed', true, 5, 5, null,
      'Display clean, light marks on the back. S Pen, fingerprint reader, speakers and charging tested. Battery health 95%.',
      'Cleaned, sanitised and fully tested. No parts replaced.',
      'Back cleaned, ports cleaned, full diagnostics passed.', 30.00,
      'A', 95, 'Display clean, light marks on the back. S Pen, speakers and charging tested.',
      849.00, 6, '14:00-16:00', 4),
    (21, 1770, 'Xiaomi', 'Xiaomi Pad 6', '128GB', 'Xiaomi Pad 6 128GB',
      'minor_scratches', 'minor_scratches', 'healthy', true,
      'minor_scratches', 'heavy_scratches', 'healthy', true, 88,
      'customer_removed', false, 4, 5, null,
      'Light marks on the display. Deeper scratches on the back cover than declared. Speakers, cameras and charging tested. Battery health 88%.',
      'Cleaned, tested and prepared for resale.',
      'Back cover polished, charging port serviced, full diagnostics passed.', 40.00,
      'B', 88, 'Scratches on the back cover, light display marks. Display, speakers and charging tested.',
      599.00, 1, '11:00-13:00', 5),
    (22, 1738, 'Huawei', 'MatePad 11-inch 2023', '128GB', 'Huawei MatePad 11-inch 2023 128GB',
      'minor_scratches', 'flawless', 'reduced', true,
      'minor_scratches', 'flawless', 'reduced', true, 83,
      'reset_at_facility', true, null, null, null,
      'Light marks on the display, back clean. Speakers, cameras and charging tested. Battery health 83%.',
      'Cleaned, tested and prepared for resale.',
      'Display polished, ports cleaned, full diagnostics passed.', 45.00,
      'B', 83, 'Light display marks, back clean. Speakers and charging tested. Battery 83%.',
      699.00, 3, '16:00-18:00', 6)
  ) as v(seq, reference_id, brand, model, capacity, listing_name,
    told_screen, told_body, told_battery, told_biometric,
    found_screen, found_body, found_battery, found_biometric, battery_pct,
    data_removal, certificate, process_rating, collector_rating, comment,
    report, condition_after, repair_note, refurbishment_cost,
    listing_grade, listing_battery, diagnostics, resale_rm, warranty_months,
    slot, place_no)
  order by seq loop
    item_key := md5(series || r.seq || ':device')::uuid;
    if exists (select 1 from public.e_waste_item where item_id = item_key) then
      continue;
    end if;
    appraisal_key := md5(series || r.seq || ':estimate')::uuid;
    booking_key := md5(series || r.seq || ':pickup')::uuid;
    task_key := md5(series || r.seq || ':task')::uuid;
    refurbishment_key := md5(series || r.seq || ':refurbishment')::uuid;
    product_key := md5(series || r.seq || ':listing')::uuid;
    digest := md5(series || r.seq || ':numbers');
    if exists (select 1 from public.booking_appointment b
        where b.booking_id <> booking_key
          and private.ref_code('BK', b.booking_id) = private.ref_code('BK', booking_key)) then
      raise exception 'Booking reference % is already in use.', private.ref_code('BK', booking_key);
    end if;

    select * into catalogue from public.appraisal_price_reference c
    where c.reference_id = r.reference_id and c.active
      and c.brand = r.brand and c.model = r.model and c.capacity = r.capacity;
    if not found then
      raise exception 'Catalogue row % (% % %) is missing, changed or not offered.',
        r.reference_id, r.brand, r.model, r.capacity;
    end if;

    select * into place from (values
      (1, '12, Jalan Putra 1/3, Bandar Putra, 85000 Segamat, Johor', 2.4689, 102.8957),
      (2, '45, Jalan Yayasan 6, Taman Yayasan, 85000 Segamat, Johor', 2.4712, 102.9061),
      (3, '8, Jalan Genuang Perdana 2, Taman Genuang Perdana, 85000 Segamat, Johor', 2.4598, 102.9104),
      (4, '27, Jalan Putra 2/4, Bandar Putra, 85000 Segamat, Johor', 2.4671, 102.8932),
      (5, '19, Jalan Kemuning 5, Taman Kemuning, 85000 Segamat, Johor', 2.4744, 102.8989),
      (6, '63, Jalan Segar 3, Taman Segar, 85000 Segamat, Johor', 2.4629, 102.9038),
      (7, '5, Lorong Jaya 2, Kampung Tengah, 85000 Segamat, Johor', 2.4575, 102.8976),
      (8, '31, Jalan Yayasan 12, Taman Yayasan, 85000 Segamat, Johor', 2.4726, 102.9082)
    ) as p(no, address, lat, lng) where p.no = r.place_no;
    area := null;
    if to_regprocedure('private.collection_area(double precision,double precision)') is not null then
      area := private.collection_area(place.lat::double precision, place.lng::double precision);
    end if;

    -- When each step happened. Visits are spread so that devices of one
    -- brand do not arrive on consecutive days.
    turn := (r.seq * 7) % 23;                       -- 1..22, each once
    visit := visits[turn];
    slot := r.slot;
    if extract(isodow from visit) = 6 and slot in ('14:00-16:00', '16:00-18:00') then
      slot := '09:00-11:00';                        -- Saturday is mornings only
    end if;
    hour := left(slot, 2)::integer;
    created_at := ((visit - 3) + time '19:40' + r.seq * interval '7 minutes') at time zone zone;
    started_at := (visit + make_time(hour, 0, 0) + interval '12 minutes'
      + (r.seq % 4) * interval '6 minutes') at time zone zone;
    arrived_at := started_at + interval '19 minutes' + (r.seq % 5) * interval '2 minutes';
    verified_at := arrived_at + interval '4 minutes';
    inspected_at := verified_at + interval '13 minutes';
    responded_at := inspected_at + interval '4 minutes';
    paid_at := responded_at + interval '3 minutes';
    received_at := paid_at + interval '2 minutes';
    wiped_at := ((visit + 1) + time '10:15' + r.seq * interval '2 minutes') at time zone zone;
    listed_at := ((visit + 2) + time '15:30' + r.seq * interval '3 minutes') at time zone zone;

    -- Estimate from the customer's answers, priced by the live rules.
    declared := jsonb_build_object(
      'cosmetic', case
        when r.told_screen in ('cracked', 'not_working') or r.told_body = 'cracked' then 'cracked'
        when r.told_screen = 'heavy_scratches' or r.told_body in ('heavy_scratches', 'dented') then 'heavy_wear'
        when r.told_screen = 'minor_scratches' and r.told_body = 'minor_scratches' then 'visible_wear'
        when r.told_screen = 'minor_scratches' or r.told_body = 'minor_scratches' then 'light_wear'
        else 'like_new' end,
      'battery', r.told_battery, 'powers_on', true, 'core_functions_ok', true,
      'activation_locked', false, 'unlocked', true,
      'screen_condition', r.told_screen, 'body_condition', r.told_body,
      'biometric_ok', r.told_biometric, 'cameras_ok', true, 'issues', '[]'::jsonb);
    select * into estimate
    from private.condition_quote(declared, catalogue.trade_in_reference_rm, rules);
    snapshot := jsonb_build_object('rule_version', 2, 'method', 'condition_factors_v2',
      'reference_price', catalogue.trade_in_reference_rm, 'rules', rules,
      'source', 'original_estimate', 'captured_at', created_at);

    -- Final offer from what the collector found.
    inspected := jsonb_build_object('unlocked', true,
      'screen_condition', r.found_screen, 'body_condition', r.found_body,
      'battery', r.found_battery, 'biometric_ok', r.found_biometric,
      'core_functions_ok', true, 'cameras_ok', true, 'issues', '[]'::jsonb,
      'data_removal', r.data_removal);
    select * into offer
    from private.condition_quote(inspected, catalogue.trade_in_reference_rm, rules);

    insert into public.e_waste_item(item_id, customer_id, category, brand, model,
      condition_status, image_url, created_at, capacity, reference_id)
    values (item_key, owner_id, catalogue.category, catalogue.brand, catalogue.model,
      estimate.grade, null, created_at, catalogue.capacity, catalogue.reference_id);

    insert into public.price_appraisal(appraisal_id, item_id, estimated_price,
      final_price, appraisal_status, appraised_at, admin_note, grade,
      reference_price, rule_version, condition_answers, calculation_breakdown,
      pricing_snapshot)
    values (appraisal_key, item_key, estimate.estimated_price, offer.estimated_price,
      'confirmed', created_at, null, estimate.grade,
      catalogue.trade_in_reference_rm, 2, declared,
      jsonb_build_object('source_reference_id', catalogue.reference_id,
        'source_month', catalogue.source_month, 'source_url', catalogue.source_url,
        'currency', 'MYR') || estimate.breakdown,
      snapshot);

    insert into public.booking_appointment(booking_id, customer_id, item_id,
      pickup_address, pickup_date, pickup_time, booking_status, created_at,
      pickup_lat, pickup_lng, service_area_id)
    values (booking_key, owner_id, item_key, place.address, visit, slot,
      'completed', created_at + interval '4 minutes', place.lat, place.lng, area);

    -- A data wipe is carried out only when the customer asked for a certificate.
    insert into public.data_wipe_consent(booking_id, data_removal_confirmed,
      factory_reset_allowed, certificate_requested, consented_at,
      wipe_started_at, wipe_started_by, wipe_completed_at, wipe_note,
      certified_at, certified_by)
    values (booking_key, true, true, r.certificate, created_at + interval '4 minutes',
      case when r.certificate then wiped_at end,
      case when r.certificate then admin_user end,
      case when r.certificate then wiped_at + interval '95 minutes' end,
      case when r.certificate then 'Administrator confirmed actual data erasure is complete.' end,
      case when r.certificate then wiped_at + interval '95 minutes' end,
      case when r.certificate then admin_user end);

    insert into public.pickup_task(pickup_task_id, booking_id, collector_id,
      task_status, started_at, arrived_at, completed_at, proof_image_url,
      arrival_method, arrival_distance_m, arrival_accuracy_m)
    values (task_key, booking_key, collector_key, 'completed', started_at,
      arrived_at, received_at, null, 'gps',
      8 + (('x' || substr(digest, 1, 4))::bit(16)::integer % 37),
      4 + (('x' || substr(digest, 5, 4))::bit(16)::integer % 9));

    insert into public.pickup_handover(pickup_task_id, booking_id, handover_code,
      code_issued_at, failed_attempts, device_serial, verified_at, verified_by,
      verify_method)
    values (task_key, booking_key,
      lpad((('x' || substr(digest, 9, 6))::bit(24)::integer % 1000000)::text, 6, '0'),
      started_at, 0,
      '35' || lpad((('x' || substr(digest, 15, 12))::bit(48)::bigint % 10000000000000)::text, 13, '0'),
      verified_at, collector_user, 'code');

    insert into public.pickup_inspection(pickup_task_id, booking_id,
      condition_answers, battery_health_pct, inspection_report, proposed_price,
      proof_image_url, offer_status, inspected_at, responded_at,
      recommended_price, pricing_snapshot, calculation_breakdown,
      price_review_status, quote_version, price_review_history)
    values (task_key, booking_key, inspected, r.battery_pct, r.report,
      offer.estimated_price, '', 'accepted', inspected_at, responded_at,
      offer.estimated_price, snapshot, offer.breakdown, 'not_required', 1,
      jsonb_build_array(jsonb_build_object('at', inspected_at,
        'actor', collector_user, 'action', 'submitted', 'reason', null,
        'version', 1, 'proposed_price', offer.estimated_price,
        'recommended_price', offer.estimated_price, 'requires_approval', false,
        'max_difference_rm', 100, 'max_difference_percent', 10)));

    -- Cash on collection: the collector records it, the customer confirms.
    payout := null;
    payout.payout_id := md5(series || r.seq || ':payout')::uuid;
    payout.booking_id := booking_key;
    payout.customer_id := owner_id;
    payout.payout_method := 'cash';
    payout.amount := offer.estimated_price;
    payout.payout_status := 'paid';
    payout.payout_ref := private.ref_code('CASH', payout.payout_id);
    payout.paid_by := collector_user;
    payout.paid_at := paid_at;
    insert into public.buyback_payout(payout_id, booking_id, customer_id,
      payout_method, amount, payout_status, payout_ref, paid_by, paid_at,
      created_at, updated_at, receipt_snapshot, received_at)
    values (payout.payout_id, booking_key, owner_id, 'cash', payout.amount,
      'paid', payout.payout_ref, collector_user, paid_at,
      created_at + interval '4 minutes', received_at,
      private.make_buyback_receipt(payout), received_at);
    -- The insert starts a fresh 72-hour confirmation window; date it from the
    -- payment instead. The customer has already confirmed, so nothing waits on it.
    update public.buyback_payout set receipt_due_at = payout.paid_at + interval '72 hours'
    where payout_id = payout.payout_id;

    if r.process_rating is not null then
      insert into public.collection_feedback(booking_id, process_rating,
        collector_rating, comment, created_at)
      values (booking_key, r.process_rating, r.collector_rating, r.comment,
        received_at + interval '3 hours' + r.seq * interval '11 minutes');
    end if;

    insert into public.refurbishment_record(refurbishment_id, item_id, admin_id,
      condition_before, condition_after, repair_note, refurbishment_cost,
      refurbishment_status, created_at)
    values (refurbishment_key, item_key, admin_key, r.report, r.condition_after,
      r.repair_note, r.refurbishment_cost, 'listed', listed_at);

    insert into public.marketplace_product(product_id, item_id, refurbishment_id,
      product_name, price, product_status, stock_quantity, category, brand,
      model, capacity, grade, battery_health_pct, diagnostics, warranty_months,
      image_path, created_at, updated_at, listed_at)
    values (product_key, item_key, refurbishment_key, r.listing_name,
      r.resale_rm, 'available', 1, catalogue.category, catalogue.brand,
      catalogue.model, catalogue.capacity, r.listing_grade, r.listing_battery,
      r.diagnostics, r.warranty_months, null, listed_at, listed_at, listed_at);

    insert into collection_records_report(booking, pickup_date, device,
      listing_grade, estimate_rm, paid_rm, resale_rm, note)
    values (private.ref_code('BK', booking_key), visit, r.listing_name,
      r.listing_grade, estimate.estimated_price, offer.estimated_price,
      r.resale_rm, catalogue.category);
    added := added + 1;
  end loop;

  insert into collection_records_report(booking, note)
  values ('TOTAL', added || ' collections added' ||
    case when added < 22 then ' (' || (22 - added) || ' already there, skipped)' else '' end);
end $$;

select booking, pickup_date, device, listing_grade, estimate_rm, paid_rm,
  resale_rm, note
from collection_records_report order by line;
