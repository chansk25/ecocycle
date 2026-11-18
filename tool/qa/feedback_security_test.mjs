import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile } from 'node:fs/promises';
import { randomUUID, createHash } from 'node:crypto';
import assert from 'node:assert/strict';

// Run with D:\node.exe tool/qa/feedback_security_test.mjs.
// Disposable local PostgreSQL only: no network, files/results, or production writes.
// PGlite has one connection: claims below test sequential exclusivity, not races.
const root = new URL('../../', import.meta.url);
const db = new PGlite({ extensions: { pgcrypto } });
const q = async (sql, args = []) => (await db.query(sql, args)).rows;
const one = async (sql, args = []) => (await q(sql, args))[0];
const scalar = async (sql, args = []) => Object.values(await one(sql, args))[0];
const rpc = (name, args = {}) => scalar(
  `select public.${name}(${Object.keys(args).map((key, i) => `${key} => $${i + 1}`).join(',')})`,
  Object.values(args).map(value => value && typeof value === 'object' ? JSON.stringify(value) : value),
);
async function actor(id = null, role = id ? 'authenticated' : 'postgres') {
  assert.ok(['postgres', 'authenticated', 'service_role', 'anon'].includes(role));
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)", [id ?? '', role]);
  if (role !== 'postgres') await db.exec(`set role ${role}`);
}
// PostgreSQL aborts a transaction after any rejected statement. Savepoints let
// each expected denial prove atomicity without weakening role/RLS enforcement.
async function rejects(fn, pattern, code) {
  await db.exec('savepoint expected_denial');
  let caught;
  try { await fn(); } catch (error) { caught = error; }
  await db.exec('rollback to savepoint expected_denial; release savepoint expected_denial');
  assert.ok(caught, 'Expected the database operation to be rejected');
  assert.match(caught.message, pattern);
  if (code) assert.equal(caught.code, code);
}
const results = [];
async function test(name, fn) {
  await actor();
  await db.exec('begin');
  try {
    const detail = await fn();
    results.push({ name, status: 'PASS', detail });
    console.log('PASS', name, detail ? JSON.stringify(detail) : '');
  } catch (error) {
    results.push({ name, status: 'FAIL', message: error.message, code: error.code });
    console.error('FAIL', name, error.message, error.code ?? '');
  } finally {
    await db.exec('rollback');
    await actor();
  }
}
const ids = Object.fromEntries(['owner', 'admin', 'admin2', 'customer', 'other', 'collector',
  'inactive', 'unverified', 'deleted', 'placeholder', 'spoof'].map(name => [name, randomUUID()]));
const customers = {};
let collectorId;
const address = 'QA disposable database only, Kuala Lumpur';
async function item(user = ids.customer) {
  return scalar(`insert into public.e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id)
    values($1,'Smartphone','QA','Phone','used','128GB',(select min(reference_id) from public.appraisal_price_reference))
    returning item_id`, [customers[user]]);
}
async function booking(status = 'assigned', { user = ids.customer, started = false, certificate = true, task = true } = {}) {
  await actor();
  const itemId = await item(user);
  const bookingId = await scalar(`insert into public.booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status)
    values($1,$2,$3,(now() at time zone 'Asia/Kuala_Lumpur')::date,'09:00-11:00',$4) returning booking_id`,
  [customers[user], itemId, address, status]);
  let taskId;
  if (task) taskId = await scalar(`insert into public.pickup_task(booking_id,collector_id,task_status,started_at)
    values($1,$2,$3,case when $4::boolean then now() else null end) returning pickup_task_id`,
  [bookingId, collectorId, status === 'completed' ? 'completed' : status === 'en_route' ? 'en_route' : 'assigned', started]);
  await q(`insert into public.data_wipe_consent(booking_id,data_removal_confirmed,factory_reset_allowed,certificate_requested)
    values($1,true,true,$2)`, [bookingId, certificate]);
  return { bookingId, taskId, itemId };
}
async function notify(user = ids.customer, event = 'booking_received', dedupe = randomUUID()) {
  return scalar(`insert into public.notification(recipient_id,category,event_key,title,body,dedupe_key)
    values($1,'collection',$2,'QA subject','QA message',$3) returning notification_id`, [user, event, dedupe]);
}
const delivery = notification => one('select * from public.notification_email_delivery where notification_id=$1', [notification]);
const claim = (limit = 5) => q('select * from public.claim_notification_emails($1)', [limit]);
const finish = (row, status, extra = {}) => rpc('finish_notification_email', {
  p_delivery_id: row.delivery_id, p_claim_token: row.claim_token, p_status: status, ...extra,
});

