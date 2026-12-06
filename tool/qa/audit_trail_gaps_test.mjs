import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

// Local disposable database only. No Supabase network connection.
const root = new URL('../../', import.meta.url);
const db = new PGlite({ extensions: { pgcrypto } });
const q = async (sql, args = []) => (await db.query(sql, args)).rows;
const one = async (sql, args = []) => (await q(sql, args))[0];
const scalar = async (sql, args = []) => Object.values(await one(sql, args))[0];
const rpc = (name, args = {}) => scalar(
  `select public.${name}(${Object.keys(args).map((k, i) => `${k} => $${i + 1}`).join(',')})`,
  Object.values(args));
async function actor(id = null, role = 'postgres') {
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)", [id ?? '', role]);
  if (role !== 'postgres') await db.exec(`set role ${role}`);
}
/** Audit entries written since [mark], oldest first. */
async function since(mark) {
  await actor();
  return q('select action,target_type,target_id,summary,details,actor_id,actor_role from audit_log where audit_id>$1 order by audit_id', [mark]);
}
const mark = async () => { await actor(); return Number(await scalar('select coalesce(max(audit_id),0) from audit_log')); };
let count = 0;
async function test(name, fn) { await fn(); count++; console.log('PASS', name); }

const admin = randomUUID(), customerUser = randomUUID(), collectorUser = randomUUID();
const file = await readFile(new URL('supabase/audit_trail_gaps_20261206.sql', root), 'utf8');
try {
  await db.exec(await readFile(new URL('bootstrap.sql', import.meta.url), 'utf8'));
  const baseline = await readFile(new URL('database_test.mjs', import.meta.url), 'utf8');
  const names = [...baseline.split('const migrations = [')[1].split('];')[0].matchAll(/'([^']+\.sql)'/g)].map(m => m[1]);
  for (const name of [...names, 'feedback_security_20261102.sql', 'marketplace_feedback_20261102.sql', 'marketplace_relist_20261105.sql']) {
    await db.exec(await readFile(new URL(`supabase/${name}`, root), 'utf8'));
  }
  await db.exec(file);
  await db.exec(file);
  console.log('PASS migration is rerunnable'); count++;

  for (const [name, id] of [['admin', admin], ['customer', customerUser], ['collector', collectorUser]]) {
    await q('insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values($1,$2,now(),$3)',
      [id, `${name}@qa.invalid`, JSON.stringify({ display_name: name })]);
  }
  await q("update profiles set role='admin' where id=$1", [admin]);
  await q("update profiles set role='collector' where id=$1", [collectorUser]);
  const customer = await scalar('select customer_id from customer where user_id=$1', [customerUser]);
  const collector = await scalar('select collector_id from collector where user_id=$1', [collectorUser]);
  const adminId = await scalar('select admin_id from admin where user_id=$1', [admin]);
  const newItem = () => scalar(
    "insert into e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id) values($1,'Smartphone','QA','Phone','used','128GB',(select min(reference_id) from appraisal_price_reference)) returning item_id",
    [customer]);
  const ref = id => `BK-${id.slice(0, 8).toUpperCase()}`;
  /** Inserts a booking as the signed-in customer would through the RPC. */
  let day = 2;
  async function book(status = 'pending') {
    const item = await newItem();
    day++; // one booking per day keeps clear of the slot capacity rule
    await actor();
    await q("select set_config('request.jwt.claim.sub',$1,false)", [customerUser]);
    return scalar(
      "insert into booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status) values($1,$2,'QA test address',current_date+$4::int,'09:00-11:00',$3) returning booking_id",
      [customer, item, status, day]);
  }
  /** Runs [sql] as the table owner with [user] as the signed-in person. */
  async function as(user, sql, args = []) {
    await actor();
    await q("select set_config('request.jwt.claim.sub',$1,false)", [user ?? '']);
    return q(sql, args);
  }

  await test('a new booking is recorded with its reference and visit', async () => {
    const start = await mark();
    const booking = await book();
    const rows = await since(start);
    assert.equal(rows.length, 1);
    assert.equal(rows[0].action, 'booking.created');
    assert.equal(rows[0].target_type, 'booking');
    assert.equal(rows[0].target_id, booking);
    assert.match(rows[0].summary, new RegExp(`^${ref(booking)}: pickup booked for \\d{1,2} \\w{3}, 09:00 - 11:00$`));
    assert.equal(rows[0].actor_id, customerUser);
    assert.equal(rows[0].actor_role, 'customer');
  });

  await test('a customer cancellation is recorded once; an admin one is not doubled', async () => {
    const mine = await book('confirmed');
    let start = await mark();
    await as(customerUser, "update booking_appointment set booking_status='cancelled' where booking_id=$1", [mine]);
    let rows = await since(start);
    assert.deepEqual(rows.map(r => r.action), ['booking.cancelled']);
    assert.equal(rows[0].summary, `${ref(mine)}: confirmed to cancelled`);
    assert.equal(rows[0].actor_role, 'customer');

    const theirs = await book('pending');
    start = await mark();
    await as(admin, "update booking_appointment set booking_status='cancelled' where booking_id=$1", [theirs]);
    rows = await since(start);
    // audit_booking_change (admin_operations_setup.sql) writes this one.
    assert.deepEqual(rows.map(r => r.action), ['booking.cancelled']);
    assert.equal(rows[0].actor_role, 'admin');
  });

  await test('a reschedule records the old and the new visit, and nothing else', async () => {
    const booking = await book('confirmed');
    const start = await mark();
    await as(customerUser, "update booking_appointment set pickup_date=pickup_date+60,pickup_time='14:00-16:00',booking_status='pending' where booking_id=$1", [booking]);
    const rows = await since(start);
    assert.deepEqual(rows.map(r => r.action), ['booking.rescheduled']);
    assert.match(rows[0].summary, /: pickup moved from .+09:00 - 11:00 to .+14:00 - 16:00$/);
    assert.equal(rows[0].details.to.pickup_time, '14:00-16:00');
    // An update that changes neither field writes nothing.
    const quiet = await mark();
    await as(customerUser, "update booking_appointment set booking_status='pending' where booking_id=$1", [booking]);
    assert.equal((await since(quiet)).length, 0);
  });

  async function offer(price) {
    const booking = await book('awaiting_customer');
    await actor();
    const task = await scalar("insert into pickup_task(booking_id,collector_id,task_status) values($1,$2,'awaiting_customer') returning pickup_task_id", [booking, collector]);
    await q("insert into pickup_inspection(pickup_task_id,booking_id,condition_answers,inspection_report,proposed_price,proof_image_url) values($1,$2,'{}','Checked at the door, works as described.',$3,'qa/proof.jpg')", [task, booking, price]);
    return { booking, task };
  }

  await test('accepting the offer is recorded with the amount', async () => {
    const { booking, task } = await offer(1091);
    const start = await mark();
    await as(customerUser, "update pickup_inspection set offer_status='accepted',responded_at=now() where pickup_task_id=$1", [task]);
    const rows = (await since(start)).filter(r => r.action.startsWith('inspection.offer_'));
    assert.equal(rows.length, 1);
    assert.equal(rows[0].action, 'inspection.offer_accepted');
    assert.equal(rows[0].summary, `${ref(booking)}: offer of RM 1,091.00 accepted`);
    assert.equal(rows[0].target_id, booking);
    assert.equal(rows[0].actor_role, 'customer');
  });

  await test('declining keeps the reason and does not add a second cancellation entry', async () => {
    const { booking, task } = await offer(250);
    const start = await mark();
    await as(customerUser, "update pickup_inspection set offer_status='declined',decline_reason='The offer is lower than expected',responded_at=now() where pickup_task_id=$1", [task]);
    await as(customerUser, "update booking_appointment set booking_status='cancelled' where booking_id=$1", [booking]);
    const rows = (await since(start)).filter(r => r.target_id === booking);
    assert.deepEqual(rows.map(r => r.action), ['inspection.offer_declined']);
    assert.equal(rows[0].summary, `${ref(booking)}: offer of RM 250.00 declined`);
    assert.equal(rows[0].details.reason, 'The offer is lower than expected');
  });

  let product;
  await test('a first listing is recorded with name, price and grade', async () => {
    const item = await newItem();
    await actor();
    const refurb = await scalar("insert into refurbishment_record(item_id,admin_id,condition_before,condition_after,repair_note,refurbishment_cost,refurbishment_status) values($1,$2,'used','tested','tested',10,'listed') returning refurbishment_id", [item, adminId]);
    const start = await mark();
    product = (await as(admin, "insert into marketplace_product(item_id,refurbishment_id,product_name,price,category,brand,model,capacity,grade,diagnostics,warranty_months) values($1,$2,'QA Phone 128GB',1499,'Smartphone','QA','Phone','128GB','B','All diagnostic checks passed',3) returning product_id", [item, refurb]))[0].product_id;
    const rows = await since(start);
    assert.deepEqual(rows.map(r => r.action), ['marketplace.listed']);
    assert.equal(rows[0].target_type, 'product');
    assert.equal(rows[0].target_id, product);
    assert.equal(rows[0].summary, 'QA Phone 128GB: listed at RM 1,499.00, grade B');
    assert.equal(rows[0].actor_role, 'admin');
  });

  await test('price edit, archive and restore are recorded; a sale is not', async () => {
    let start = await mark();
    await as(admin, 'update marketplace_product set price=1399 where product_id=$1', [product]);
    let rows = await since(start);
    assert.deepEqual(rows.map(r => r.action), ['marketplace.price_changed']);
    assert.equal(rows[0].summary, 'QA Phone 128GB: price RM 1,499.00 to RM 1,399.00');

    start = await mark();
    await as(admin, "update marketplace_product set product_status='archived' where product_id=$1", [product]);
    await as(admin, "update marketplace_product set product_status='available' where product_id=$1", [product]);
    rows = await since(start);
    assert.deepEqual(rows.map(r => r.action), ['marketplace.archived', 'marketplace.restored']);

    // Checkout changes the status without an administrator signed in.
    start = await mark();
    await as(customerUser, "update marketplace_product set product_status='reserved' where product_id=$1", [product]);
    await as(null, "update marketplace_product set product_status='sold',stock_quantity=0 where product_id=$1", [product]);
    assert.equal((await since(start)).length, 0);
  });

  await test('a relist keeps its own single entry', async () => {
    await as(null, "update marketplace_product set product_status='archived',stock_quantity=1 where product_id=$1", [product]);
    const p = await one('select * from marketplace_product where product_id=$1', [product]);
    const start = await mark();
    await actor(admin, 'authenticated');
    await rpc('admin_publish_marketplace_product', {
      p_item_id: p.item_id, p_condition_after: 'Reviewed condition after return',
      p_repair_note: 'Repair and diagnostic checks completed', p_refurbishment_cost: 10,
      p_product_name: 'QA Phone 128GB', p_price: 1299, p_grade: 'B', p_battery_health_pct: 90,
      p_diagnostics: 'All diagnostic checks passed', p_warranty_months: 3, p_image_path: null,
    });
    const rows = await since(start);
    assert.deepEqual(rows.map(r => r.action), ['marketplace.relisted']);
  });

  await test('a paid order is recorded against the customer who bought it', async () => {
    const paid = await readFile(new URL('supabase/audit_order_paid_20261206.sql', root), 'utf8');
    await actor();
    await db.exec(paid);
    await db.exec(paid);
    const address = '1 QA Street, 85000 Segamat, Johor';
    const checkout = await scalar("insert into marketplace_checkout(customer_id,total_amount,delivery_address,checkout_status) values($1,1299,$2,'paid') returning checkout_id", [customer, address]);
    const order = await scalar('insert into orders(customer_id,total_amount,delivery_address,checkout_id) values($1,1299,$2,$3) returning order_id', [customer, address, checkout]);
    // The payment provider's webhook saves the payment with nobody signed in.
    let start = await mark();
    await as(null, "insert into payment(order_id,payment_method,amount,payment_status,paid_at,transaction_ref) values($1,'stripe_checkout',1299,'paid',now(),'pi_qa_paid_1')", [order]);
    const rows = await since(start);
    assert.deepEqual(rows.map(r => r.action), ['order.paid']);
    assert.equal(rows[0].target_type, 'order');
    assert.equal(rows[0].target_id, order);
    assert.equal(rows[0].summary, `ORD-${order.slice(0, 8).toUpperCase()}: RM 1,299.00 paid by Stripe checkout`);
    assert.equal(rows[0].actor_id, customerUser);
    assert.equal(rows[0].actor_role, 'customer');
    assert.deepEqual(rows[0].details, { amount: 1299, payment_method: 'stripe_checkout' });
    // A later refund is written by its own function, not by this trigger.
    start = await mark();
    await as(null, "update payment set payment_status='refunded' where order_id=$1", [order]);
    assert.equal((await since(start)).filter(r => r.action === 'order.paid').length, 0);
  });

  /** Writes one entry the way the existing RPCs do and returns its summary. */
  async function written(user, action, type, id, summary, details = {}) {
    const start = await mark();
    await as(user, 'select private.audit($1,$2,$3,$4,$5::jsonb)', [action, type, id, summary, JSON.stringify(details)]);
    const rows = await since(start);
    assert.equal(rows.length, 1, `${action} was not recorded`);
    return rows[0].summary;
  }

  await test('existing booking entries are saved as "reference: what happened"', async () => {
    const booking = await book('completed'), bk = ref(booking);
    const say = (action, summary, details) => written(customerUser, action, 'booking', booking, summary, details);
    assert.equal(await say('payout.received', 'Customer confirmed receipt.'), `${bk}: customer confirmed receipt`);
    assert.equal(await say('payout.auto_received', '72-hour automatic confirmation.'), `${bk}: receipt confirmed automatically after 72 hours`);
    assert.equal(await say('wipe.started', 'Data wipe started at the facility.'), `${bk}: data wipe started`);
    assert.equal(await say('inspection.price_submitted', 'Inspected offer sent to customer', { proposed_price: 1091 }), `${bk}: offer of RM 1,091.00 sent to customer`);
    assert.equal(await say('inspection.price_submitted', 'Manual price awaiting administrator approval', { proposed_price: 300 }), `${bk}: manual price of RM 300.00 awaiting administrator approval`);
    assert.equal(await say('pickup.assigned', `${bk} assigned to iKUN`), `${bk}: assigned to iKUN`);
    // A typed note keeps its words and gains the reference.
    assert.equal(await say('payout.issue_reported', 'Amount was RM 20 short'), `${bk}: payment issue reported: Amount was RM 20 short`);
    // Entries already in the form are left alone.
    assert.equal(await say('booking.confirmed', `${bk}: pending to confirmed`), `${bk}: pending to confirmed`);
  });

  await test('order, listing and collector entries follow the same rule', async () => {
    const order = randomUUID(), ord = `ORD-${order.slice(0, 8).toUpperCase()}`;
    assert.equal(await written(customerUser, 'order.customer_received', 'order', order, 'Customer confirmed receipt.'), `${ord}: customer confirmed receipt`);
    assert.equal(await written(admin, 'order.cancel_requested', 'order', order, 'Admin cancellation: Out of stock'), `${ord}: cancelled by administrator: Out of stock`);
    // A missing note used to lose the whole entry (summary is NOT NULL).
    assert.equal(await written(admin, 'order.parcel_missing', 'order', order, null), `${ord}: parcel reported missing`);
    assert.equal(await written(admin, 'return.inspected', 'order', order, 'Screen is intact', { passed: true }), `${ord}: return inspection passed: Screen is intact`);
    assert.equal(await written(admin, 'collector.invited', 'user', collectorUser, `Invited by administrator ${admin}`), 'collector: invited by admin');
    assert.equal(await written(collectorUser, 'collector.activated', 'user', collectorUser, 'Collector activated their staff account.'), 'collector: activated their staff account');
    assert.equal(await written(admin, 'marketplace.relisted', 'product', product, 'Existing listing and refurbishment details reviewed for resale.'), 'QA Phone 128GB: relisted at RM 1,299.00');
    // Other areas are not rewritten.
    assert.equal(await written(admin, 'setting.demo_mode', 'setting', 'demo_mode', 'Demo mode on.'), 'Demo mode on.');
  });

  await test('the optional backfill rewrites old wording only', async () => {
    const booking = await book('completed'), bk = ref(booking);
    await actor();
    await db.exec('alter table audit_log disable trigger audit_summary_style');
    const old = await scalar("insert into audit_log(actor_id,actor_role,action,target_type,target_id,summary,details) values($1,'customer','payout.received','booking',$2,'Customer confirmed receipt.','{\"k\":1}') returning audit_id", [customerUser, booking]);
    await db.exec('alter table audit_log enable trigger audit_summary_style');
    const before = await one('select * from audit_log where audit_id=$1', [old]);
    const backfill = await readFile(new URL('supabase/audit_wording_backfill_20261206.sql', root), 'utf8');
    await db.exec(backfill);
    await db.exec(backfill);
    const after = await one('select * from audit_log where audit_id=$1', [old]);
    assert.equal(after.summary, `${bk}: customer confirmed receipt`);
    for (const key of ['actor_id', 'actor_role', 'action', 'target_type', 'target_id']) assert.equal(after[key], before[key]);
    assert.deepEqual(after.details, before.details);
    assert.equal(String(after.created_at), String(before.created_at));
  });

  console.log(`${count} audit trail checks passed`);
} finally {
  await db.close();
}
