import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

export async function runFlows({ db, q, one, actor, rpc, test, rejects }) {
  const ids = Object.fromEntries(['a', 'b', 'admin', 'collector', 'collector2'].map(k => [k, randomUUID()]));
  let collectorId, collector2Id, reference, booking, task, item, product, order, checkout;
  const tomorrow = (await one("select (now() at time zone 'Asia/Kuala_Lumpur')::date + 1 as day")).day.toISOString().slice(0,10);
  const point = { lat: 3.139, lng: 101.6869 };
  const address = 'QA TEST ONLY, Kuala Lumpur City Gallery, Kuala Lumpur';
  const avatar = `${ids.a}/${randomUUID()}.png`;
  const conditions = { unlocked: true, screen_condition: 'flawless', body_condition: 'minor_scratches', battery: 'weak', biometric_ok: true, core_functions_ok: true, cameras_ok: true, issues: [], data_removal: 'customer_removed' };
  const quoteArgs = () => ({ p_reference_id: reference, p_unlocked: true, p_screen_condition: 'flawless', p_body_condition: 'minor_scratches', p_battery: 'weak', p_biometric_ok: true, p_core_functions_ok: true, p_cameras_ok: true, p_issues: [] });
  async function quote() {
    const id = await rpc('create_customer_appraisal_v2', quoteArgs());
    return one('select * from price_appraisal where appraisal_id=$1', [id]);
  }
  const bookingArgs = (itemId, slot = '09:00-11:00', method = 'cash') => ({ p_item_id: itemId, p_pickup_address: address, p_pickup_date: tomorrow, p_pickup_time: slot, p_pickup_lat: point.lat, p_pickup_lng: point.lng, p_data_removal_confirmed: true, p_factory_reset_allowed: true, p_wipe_certificate_requested: true, p_payout_method: method, ...(method === 'cash' ? {} : { p_payout_account_name: 'QA Customer', p_payout_account_ref: '0123456789' }) });
  async function assign(bookingId, col = collectorId) {
    await actor(ids.admin);
    await rpc('admin_decide_booking', { p_booking_id: bookingId, p_action: 'confirm' });
    await rpc('admin_assign_pickup', { p_booking_id: bookingId, p_collector_id: col });
    return (await one('select pickup_task_id from pickup_task where booking_id=$1', [bookingId])).pickup_task_id;
  }
  async function startArrive(taskId, colUser = ids.collector) {
    await actor(colUser);
    await rpc('collector_advance_pickup', { p_pickup_task_id: taskId, p_next_status: 'en_route', p_demo: true });
    await rpc('collector_mark_arrival', { p_pickup_task_id: taskId, p_latitude: point.lat, p_longitude: point.lng, p_accuracy_m: 5, p_sampled_at: new Date().toISOString() });
  }
  async function inspect(taskId, bookingId, user = ids.a, colUser = ids.collector) {
    await actor(user);
    const h = (await rpc('customer_handover_codes')).find(h => h.booking_id === bookingId);
    await actor(colUser);
    await rpc('collector_verify_handover', { p_pickup_task_id: taskId, p_code: h.handover_code, p_device_serial: 'QA-SERIAL-1234' });
    const proof = `${colUser}/${taskId}/qa.jpg`;
    await q("insert into storage.objects(bucket_id,name) values('ecocycle-pickup-proofs',$1)", [proof]);
    await rpc('collector_submit_inspection', { p_pickup_task_id: taskId, p_condition_answers: conditions, p_battery_health_pct: 75, p_inspection_report: 'QA inspection: all functions checked and personal data removed.', p_proposed_price: 500, p_proof_image_url: proof });
  }
  const publishArgs = (id) => ({ p_item_id: id, p_condition_after: 'QA refurbished and tested', p_repair_note: 'QA battery replaced and cleaned', p_refurbishment_cost: 100, p_product_name: 'QA Refurbished smartphone', p_price: 800, p_grade: 'B', p_battery_health_pct: 95, p_diagnostics: 'QA all diagnostic checks passed', p_warranty_months: 3, p_image_path: null });
  async function reserve(listing) {
    await actor(null, 'service_role');
    return rpc('marketplace_reserve_checkout', { p_customer_user_id: ids.a, p_items: [{ product_id: listing, quantity: 1 }], p_delivery_address: address });
  }
  async function pay(co) {
    await actor(null, 'service_role');
    await rpc('marketplace_attach_stripe_session', { p_checkout_id: co, p_session_id: `cs_test_${co}` });
    return rpc('marketplace_complete_checkout', { p_checkout_id: co, p_session_id: `cs_test_${co}`, p_amount_cents: 80000, p_currency: 'myr', p_transaction_ref: `pi_test_${co}` });
  }

  await test('01/05 provisioning, profile, consent, address and avatar ownership', async () => {
    await actor(null, 'postgres');
    for (const [name,id] of Object.entries(ids)) {
      await q("insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values($1,$2,now(),$3)", [id, `qa-${name}@example.invalid`, JSON.stringify({ display_name: `QA ${name}` })]);
    }
    await q("update profiles set role='admin' where id=$1", [ids.admin]);
    await actor(ids.a);
    await rpc('accept_privacy_notice', { p_version: '2026-10-01' });
    await q("update profiles set display_name='QA Customer A', phone='0123456789' where id=$1", [ids.a]);
    await rpc('set_customer_pickup_address', { new_address: address, new_lat: point.lat, new_lng: point.lng, new_preferred_contact: 'email' });
    assert.equal((await one('select default_address from customer where user_id=$1', [ids.a])).default_address, address);
    assert.equal((await one('select address from profiles where id=$1', [ids.a])).address, address);
    await q("insert into storage.objects(bucket_id,name) values('ecocycle-avatars',$1)", [avatar]);
    await rpc('set_customer_avatar_path', { new_path: avatar });
    await actor(ids.b);
    assert.equal((await q('select * from profiles where id=$1', [ids.a])).length, 0);
    assert.equal((await q('select * from storage.objects where name=$1', [avatar])).length, 0);
  });
  await test('06 own role and status protected; Collector role provisions staff row', async () => {
    await actor(ids.admin);
    await rejects(() => rpc('admin_set_user_role', { p_user_id: ids.admin, p_role: 'customer' }), /own role/);
    await rejects(() => rpc('admin_set_user_status', { p_user_id: ids.admin, p_active: false }), /own account/);
    for (const user of [ids.collector, ids.collector2]) await rpc('admin_set_user_role', { p_user_id: user, p_role: 'collector' });
    collectorId = (await one('select collector_id from collector where user_id=$1', [ids.collector])).collector_id;
    collector2Id = (await one('select collector_id from collector where user_id=$1', [ids.collector2])).collector_id;
  });
  await test('07/08 collector shift appears in dispatch list', async () => {
    for (const user of [ids.collector, ids.collector2]) {
      await actor(user);
      await rpc('update_collector_profile', { p_vehicle_no: 'QA1234', p_assigned_area: 'Kuala Lumpur', p_availability_status: 'available' });
    }
    await actor(ids.admin);
    const rows = await rpc('home_collection_collectors');
    assert.equal(rows.length, 2);
  });
  await test('09/10 live factors change new previews; preview creates no saved quote', async () => {
    await actor(ids.a);
    reference = (await one("select reference_id from appraisal_price_reference where active and trade_in_reference_rm > 1000 order by reference_id limit 1")).reference_id;
    const before = await rpc('preview_customer_appraisal_v2', quoteArgs());
    assert.equal((await q('select * from price_appraisal')).length, 0);
    await actor(ids.admin);
    const original = (await one("select factor from appraisal_condition_rule where rule_version=2 and condition_key='battery' and answer_key='weak'")).factor;
    await rpc('admin_set_condition_factor', { p_condition_key: 'battery', p_answer_key: 'weak', p_factor: 0.5 });
    await actor(ids.a);
    const after = await rpc('preview_customer_appraisal_v2', quoteArgs());
    assert.ok(Number(after.estimated_price) < Number(before.estimated_price));
    await actor(ids.admin);
    await rpc('admin_set_condition_factor', { p_condition_key: 'battery', p_answer_key: 'weak', p_factor: Number(original) });
    await actor(ids.a);
    const saved = await quote();
    item = saved.item_id;
    assert.equal(Number(saved.estimated_price), Number(before.estimated_price));
    return { reference, before: before.estimated_price, after: after.estimated_price };
  });
  await test('11 invalid payout and missing wipe consent rejected atomically', async () => {
    await actor(ids.a);
    await rejects(() => rpc('create_customer_pickup_booking', { ...bookingArgs(item, undefined, 'duitnow'), p_payout_account_ref: '12' }), /DuitNow/);
    await rejects(() => rpc('create_customer_pickup_booking', { ...bookingArgs(item), p_factory_reset_allowed: false }), /consent/);
    assert.equal((await q('select * from booking_appointment')).length, 0);
    booking = await rpc('create_customer_pickup_booking', bookingArgs(item));
    assert.ok(booking);
  });
  await test('10 preview and saved estimate must match for liquid damage with working core functions', async () => {
    await actor(ids.a);
    const args={...quoteArgs(),p_battery:'reduced',p_issues:['liquid_damage']};
    const preview=await rpc('preview_customer_appraisal_v2',args);
    const id=await rpc('create_customer_appraisal_v2',args);
    const saved=await one('select estimated_price,condition_answers,calculation_breakdown from price_appraisal where appraisal_id=$1',[id]);
    assert.equal(Number(saved.estimated_price),Number(preview.estimated_price),JSON.stringify({preview:preview.estimated_price,saved:saved.estimated_price,savedAnswers:saved.condition_answers,savedBreakdown:saved.calculation_breakdown}));
  });
  await test('QA01 regression: 256 issue and function answer combinations preserve preview price and original answers', async () => {
    await actor(ids.a);
    const issues=['swollen_battery','liquid_damage','no_power','non_genuine_parts','rooted'];
    let checked=0;
    for(let mask=0;mask<32;mask++) {
      for(let flags=0;flags<8;flags++) {
        const args={...quoteArgs(),p_issues:issues.filter((_,i)=>mask&(1<<i)),p_biometric_ok:!!(flags&1),p_core_functions_ok:!!(flags&2),p_cameras_ok:!!(flags&4)};
        const preview=await rpc('preview_customer_appraisal_v2',args);
        const id=await rpc('create_customer_appraisal_v2',args);
        const saved=await one('select estimated_price,condition_answers from price_appraisal where appraisal_id=$1',[id]);
        assert.equal(Number(saved.estimated_price),Number(preview.estimated_price),JSON.stringify({mask,flags,preview:preview.estimated_price,saved:saved.estimated_price}));
        for(const key of ['biometric_ok','core_functions_ok','cameras_ok','issues']) assert.deepEqual(saved.condition_answers[key],args['p_'+key],key);
        checked++;
      }
    }
    return {checked};
  });
  await test('12 booking notifications reach customer and admin', async () => {
    await actor(ids.a);
    assert.ok((await q("select * from notification where event_key='booking_received'")).length > 0);
    await actor(ids.admin);
    assert.ok((await q("select * from notification where event_key='admin_new_booking'")).length > 0);
  });
  await test('11 expired estimate cannot create a booking after seven days', async () => {
    await actor(ids.a); const a=await quote();
    await actor(null,'postgres');
    await q("update price_appraisal set appraised_at=now()-interval '8 days' where appraisal_id=$1",[a.appraisal_id]);
    await actor(ids.a);
    await rejects(()=>rpc('create_customer_pickup_booking',bookingArgs(a.item_id,'16:00-18:00')),/expired|valid/i);
  });
  await test('13 assignment writes task, notifications and audit', async () => {
    task = await assign(booking);
    assert.ok((await q("select * from audit_log where target_id=$1 and action='pickup.assigned'", [booking])).length > 0);
    await actor(ids.collector);
    assert.ok((await q("select * from notification where event_key='task_assigned'")).length > 0);
  });
  await test('11/13 slot capacity and double assignment rejected', async () => {
    await actor(ids.a);
    const second = await quote();
    const b2 = await rpc('create_customer_pickup_booking', bookingArgs(second.item_id));
    const third = await quote();
    await rejects(() => rpc('create_customer_pickup_booking', bookingArgs(third.item_id)), /fully booked/);
    await actor(ids.admin);
    await rpc('admin_decide_booking', { p_booking_id: b2, p_action: 'confirm' });
    await rejects(() => rpc('admin_assign_pickup', { p_booking_id: b2, p_collector_id: collectorId }), /already has/);
    await actor(ids.a);
    await rpc('change_customer_booking', { p_booking_id: b2, p_action: 'cancel' });
  });
  await test('14 early journey rejected; explicit demo start succeeds', async () => {
    await actor(ids.collector);
    await rejects(() => rpc('collector_advance_pickup', { p_pickup_task_id: task, p_next_status: 'en_route' }), /Start the journey on/);
    await rpc('collector_advance_pickup', { p_pickup_task_id: task, p_next_status: 'en_route', p_demo: true });
  });
  await test('15 GPS samples persist; only booking owner can read tracking', async () => {
    await actor(ids.collector);
    await rpc('collector_record_pickup_locations', { p_pickup_task_id: task, p_points: [{ latitude: 3.14, longitude: point.lng, accuracy_m: 5, sampled_at: new Date().toISOString() }] });
    await actor(ids.a);
    assert.ok(await rpc('customer_tracking_details', { p_booking_id: booking }));
    await actor(ids.b);
    assert.equal(await rpc('customer_tracking_details', { p_booking_id: booking }), null);
  });
  await test('16 arrival distance, accuracy, staleness and 200 m boundary', async () => {
    await actor(ids.collector);
    const args = { p_pickup_task_id: task, p_latitude: point.lat, p_longitude: point.lng, p_accuracy_m: 5, p_sampled_at: new Date().toISOString() };
    await rejects(() => rpc('collector_mark_arrival', { ...args, p_latitude: point.lat + 0.01 }), /within 200/);
    await rejects(() => rpc('collector_mark_arrival', { ...args, p_accuracy_m: 159 }), /accuracy/);
    await rejects(() => rpc('collector_mark_arrival', { ...args, p_sampled_at: new Date(Date.now() - 600000).toISOString() }), /recent valid/);
    await rpc('collector_mark_arrival', args);
  });
  await test('17/18 wrong handover attempts persist, lock after five and reset', async () => {
    await actor(ids.a);
    let h = (await rpc('customer_handover_codes')).find(h => h.booking_id === booking);
    assert.match(h.handover_code, /^\d{6}$/);
    await actor(ids.collector);
    await rejects(() => q('select * from pickup_handover'), /permission denied/);
    for (let i = 0; i < 5; i++) {
      const result = await rpc('collector_verify_handover', { p_pickup_task_id: task, p_code: h.handover_code === '000000' ? '111111' : '000000', p_device_serial: 'QA-1234' });
      assert.equal(result.attempts_left, 4-i);
    }
    await rejects(() => rpc('collector_verify_handover', { p_pickup_task_id: task, p_code: h.handover_code, p_device_serial: 'QA-1234' }), /Too many/);
    await actor(ids.a);
    await rpc('customer_refresh_handover_code', { p_booking_id: booking });
    h = (await rpc('customer_handover_codes')).find(h => h.booking_id === booking);
    assert.equal(h.attempts_left, 5);
  });
  await test('19/20 verified inspection, acceptance and final price', async () => {
    await inspect(task, booking);
    await actor(ids.b);
    await rejects(() => rpc('customer_respond_inspection', { p_booking_id: booking, p_accept: true }), /No offer/);
    await actor(ids.a);
    await rpc('customer_respond_inspection', { p_booking_id: booking, p_accept: true });
    assert.equal((await one('select booking_status from booking_appointment where booking_id=$1', [booking])).booking_status, 'completed');
    assert.equal(Number((await one('select final_price from price_appraisal where item_id=$1', [item])).final_price), 500);
  });
  await test('21 only assigned collector records cash; repeated payout is idempotent', async () => {
    await actor(ids.admin);
    await rejects(() => rpc('admin_mark_payout_paid', { p_booking_id: booking, p_reference: 'QA-CASH' }), /collector/);
    await actor(ids.collector);
    await rpc('collector_mark_cash_paid', { p_pickup_task_id: task });
    await rpc('collector_mark_cash_paid', { p_pickup_task_id: task });
    await actor(ids.a);
    assert.equal((await one('select payout_status from buyback_payout where booking_id=$1', [booking])).payout_status, 'paid');
    assert.equal((await q("select * from notification where event_key='payout_paid'")).length, 1);
  });
  await test('22/23 certificate, notifications and collection ratings', async () => {
    await actor(ids.admin);
    await rpc('admin_issue_wipe_certificate', { p_booking_id: booking });
    await actor(ids.a);
    assert.ok((await one('select certified_at from data_wipe_consent where booking_id=$1', [booking])).certified_at);
    await rpc('customer_rate_collection', { p_booking_id: booking, p_process_rating: 5, p_collector_rating: 4, p_comment: 'QA successful collection' });
  });
  await test('24/25 no-show waits 10 min, requires contacts 3 min apart, dispute and close', async () => {
    await actor(ids.a);
    const a = await quote();
    const b = await rpc('create_customer_pickup_booking', bookingArgs(a.item_id, '11:00-13:00'));
    const t = await assign(b);
    await startArrive(t);
    const args = { p_pickup_task_id: t, p_reason_code: 'no_show', p_collector_note: 'QA nobody answered after waiting', p_gps_lat: point.lat, p_gps_lng: point.lng, p_gps_accuracy_m: 5, p_gps_sampled_at: new Date().toISOString() };
    await rejects(() => rpc('collector_report_pickup_exception', args), /10 minutes/);
    await actor(null, 'postgres');
    await q("update pickup_task set arrived_at=now()-interval '11 minutes' where pickup_task_id=$1", [t]);
    await actor(ids.collector);
    await rejects(() => rpc('collector_report_pickup_exception', args), /two contact/);
    await rpc('collector_log_contact_attempt', { p_pickup_task_id: t, p_method: 'call' });
    await rpc('collector_log_contact_attempt', { p_pickup_task_id: t, p_method: 'call' });
    await rejects(() => rpc('collector_report_pickup_exception', args), /3 minutes/);
    await actor(null, 'postgres');
    await q("update pickup_contact_attempt set attempted_at=now()-interval '4 minutes' where attempt_id=(select attempt_id from pickup_contact_attempt where pickup_task_id=$1 order by attempted_at limit 1)", [t]);
    await actor(ids.collector);
    await rpc('collector_report_pickup_exception', args);
    await actor(ids.a);
    await rpc('customer_respond_pickup_exception', { p_booking_id: b, p_action: 'dispute', p_note: 'QA customer disputes the report' });
    await actor(ids.admin);
    await rpc('admin_resolve_pickup_exception', { p_booking_id: b, p_finding: 'admin_not_customer_fault', p_admin_note: 'QA reviewed the contact and GPS evidence' });
    assert.equal((await one('select case_status from pickup_exception where booking_id=$1',[b])).case_status, 'closed');
  });
  await test('26 customer cancellation before inspection cancels payout', async () => {
    await actor(ids.a);
    const a=await quote();
    const b=await rpc('create_customer_pickup_booking', bookingArgs(a.item_id,'14:00-16:00'));
    await assign(b);
    await actor(ids.a);
    await rpc('customer_cancel_before_inspection',{p_booking_id:b,p_reason:'QA customer no longer wants collection'});
    assert.equal((await one('select payout_status from buyback_payout where booking_id=$1',[b])).payout_status,'cancelled');
  });
  await test('27 only completed accepted collection is publishable; duplicate prohibited', async () => {
    await actor(ids.admin);
    product = await rpc('admin_publish_marketplace_product', publishArgs(item));
    await rejects(() => rpc('admin_publish_marketplace_product', publishArgs(item)), /already refurbished/);
  });
  await test('29 unpaid checkout cancellation restores stock', async () => {
    const co = await reserve(product);
    await rpc('marketplace_attach_stripe_session',{p_checkout_id:co,p_session_id:`cs_test_${co}`});
    await rpc('marketplace_release_checkout',{p_checkout_id:co,p_session_id:`cs_test_${co}`});
    assert.equal((await one('select product_status from marketplace_product where product_id=$1',[product])).product_status,'available');
  });
  await test('28 verified payment creates one order; invalid amount rejected; duplicate idempotent', async () => {
    checkout=await reserve(product);
    await rpc('marketplace_attach_stripe_session',{p_checkout_id:checkout,p_session_id:`cs_test_${checkout}`});
    const args={p_checkout_id:checkout,p_session_id:`cs_test_${checkout}`,p_amount_cents:80000,p_currency:'myr',p_transaction_ref:`pi_test_${checkout}`};
    await rejects(()=>rpc('marketplace_complete_checkout',{...args,p_amount_cents:1}),/does not match/);
    order=await rpc('marketplace_complete_checkout',args);
    assert.equal(await rpc('marketplace_complete_checkout',args),order);
    await rpc('marketplace_release_checkout',{p_checkout_id:checkout});
    assert.equal((await one('select product_status from marketplace_product where product_id=$1',[product])).product_status,'sold');
    assert.equal((await q('select * from payment where order_id=$1',[order])).length,1);
  });
  await test('32 cancellation rejected with reason, then shipment and return remain possible', async () => {
    await actor(ids.a);
    const r=await rpc('customer_request_return',{p_order_id:order,p_reason_code:'changed_mind',p_details:'QA cancellation requested before shipping'});
    await actor(ids.admin);
    await rejects(()=>rpc('admin_decide_return',{p_return_id:r,p_approve:false}),/reason|note/i);
    await rpc('admin_decide_return',{p_return_id:r,p_approve:false,p_note:'QA order already being prepared'});
    await rpc('admin_ship_marketplace_order',{p_order_id:order,p_courier:'QA Courier',p_tracking_no:'QA-TRACK-1234'});
    await rpc('admin_advance_marketplace_order',{p_order_id:order,p_next_status:'completed'});
    await actor(ids.a);
    assert.equal((await one('select tracking_no from orders where order_id=$1',[order])).tracking_no,'QA-TRACK-1234');
  });
  await test('31 return approval, amount guard, refund records and product archive', async () => {
    await actor(null,'postgres');
    await q("update orders set completed_at=now()-interval '8 days' where order_id=$1",[order]);
    await actor(ids.a);
    await rejects(()=>rpc('customer_request_return',{p_order_id:order,p_reason_code:'defective',p_details:'QA return outside the seven day window'}),/7 days/);
    await actor(null,'postgres');
    await q('update orders set completed_at=now() where order_id=$1',[order]);
    await actor(ids.a);
    const r=await rpc('customer_request_return',{p_order_id:order,p_reason_code:'defective',p_details:'QA device has a defect after delivery'});
    await actor(ids.admin);
    await rpc('admin_decide_return',{p_return_id:r,p_approve:true,p_note:'QA return approved'});
    await actor(null,'service_role');
    await rejects(()=>rpc('marketplace_complete_refund',{p_return_id:r,p_refund_ref:'re_qa_1',p_amount_cents:1}),/does not match/);
    await rpc('marketplace_complete_refund',{p_return_id:r,p_refund_ref:'re_qa_1',p_amount_cents:80000});
    await rpc('marketplace_complete_refund',{p_return_id:r,p_refund_ref:'re_qa_1',p_amount_cents:80000});
    assert.equal((await one('select order_status from orders where order_id=$1',[order])).order_status,'refunded');
    assert.equal((await one('select product_status from marketplace_product where product_id=$1',[product])).product_status,'archived');
  });
  await test('33 announcements, read state, deletion and disabled events', async () => {
    await actor(ids.admin);
    const notice=await rpc('admin_send_announcement',{p_subsystem:'general',p_audience:'customers',p_title:'QA notice',p_body:'QA notification test message'});
    await actor(ids.a);
    assert.ok((await q('select * from notification where announcement_id=$1',[notice.announcement_id])).length);
    await rpc('mark_notifications_read');
    assert.equal((await q('select * from notification where read_at is null')).length,0);
    await actor(ids.admin);
    await rpc('admin_delete_announcement',{p_announcement_id:notice.announcement_id});
    await rpc('admin_set_notification_setting',{p_event_key:'booking_received',p_enabled:false});
    await actor(ids.a);
    assert.equal((await q('select * from notification where announcement_id=$1',[notice.announcement_id])).length,0);
    const before=(await q("select * from notification where event_key='booking_received'")).length;
    const a=await quote();
    const b=await rpc('create_customer_pickup_booking',bookingArgs(a.item_id,'16:00-18:00'));
    assert.equal((await q("select * from notification where event_key='booking_received'")).length,before);
    await rpc('change_customer_booking',{p_booking_id:b,p_action:'cancel'});
    await actor(ids.admin);
    await rpc('admin_set_notification_setting',{p_event_key:'booking_received',p_enabled:true});
  });
  await test('31 boundary: refunded listing cannot accept another payment with the same product ID', async () => {
    // Exercise the normal admin re-list action, then a second verified payment.
    // The test expects either re-listing to be blocked or the full resale to work.
    await actor(ids.admin);
    let co;
    try {
      await rpc('admin_update_marketplace_product', {p_product_id:product,p_product_name:'QA refurbished resale',p_price:800,p_diagnostics:'QA all diagnostics passed',p_warranty_months:3,p_image_path:null,p_grade:'B',p_battery_health_pct:95,p_archive:false});
      co=await reserve(product);
      await pay(co);
    } catch(error) {
      if(error.code === '23505') throw new Error(`Re-list and checkout succeeded, but verified payment failed: ${error.message}`);
      if(!co) {
        assert.match(error.message,/sold before.*cannot be listed again/i);
        assert.equal((await one('select product_status from marketplace_product where product_id=$1',[product])).product_status,'archived');
        return {relistBlocked:error.message};
      }
      throw error;
    } finally {
      if(co) { await actor(null,'service_role'); await rpc('marketplace_release_checkout',{p_checkout_id:co}); }
      await actor(null,'postgres');
      await q("update marketplace_product set product_status='archived' where product_id=$1",[product]);
    }
  });
  await test('26 final quotation rejection cancels payout and prevents marketplace publishing', async () => {
    await actor(ids.b); const a=await quote();
    const b=await rpc('create_customer_pickup_booking',bookingArgs(a.item_id,'14:00-16:00'));
    const t=await assign(b); await startArrive(t); await inspect(t,b,ids.b);
    await actor(ids.b); await rpc('customer_respond_inspection',{p_booking_id:b,p_accept:false,p_decline_reason:'QA final price is below expectation'});
    assert.equal((await one('select payout_status from buyback_payout where booking_id=$1',[b])).payout_status,'cancelled');
    await actor(ids.admin); await rejects(()=>rpc('admin_publish_marketplace_product',publishArgs(a.item_id)),/completed|accepted|eligible|collected/i);
  });
  let transferProduct;
  await test('21 transfer payout restricted to admin, recorded and notified', async () => {
    await actor(ids.b); const a=await quote();
    const b=await rpc('create_customer_pickup_booking',bookingArgs(a.item_id,'14:00-16:00','duitnow'));
    const t=await assign(b); await startArrive(t); await inspect(t,b,ids.b);
    await actor(ids.b); await rpc('customer_respond_inspection',{p_booking_id:b,p_accept:true});
    await actor(ids.collector); await rejects(()=>rpc('admin_mark_payout_paid',{p_booking_id:b,p_reference:'QA-DUITNOW-01'}),/admin/i);
    await actor(ids.admin); await rpc('admin_mark_payout_paid',{p_booking_id:b,p_reference:'QA-DUITNOW-01'});
    transferProduct=await rpc('admin_publish_marketplace_product',publishArgs(a.item_id));
    await actor(ids.b); assert.equal((await one('select payout_status from buyback_payout where booking_id=$1',[b])).payout_status,'paid');
    assert.ok((await q("select * from notification where event_key='payout_paid'")).length);
  });
  await test('37 boundary: open Stripe checkout must block account deletion', async () => {
    await actor(ids.b);
    assert.equal(await rpc('my_account_deletion_blocker'), null, 'Fixture must have no pre-existing deletion blocker.');
    await actor(null,'service_role');
    const co=await rpc('marketplace_reserve_checkout',{p_customer_user_id:ids.b,p_items:[{product_id:transferProduct,quantity:1}],p_delivery_address:address});
    await rpc('marketplace_attach_stripe_session',{p_checkout_id:co,p_session_id:`cs_test_${co}`});
    try {
      await actor(ids.b);
      const blocker=await rpc('my_account_deletion_blocker');
      assert.match(blocker, /^A marketplace checkout is still open \(pay or cancel it\)\./);
    } finally { await actor(null,'service_role'); await rpc('marketplace_release_checkout',{p_checkout_id:co}); }
    await actor(ids.b);
    assert.equal(await rpc('my_account_deletion_blocker'), null, 'Cancelling checkout must remove the checkout-only blocker.');
  });
  await test('34/35 reports, audit rows, security overview', async () => {
    await actor(ids.admin);
    const period={p_from:new Date().toISOString().slice(0,10),p_to:tomorrow};
    const summary=await rpc('admin_report_summary',period);
    assert.ok(summary);
    const report = (include) => rpc('admin_scoped_report_summary',{...period,p_include_demo:include});
    const orders = (include) => rpc('admin_scoped_order_rows',{...period,p_include_demo:include});
    const live = await report(false), combined = await report(true);
    assert.equal(live.revenue,0);
    assert.ok(combined.revenue>live.revenue);
    assert.ok(combined.refunds_amount>0);
    assert.equal(live.refunds_count,0);
    assert.equal((await orders(false)).length,0);
    assert.ok((await orders(true)).every(row => row.payment_source==='Sandbox' && row.report_scope==='Live and Sandbox'));
    assert.ok((await orders(true)).length>0);
    for(const kind of ['bookings','orders','payouts']) assert.ok(await rpc('admin_report_rows',{...period,p_kind:kind}));
    assert.ok((await q('select * from audit_log')).length>5);
    assert.ok(await rpc('admin_security_overview'));
    return summary;
  });
  await test('35 server demo switch rejects early demo start and demo arrival', async () => {
    await actor(ids.a); const a=await quote();
    const b=await rpc('create_customer_pickup_booking',bookingArgs(a.item_id,'16:00-18:00'));
    const t=await assign(b);
    await actor(ids.admin); await rpc('admin_set_demo_mode',{p_enabled:false});
    await actor(ids.collector);
    await rejects(()=>rpc('collector_advance_pickup',{p_pickup_task_id:t,p_next_status:'en_route',p_demo:true}),/turned off/);
    await actor(ids.admin); await rpc('admin_set_demo_mode',{p_enabled:true});
    await actor(ids.collector); await rpc('collector_advance_pickup',{p_pickup_task_id:t,p_next_status:'en_route',p_demo:true});
    await actor(ids.admin); await rpc('admin_set_demo_mode',{p_enabled:false});
    await actor(ids.collector);
    await rejects(()=>rpc('collector_mark_arrival',{p_pickup_task_id:t,p_demo:true}),/turned off/);
    await actor(ids.admin); await rpc('admin_set_demo_mode',{p_enabled:true});
  });
  await test('36 deactivate and restore Customer B',async()=>{
    await actor(ids.admin); await rpc('admin_set_user_status',{p_user_id:ids.b,p_active:false});
    await actor(ids.b); assert.equal(await rpc('current_app_role'),null);
    await actor(ids.admin); await rpc('admin_set_user_status',{p_user_id:ids.b,p_active:true});
    await actor(ids.b); assert.equal(await rpc('current_app_role'),'customer');
  });
  await test('37 deletion blocked by active pickup',async()=>{
    await actor(ids.a); assert.match(await rpc('my_account_deletion_blocker'),/open pickup/);
    await rejects(()=>rpc('delete_my_account'),/open pickup/);
  });
  await test('38 deletion erases profile and tombstones fixture Auth login',async()=>{
    await actor(ids.b); assert.equal(await rpc('my_account_deletion_blocker'),null);
    assert.equal(await rpc('delete_my_account'),true);
    await actor(null,'postgres');
    const auth=await one('select * from auth.users where id=$1',[ids.b]);
    assert.equal(auth.email,`deleted+${ids.b}@deleted.invalid`);
    assert.equal(auth.encrypted_password,'');
    assert.ok((await one('select deleted_at from profiles where id=$1',[ids.b])).deleted_at);
  });
}