try {
  await db.exec(await readFile(new URL('bootstrap.sql', import.meta.url), 'utf8'));
  // Reuse the complete canonical baseline list, without importing its runner,
  // which executes unrelated scenarios and writes result files on import.
  const baseline = await readFile(new URL('database_test.mjs', import.meta.url), 'utf8');
  const block = baseline.match(/const migrations = \[([\s\S]*?)\];/);
  assert.ok(block, 'database_test.mjs migration list must remain discoverable');
  const migrations = [...block[1].matchAll(/'([^']+\.sql)'/g)].map(match => match[1]);
  assert.ok(migrations.length >= 22, 'Full baseline, including appraisal_answers_fix.sql, is required');
  for (const migration of migrations) {
    await db.exec(await readFile(new URL(`supabase/${migration}`, root), 'utf8'));
  }
  console.log(`BOOTSTRAP: ${migrations.length} baseline migrations applied`);
  for (const [name, id] of Object.entries(ids)) {
    const email = name === 'owner' ? 'ecocycle081@gmail.com' : name === 'placeholder' ? 'qa@deleted.invalid' : `qa-${name}@example.invalid`;
    await q(`insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
      values($1,$2,case when $3::boolean then now() else null end,$4)`,
    [id, email, !['owner', 'unverified'].includes(name), JSON.stringify({ display_name: `QA ${name}`, role: 'admin', admin_role: 'owner' })]);
    customers[id] = await scalar('select customer_id from public.customer where user_id=$1', [id]);
  }
  await q("update public.profiles set role='admin' where id=any($1::uuid[])", [[ids.admin, ids.admin2]]);
  await q("update public.profiles set role='collector' where id=$1", [ids.collector]);
  await q("update public.profiles set status='inactive' where id=$1", [ids.inactive]);
  await q('update public.profiles set deleted_at=now() where id=$1', [ids.deleted]);
  await q("update public.collector set vehicle_no='QA1234',assigned_area='Kuala Lumpur',availability_status='available' where user_id=$1", [ids.collector]);
  collectorId = await scalar('select collector_id from public.collector where user_id=$1', [ids.collector]);

  const security = await readFile(new URL('supabase/feedback_security_20261102.sql', root), 'utf8');
  const marketplace = await readFile(new URL('supabase/marketplace_feedback_20261102.sql', root), 'utf8');
  const emailSql = await readFile(new URL('supabase/notification_email_20261102.sql', root), 'utf8');
  console.log('MIGRATION SHA256', JSON.stringify(Object.fromEntries([
    ['feedback_security_20261102.sql', security], ['marketplace_feedback_20261102.sql', marketplace],
    ['notification_email_20261102.sql', emailSql],
  ].map(([name, sql]) => [name, createHash('sha256').update(sql).digest('hex')]))));
  await db.exec(security);
  await test('owner bootstrap ignores unverified named account and signup role metadata', async () => {
    assert.equal(await scalar("select count(*)::int from public.admin where admin_role='owner'"), 0);
    for (const id of [ids.owner, ids.spoof]) assert.equal(await scalar('select role from public.profiles where id=$1', [id]), 'customer');
  });
  await q('update auth.users set email_confirmed_at=now() where id=$1', [ids.owner]);
  await db.exec(security);
  await db.exec(marketplace);
  const historical = await notify();
  await db.exec(emailSql);
  // These migrations deliberately contain BEGIN/COMMIT, so rerun outside the
  // scenario rollback wrapper and verify actual post-migration state afterward.
  await db.exec(security);
  await db.exec(marketplace);
  await db.exec(emailSql);
  await test('all three migrations rerun; verified owner unique; no historical email backfill', async () => {
    assert.deepEqual(await q("select user_id,admin_role,permission_level,status from public.admin where admin_role='owner'"),
      [{ user_id: ids.owner, admin_role: 'owner', permission_level: 'owner', status: 'active' }]);
    assert.equal(await delivery(historical), undefined);
    await rejects(() => q("update public.admin set admin_role='owner' where user_id=$1", [ids.admin]), /unique/, '23505');
    await actor(ids.owner);
    assert.equal(await rpc('is_owner_admin'), true);
    await actor(ids.admin);
    assert.equal(await rpc('is_owner_admin'), false);
  });

  await test('Project 1 section 4.2.2 retains every implemented entity attribute', async () => {
    const contract = await readFile(new URL('supabase/data_dictionary_contract.md', root), 'utf8');
    const excluded = new Set(['reward_account', 'reward_transaction', 'bin_location', 'smart_bin', 'qr_code_session', 'disposal_record', 'ai_recognition']);
    const original = contract.split('## Original baseline')[1]?.split('## Current Supabase mapping')[0];
    assert.ok(original, 'Original baseline dictionary section must exist');
    const entities = [...original.matchAll(/^\| ([a-z_]+) \| (.+) \|$/gm)].filter(([, entity]) => !excluded.has(entity));
    assert.ok(entities.length >= 10, 'Do not silently skip the original entity table');
    const userMap = { user_id: 'id', full_name: 'display_name', email: 'email', phone_no: 'phone', address: 'address', user_type: 'role', status: 'status', created_at: 'created_at' };
    let columns = 0;
    for (const [, entity, attrs] of entities) for (const attr of attrs.split(', ')) {
      const [schema, table, column] = entity === 'user' ? attr === 'password_hash' ? ['auth', 'users', 'encrypted_password'] : ['public', 'profiles', userMap[attr]] : ['public', entity, attr];
      assert.ok(await one('select 1 from information_schema.columns where table_schema=$1 and table_name=$2 and column_name=$3', [schema, table, column]), `${entity}.${attr} missing`);
      columns++;
    }
    assert.equal(await scalar("select count(*)::int from information_schema.columns where table_schema='public' and column_name in ('password_hash','encrypted_password')"), 0);
    return { entities: entities.length, columns, excluded: 'Smart Bin/Reward covered by their dedicated current-module suites' };
  });

  await test('ordinary admin cannot promote customers/collectors or modify another admin/owner', async () => {
    await actor(ids.admin);
    for (const target of [ids.customer, ids.collector]) await rejects(() => rpc('admin_set_user_role', { p_user_id: target, p_role: 'admin' }), /Only the owner/);
    for (const target of [ids.admin2, ids.owner]) {
      for (const role of ['customer', 'collector', 'admin']) await rejects(() => rpc('admin_set_user_role', { p_user_id: target, p_role: role }), /owner administrator/);
      for (const active of [true, false]) await rejects(() => rpc('admin_set_user_status', { p_user_id: target, p_active: active }), /owner administrator/);
    }
    await actor();
    assert.equal(await scalar('select role from public.profiles where id=$1', [ids.admin2]), 'admin');
  });
  await test('owner can manage other admins but cannot change/deactivate self', async () => {
    await actor(ids.owner);
    await rpc('admin_set_user_status', { p_user_id: ids.admin2, p_active: false });
    // Admin staff RLS exposes only the caller's own staff row.
    assert.equal(await one('select status from public.admin where user_id=$1', [ids.admin2]), undefined);
    await rpc('admin_set_user_status', { p_user_id: ids.admin2, p_active: true });
    await rpc('admin_set_user_role', { p_user_id: ids.admin2, p_role: 'customer' });
    await rpc('admin_set_user_role', { p_user_id: ids.customer, p_role: 'admin' });
    await rejects(() => rpc('admin_set_user_role', { p_user_id: ids.owner, p_role: 'customer' }), /own role/);
    await rejects(() => rpc('admin_set_user_status', { p_user_id: ids.owner, p_active: false }), /own account/);
    await actor();
    assert.equal(await scalar('select status from public.admin where user_id=$1', [ids.admin2]), 'inactive');
    assert.equal(await scalar('select role from public.profiles where id=$1', [ids.customer]), 'admin');
  });
  await test('profile column ACL and trigger protect roles, owner and identity on alternate writes', async () => {
    await actor(ids.admin);
    await rejects(() => q("update public.profiles set role='customer' where id=$1", [ids.owner]), /permission denied/, '42501');
    await actor(ids.customer);
    await rejects(() => q("update public.profiles set role='admin' where id=$1", [ids.customer]), /permission denied/, '42501');
    await q("update public.profiles set display_name='Editable customer' where id=$1", [ids.customer]);
    // A trusted alternate write bypasses RLS/column ACL but still carries the
    // caller UID, exercising the defense-in-depth trigger independently.
    await actor(ids.admin, 'postgres');
    await rejects(() => q("update public.profiles set role='customer' where id=$1", [ids.owner]), /owner administrator/);
    await rejects(() => q("update public.profiles set status='inactive' where id=$1", [ids.admin2]), /Only the owner/);
    await rejects(() => q('update public.profiles set id=$1 where id=$2', [randomUUID(), ids.admin]), /identity/);
    await actor(ids.owner, 'postgres');
    await rejects(() => q("update public.profiles set status='inactive' where id=$1", [ids.owner]), /owner administrator/);
  });
  await test('customer, collector, inactive admin and invalid arguments cannot manage accounts', async () => {
    for (const id of [ids.customer, ids.collector]) {
      await actor(id);
      await rejects(() => rpc('admin_set_user_status', { p_user_id: ids.other, p_active: false }), /Active admin/);
      await rejects(() => rpc('admin_set_user_role', { p_user_id: ids.other, p_role: 'collector' }), /Active admin/);
    }
    await actor(); await q("update public.profiles set status='inactive' where id=$1", [ids.admin]);
    await actor(ids.admin); await rejects(() => rpc('admin_set_user_status', { p_user_id: ids.other, p_active: false }), /Active admin/);
    await actor(ids.owner);
    await rejects(() => rpc('admin_set_user_role', { p_user_id: ids.other, p_role: null }), /Choose/);
    await rejects(() => rpc('admin_set_user_status', { p_user_id: ids.other, p_active: null }), /Choose/);
    await rejects(() => rpc('admin_set_user_status', { p_user_id: ids.deleted, p_active: true }), /Deleted accounts/);
    await rejects(() => rpc('admin_set_user_role', { p_user_id: randomUUID(), p_role: 'collector' }), /not found/);
  });
  for (const status of ['creating', 'open', 'processing']) await test(`in-flight checkout ${status} blocks deactivation and role changes`, async () => {
    if (status === 'processing') {
      // Production currently rejects this future status. Exercise the explicit
      // forward-compatible has_open_work branch in a rolled-back fixture only.
      await db.exec("alter table public.marketplace_checkout drop constraint marketplace_checkout_checkout_status_check; alter table public.marketplace_checkout add constraint marketplace_checkout_checkout_status_check check(checkout_status in ('creating','open','paid','expired','processing'))");
    }
    const id = await scalar('insert into public.marketplace_checkout(customer_id,total_amount,delivery_address,checkout_status) values($1,100,$2,$3) returning checkout_id', [customers[ids.customer], address, status]);
    await actor(ids.admin);
    await rejects(() => rpc('admin_set_user_status', { p_user_id: ids.customer, p_active: false }), /active payment checkout/);
    await rejects(() => rpc('admin_set_user_role', { p_user_id: ids.customer, p_role: 'collector' }), /active payment checkout/);
    await actor();
    assert.equal(await scalar('select status from public.profiles where id=$1', [ids.customer]), 'active');
    await q("update public.marketplace_checkout set checkout_status='expired' where checkout_id=$1", [id]);
    await actor(ids.admin); await rpc('admin_set_user_status', { p_user_id: ids.customer, p_active: false });
    return status === 'processing' ? { fixtureOnly: 'processing is not yet in the production check constraint' } : undefined;
  });

  await test('customer cancels own assigned task atomically; repeated cancellation denied', async () => {
    const { bookingId, taskId } = await booking();
    await actor(ids.customer);
    await rejects(() => rpc('customer_cancel_before_inspection', { p_booking_id: bookingId, p_reason: 'short' }), /10-500/);
    await rpc('customer_cancel_before_inspection', { p_booking_id: bookingId, p_reason: 'Customer cannot attend appointment' });
    await rejects(() => rpc('customer_cancel_before_inspection', { p_booking_id: bookingId, p_reason: 'Customer cannot attend appointment' }), /Direct cancellation/);
    await actor();
    assert.equal(await scalar('select booking_status from public.booking_appointment where booking_id=$1', [bookingId]), 'cancelled');
    assert.equal(await scalar('select task_status from public.pickup_task where pickup_task_id=$1', [taskId]), 'cancelled');
    assert.equal(await scalar("select count(*)::int from public.pickup_exception where booking_id=$1 and case_status='closed' and resolution='customer_cancelled'", [bookingId]), 1);
  });
  for (const scenario of ['en_route', 'started_assigned', 'foreign_customer', 'collector', 'pending']) await test(`direct cancellation denies ${scenario} without changing rows`, async () => {
    const status = scenario === 'en_route' ? 'en_route' : scenario === 'pending' ? 'pending' : 'assigned';
    const { bookingId, taskId } = await booking(status, { started: ['en_route', 'started_assigned'].includes(scenario) });
    const before = await one('select * from public.pickup_task where pickup_task_id=$1', [taskId]);
    await actor(scenario === 'foreign_customer' ? ids.other : scenario === 'collector' ? ids.collector : ids.customer);
    await rejects(() => rpc('customer_cancel_before_inspection', { p_booking_id: bookingId, p_reason: 'Valid cancellation reason for test' }), /Direct cancellation|Active customer/);
    await actor();
    assert.deepEqual(await one('select * from public.pickup_task where pickup_task_id=$1', [taskId]), before);
    assert.equal(await scalar('select booking_status from public.booking_appointment where booking_id=$1', [bookingId]), status);
    assert.equal(await scalar('select count(*)::int from public.pickup_exception where booking_id=$1', [bookingId]), 0);
  });
  await test('real start-journey RPC changes assigned task to en_route and closes cancellation path', async () => {
    const { bookingId, taskId } = await booking();
    await actor(ids.collector);
    await rpc('collector_advance_pickup', { p_pickup_task_id: taskId, p_next_status: 'en_route' });
    await actor(ids.customer);
    await rejects(() => rpc('customer_cancel_before_inspection', { p_booking_id: bookingId, p_reason: 'Cancellation after journey has started' }), /Direct cancellation/);
    await actor(); assert.ok(await scalar('select started_at from public.pickup_task where pickup_task_id=$1', [taskId]));
  });

  await test('bank accounts accept 6-20 digits, preserve zeros, normalize whitespace/hyphens only', async () => {
    for (const [input, expected] of [['001234', '001234'], ['0'.repeat(20), '0'.repeat(20)], [' 00-12 34\t56\n', '00123456']]) {
      assert.equal(await scalar("select private.check_payout_details('bank_transfer','QA Customer',$1,'QA Bank')", [input]), expected);
    }
    for (const input of [null, '', '12345', '1'.repeat(21), '123A56', '123.456', '123/456', '+123456', '１２３４５６', '123_456', '123\u200b456']) {
      await rejects(() => scalar("select private.check_payout_details('bank_transfer','QA Customer',$1,'QA Bank')", [input]), /6 to 20 digits/);
    }
    assert.equal(await scalar("select private.check_payout_details('duitnow','QA Customer','ab-1234',null)"), 'AB1234');
    assert.equal(await scalar("select private.check_payout_details('cash',null,null,null)"), null);
  });
  await test('bank validation flows through authenticated booking RPC and persists normalized account', async () => {
    await actor(ids.customer);
    const ref = await scalar('select min(reference_id) from public.appraisal_price_reference where active');
    const appraisal = await rpc('create_customer_appraisal_v2', { p_reference_id: ref, p_unlocked: true, p_screen_condition: 'flawless', p_body_condition: 'flawless', p_battery: 'healthy', p_biometric_ok: true, p_core_functions_ok: true, p_cameras_ok: true, p_issues: '{}' });
    const itemId = await scalar('select item_id from public.price_appraisal where appraisal_id=$1', [appraisal]);
    const tomorrow = await scalar("select to_char((now() at time zone 'Asia/Kuala_Lumpur')::date+1,'YYYY-MM-DD')");
    const args = { p_item_id: itemId, p_pickup_address: address, p_pickup_date: tomorrow, p_pickup_time: '09:00-11:00', p_pickup_lat: 3.139, p_pickup_lng: 101.6869, p_data_removal_confirmed: true, p_factory_reset_allowed: true, p_wipe_certificate_requested: true, p_payout_method: 'bank_transfer', p_payout_account_name: 'QA Customer', p_payout_bank_name: 'QA Bank', p_payout_account_ref: '001-234 5678' };
    for (const invalid of ['123.456', '123A56', '12345']) await rejects(() => rpc('create_customer_pickup_booking', { ...args, p_payout_account_ref: invalid }), /6 to 20 digits/);
    assert.equal(await scalar('select count(*)::int from public.booking_appointment'), 0);
    const booked = await rpc('create_customer_pickup_booking', args);
    assert.equal(await scalar('select account_ref from public.buyback_payout where booking_id=$1', [booked]), '0012345678');
  });

  for (const status of ['assigned', 'en_route']) await test(`wipe start and certificate require completed booking (${status})`, async () => {
    const { bookingId } = await booking(status);
    await actor(ids.admin);
    await rejects(() => rpc('admin_start_data_wipe', { p_booking_id: bookingId }), /complete the collection/);
    await rejects(() => rpc('admin_issue_wipe_certificate', { p_booking_id: bookingId }), /completed collection/);
    assert.equal(await scalar('select certified_at from public.data_wipe_consent where booking_id=$1', [bookingId]), null);
  });
  await test('wipe certificate requires request and start; customer/collector cannot certify', async () => {
    const { bookingId } = await booking('completed', { certificate: false });
    await actor(ids.admin);
    await rejects(() => rpc('admin_start_data_wipe', { p_booking_id: bookingId }), /requested certificate/);
    await rejects(() => rpc('admin_issue_wipe_certificate', { p_booking_id: bookingId }), /request a certificate/);
    await actor(); await q('update public.data_wipe_consent set certificate_requested=true where booking_id=$1', [bookingId]);
    await actor(ids.admin);
    await rejects(() => rpc('admin_issue_wipe_certificate', { p_booking_id: bookingId }), /Start the data wipe/);
    for (const id of [ids.customer, ids.collector]) {
      await actor(id);
      await rejects(() => rpc('admin_start_data_wipe', { p_booking_id: bookingId }), /Active admin/);
      await rejects(() => rpc('admin_issue_wipe_certificate', { p_booking_id: bookingId }), /Active admin/);
    }
  });
  await test('wipe start/certification idempotent; timestamps, actor, notices and queue preserve one event', async () => {
    const { bookingId } = await booking('completed');
    await actor(ids.admin); await rpc('admin_start_data_wipe', { p_booking_id: bookingId });
    const started = await one('select * from public.data_wipe_consent where booking_id=$1', [bookingId]);
    assert.ok(started.wipe_started_at); assert.equal(started.wipe_started_by, ids.admin); assert.equal(started.certified_at, null);
    await actor(ids.owner); await rpc('admin_start_data_wipe', { p_booking_id: bookingId });
    assert.deepEqual(await one('select * from public.data_wipe_consent where booking_id=$1', [bookingId]), started);
    await rpc('admin_issue_wipe_certificate', { p_booking_id: bookingId });
    const certified = await one('select * from public.data_wipe_consent where booking_id=$1', [bookingId]);
    assert.ok(certified.wipe_completed_at); assert.ok(certified.certified_at); assert.equal(certified.certified_by, ids.owner);
    await actor(ids.admin); await rpc('admin_issue_wipe_certificate', { p_booking_id: bookingId });
    await rpc('admin_start_data_wipe', { p_booking_id: bookingId });
    assert.deepEqual(await one('select * from public.data_wipe_consent where booking_id=$1', [bookingId]), certified);
    const job = (await rpc('home_collection_jobs')).find(row => row.booking_id === bookingId);
    assert.ok(job.wipe_started_at && job.wipe_completed_at && job.wipe_certified_at);
    await actor();
    assert.deepEqual(await q("select event_key,count(*)::int n from public.notification where related_id=$1 and event_key in ('wipe_started','wipe_certificate') group by event_key order by event_key", [bookingId]), [{ event_key: 'wipe_certificate', n: 1 }, { event_key: 'wipe_started', n: 1 }]);
    assert.equal(await scalar("select count(*)::int from public.notification_email_delivery d join public.notification n using(notification_id) where n.related_id=$1 and n.event_key in ('wipe_started','wipe_certificate')", [bookingId]), 2);
  });
  await test('RLS hides other customers bookings, consent, payout and notifications; no direct consent write', async () => {
    const { bookingId } = await booking('completed');
    await q("insert into public.buyback_payout(booking_id,customer_id,payout_method,account_name,account_ref,bank_name) values($1,$2,'bank_transfer','QA Customer','0012345678','QA Bank')", [bookingId, customers[ids.customer]]);
    await notify();
    await actor(ids.other);
    for (const table of ['booking_appointment', 'data_wipe_consent', 'buyback_payout', 'notification']) assert.equal(await scalar(`select count(*)::int from public.${table}`), 0, table);
    await actor(ids.customer);
    assert.equal(await scalar('select count(*)::int from public.data_wipe_consent where booking_id=$1', [bookingId]), 1);
    assert.equal(await scalar('select account_ref from public.buyback_payout where booking_id=$1', [bookingId]), '0012345678');
    await rejects(() => q('update public.data_wipe_consent set certified_at=now(),certified_by=$1 where booking_id=$2', [ids.customer, bookingId]), /permission denied/, '42501');
  });

  await test('queue accepts verified active customers only; auth email is authoritative', async () => {
    await q("update public.profiles set email='untrusted-mirror@example.invalid' where id=$1", [ids.customer]);
    const accepted = await notify();
    assert.equal((await delivery(accepted)).recipient_email, 'qa-customer@example.invalid');
    for (const key of ['admin', 'owner', 'collector', 'inactive', 'unverified', 'deleted', 'placeholder']) assert.equal(await delivery(await notify(ids[key])), undefined, key);
  });
  await test('deduped notification produces one delivery; duplicate delivery insert rejected', async () => {
    const args = [ids.customer, 'booking_received', 'QA subject', 'QA body', 'same-notice'];
    for (let i = 0; i < 2; i++) await q('select private.notify($1,$2,$3,$4,null,null,$5)', args);
    const id = await scalar("select notification_id from public.notification where dedupe_key='same-notice'");
    const row = await delivery(id);
    assert.ok(row);
    await rejects(() => q('insert into public.notification_email_delivery(notification_id,recipient_id,recipient_email) values($1,$2,$3)', [id, ids.customer, row.recipient_email]), /unique/, '23505');
    assert.equal(await scalar('select count(*)::int from public.notification_email_delivery'), 1);
  });
  await test('owner email test is authorized, rate limited and deliverable', async () => {
    for (const id of [ids.admin, ids.customer, ids.collector]) {
      await actor(id); await rejects(() => rpc('owner_queue_email_test'), /Owner administrator/);
    }
    await actor(ids.owner); const id = await rpc('owner_queue_email_test');
    await rejects(() => rpc('owner_queue_email_test'), /Wait one minute/);
    assert.equal((await delivery(id)).recipient_email, 'ecocycle081@gmail.com');
    await actor(null, 'service_role'); const rows = await claim();
    assert.equal(rows.length, 1); assert.equal(rows[0].event_key, 'email_test');
  });
  for (const change of ['inactive', 'unverified', 'deleted', 'disabled', 'collector', 'admin']) await test(`claim skips queued recipient/event made ${change}`, async () => {
    const id = await notify();
    if (change === 'inactive') await q("update public.profiles set status='inactive' where id=$1", [ids.customer]);
    if (change === 'unverified') await q('update auth.users set email_confirmed_at=null where id=$1', [ids.customer]);
    if (change === 'deleted') await q('update public.profiles set deleted_at=now() where id=$1', [ids.customer]);
    if (change === 'disabled') await q("update public.notification_setting set enabled=false where event_key='booking_received'");
    if (['collector', 'admin'].includes(change)) await q('update public.profiles set role=$1::public.app_role where id=$2', [change, ids.customer]);
    await actor(null, 'service_role'); assert.deepEqual(await claim(), []);
    const row = await delivery(id); assert.equal(row.delivery_status, 'skipped'); assert.equal(row.attempt_count, 0);
  });
  await test('disabled notification never queues through production notify helper', async () => {
    await q("update public.notification_setting set enabled=false where event_key='booking_received'");
    await q("select private.notify($1,'booking_received','QA subject','QA message',null,null,'disabled')", [ids.customer]);
    assert.equal(await scalar("select count(*)::int from public.notification where dedupe_key='disabled'"), 0);
    assert.equal(await scalar('select count(*)::int from public.notification_email_delivery'), 0);
  });
  await test('claims refresh verified email, issue unique tokens and exclude already claimed deliveries', async () => {
    for (let i = 0; i < 7; i++) await notify();
    await q("update auth.users set email='new-verified@example.invalid' where id=$1", [ids.customer]);
    await actor(null, 'service_role');
    const first = await claim(100), second = await claim(100), third = await claim();
    assert.equal(first.length, 5); assert.equal(second.length, 2); assert.deepEqual(third, []);
    const all = [...first, ...second];
    assert.equal(new Set(all.map(row => row.delivery_id)).size, 7);
    assert.equal(new Set(all.map(row => row.claim_token)).size, 7);
    for (const row of all) { assert.ok(row.claim_token); assert.equal(row.to_email, 'new-verified@example.invalid'); assert.equal(row.subject, 'QA subject'); }
    assert.equal(await scalar("select count(*)::int from public.notification_email_delivery where delivery_status='sending' and attempt_count=1"), 7);
  });
  await test('notification.related_id UUID matches the claim RPC contract and survives non-null payload', async () => {
    assert.equal(await scalar("select udt_name from information_schema.columns where table_schema='public' and table_name='notification' and column_name='related_id'"), 'uuid');
    const id = await notify();
    const related = randomUUID();
    await q("update public.notification set related_type='booking',related_id=$1 where notification_id=$2", [related, id]);
    await actor(null, 'service_role');
    const [row] = await claim();
    assert.deepEqual(Object.keys(row).sort(), ['delivery_id','claim_token','to_email','subject','message','event_key','related_type','related_id','recipient_id'].sort());
    assert.equal(row.related_id, related); assert.equal(row.related_type, 'booking'); assert.equal(row.recipient_id, ids.customer);
    await finish(row, 'sent', { p_message_id: 'qa-contract-message' });
    assert.equal((await delivery(id)).delivery_status, 'sent');
    return { sourceType: 'uuid', claimType: 'uuid', payloadFields: 9 };
  });
  await test('only service role claims/finishes; customers cannot inspect or mutate queue', async () => {
    const id = await notify(); const row = await delivery(id);
    for (const key of ['customer', 'other', 'collector', 'admin']) {
      await actor(ids[key]);
      await rejects(() => claim(), /permission denied/, '42501');
      await rejects(() => finish({ ...row, claim_token: randomUUID() }, 'sent'), /permission denied/, '42501');
      assert.equal(await scalar('select count(*)::int from public.notification_email_delivery'), key === 'admin' ? 1 : 0);
      await rejects(() => q("update public.notification_email_delivery set delivery_status='sent'"), /permission denied/, '42501');
    }
    await actor(null, 'anon'); await rejects(() => claim(), /permission denied/, '42501');
    await rejects(() => q('select * from public.notification_email_delivery'), /permission denied/, '42501');
    await actor(null, 'postgres'); await rejects(() => claim(), /Server only/);
  });
  await test('wrong/missing/cross-delivery token rejected; successful finish cannot be replayed', async () => {
    await notify(); await notify(); await actor(null, 'service_role');
    const [a, b] = await claim();
    for (const token of [randomUUID(), null, b.claim_token]) await rejects(() => finish(a, 'sent', { p_claim_token: token }), /claim expired|already completed/);
    assert.equal(await scalar('select delivery_status from public.notification_email_delivery where delivery_id=$1', [a.delivery_id]), 'sending');
    await rejects(() => finish(a, 'pending'), /Invalid delivery result/);
    await finish(a, 'sent', { p_message_id: 'provider-message-123' });
    await rejects(() => finish(a, 'sent'), /claim expired|already completed/);
    const sent = await one('select * from public.notification_email_delivery where delivery_id=$1', [a.delivery_id]);
    assert.equal(sent.delivery_status, 'sent'); assert.ok(sent.sent_at); assert.equal(sent.provider_message_id, 'provider-message-123');
  });
  await test('failed deliveries back off, rotate claim token, stop at five attempts', async () => {
    const id = await notify(); let oldToken;
    for (let attempt = 1; attempt <= 5; attempt++) {
      await actor(null, 'service_role'); const [row] = await claim(); assert.ok(row);
      assert.notEqual(row.claim_token, oldToken);
      if (oldToken) await rejects(() => finish(row, 'sent', { p_claim_token: oldToken }), /claim expired|already completed/);
      oldToken = row.claim_token;
      await finish(row, 'failed', { p_error: 'x'.repeat(400) });
      const current = await delivery(id);
      assert.equal(current.attempt_count, attempt); assert.equal(current.last_error.length, 300);
      assert.equal(await scalar('select extract(epoch from next_attempt_at-now())::int from public.notification_email_delivery where notification_id=$1', [id]), 2 ** attempt * 60);
      assert.deepEqual(await claim(), []);
      await actor(); await q("update public.notification_email_delivery set next_attempt_at=now()-interval '1 second' where notification_id=$1", [id]);
    }
    await actor(null, 'service_role'); assert.deepEqual(await claim(), []);
    assert.equal((await delivery(id)).attempt_count, 5);
    await actor(ids.admin); await rpc('admin_retry_notification_email', { p_delivery_id: (await delivery(id)).delivery_id });
    await actor(null, 'service_role'); const [retry] = await claim(); assert.ok(retry); assert.equal((await delivery(id)).attempt_count, 1);
  });
  await test('SMTP-uncertain finish is never auto-retried; explicit admin confirmation required', async () => {
    const id = await notify(); await actor(null, 'service_role'); const [row] = await claim();
    await finish(row, 'delivery_unknown', { p_error: 'SMTP timeout after sending message' });
    assert.deepEqual(await claim(), []);
    await actor(ids.customer); await rejects(() => rpc('admin_retry_notification_email', { p_delivery_id: row.delivery_id, p_confirm_unknown: true }), /Active admin/);
    await actor(ids.admin);
    for (const confirm of [false, null]) await rejects(() => rpc('admin_retry_notification_email', { p_delivery_id: row.delivery_id, p_confirm_unknown: confirm }), /sender mailbox/);
    await rpc('admin_retry_notification_email', { p_delivery_id: row.delivery_id, p_confirm_unknown: true });
    const reset = await delivery(id); assert.equal(reset.delivery_status, 'pending'); assert.equal(reset.attempt_count, 0); assert.equal(reset.claim_token, null);
    await actor(null, 'service_role'); const [retried] = await claim(); assert.notEqual(retried.claim_token, row.claim_token);
    await rejects(() => finish(row, 'sent'), /claim expired|already completed/);
  });
  await test('stale sending lease becomes delivery_unknown; old worker cannot finish or auto-send again', async () => {
    const id = await notify(); await actor(null, 'service_role'); const [row] = await claim();
    await actor(); await q("update public.notification_email_delivery set claimed_at=now()-interval '6 minutes' where notification_id=$1", [id]);
    await actor(null, 'service_role'); assert.deepEqual(await claim(), []);
    assert.equal((await delivery(id)).delivery_status, 'delivery_unknown');
    await rejects(() => finish(row, 'sent'), /claim expired|already completed/);
  });
  await test('sent, skipped, pending and missing deliveries cannot be manually retried', async () => {
    for (const status of ['sent', 'skipped', 'pending']) {
      await actor(); const id = await notify(); const row = await delivery(id);
      await q('update public.notification_email_delivery set delivery_status=$1 where notification_id=$2', [status, id]);
      await actor(ids.admin); await rejects(() => rpc('admin_retry_notification_email', { p_delivery_id: row.delivery_id, p_confirm_unknown: true }), /Only failed or uncertain/);
    }
    await rejects(() => rpc('admin_retry_notification_email', { p_delivery_id: randomUUID() }), /not found/);
  });
} catch (error) {
  results.push({ name: 'bootstrap/migrations', status: 'FAIL', message: error.message, code: error.code });
  console.error('FATAL', error.message, error.code ?? '', error.where ?? '');
} finally {
  await db.close();
}
const passed = results.filter(result => result.status === 'PASS').length;
const failed = results.length - passed;
console.log(`RESULT: ${passed} passed; ${failed} failed. PGlite single connection; no SMTP/GoTrue/cloud/concurrent-session execution.`);
process.exitCode = failed ? 1 : 0;
