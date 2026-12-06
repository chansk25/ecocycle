import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

// Local disposable database only. No Supabase/Stripe network connection.
const root = new URL('../../', import.meta.url);
const db = new PGlite({ extensions: { pgcrypto } });
const q = async (sql, args = []) => (await db.query(sql, args)).rows;
const one = async (sql, args = []) => (await q(sql, args))[0];
const scalar = async (sql, args = []) => Object.values(await one(sql, args))[0];
const rpc = (name, args = {}) => scalar(
  `select public.${name}(${Object.keys(args).map((k, i) => `${k} => $${i + 1}`).join(',')})`,
  Object.values(args).map(v => v && typeof v === 'object' ? JSON.stringify(v) : v));
async function actor(id = null, role = 'postgres') {
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)", [id ?? '', role]);
  if (role !== 'postgres') await db.exec(`set role ${role}`);
}
let count = 0;
async function test(name, fn) { await fn(); count++; console.log('PASS', name); }

const admin = randomUUID(), seller = randomUUID(), buyer = randomUUID(), other = randomUUID(), collectorUser = randomUUID();
const file = await readFile(new URL('supabase/refurbishment_visibility_20261206.sql', root), 'utf8');
const today = () => scalar("select (now() at time zone 'Asia/Kuala_Lumpur')::date::text");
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

  for (const [name, id] of [['admin', admin], ['seller', seller], ['buyer', buyer], ['other', other], ['collector', collectorUser]]) {
    await q('insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values($1,$2,now(),$3)',
      [id, `${name}@qa.invalid`, JSON.stringify({ display_name: name })]);
  }
  await q("update profiles set role='admin' where id=$1", [admin]);
  await q("update profiles set role='collector' where id=$1", [collectorUser]);
  const sellerId = await scalar('select customer_id from customer where user_id=$1', [seller]);
  const adminId = await scalar('select admin_id from admin where user_id=$1', [admin]);
  const collector = await scalar('select collector_id from collector where user_id=$1', [collectorUser]);

  // A device bought for RM 500 at the door, refurbished for RM 80, listed at RM 900.
  const item = await scalar("insert into e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id) values($1,'Smartphone','QA','Phone','used','128GB',(select min(reference_id) from appraisal_price_reference)) returning item_id", [sellerId]);
  const booking = await scalar("insert into booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status) values($1,$2,'QA test address',current_date,'09:00-11:00','completed') returning booking_id", [sellerId, item]);
  const task = await scalar("insert into pickup_task(booking_id,collector_id,task_status) values($1,$2,'completed') returning pickup_task_id", [booking, collector]);
  await q("insert into pickup_inspection(pickup_task_id,booking_id,condition_answers,inspection_report,proposed_price,proof_image_url,offer_status,responded_at) values($1,$2,'{}','Checked at the door, works as described.',500,'qa/proof.jpg','accepted',now())", [task, booking]);
  const refurb = await scalar("insert into refurbishment_record(item_id,admin_id,condition_before,condition_after,repair_note,refurbishment_cost,refurbishment_status) values($1,$2,'used','Screen and body cleaned, no marks','Battery replaced and ports tested',80,'listed') returning refurbishment_id", [item, adminId]);
  const product = await scalar("insert into marketplace_product(item_id,refurbishment_id,product_name,price,category,brand,model,capacity,grade,diagnostics,warranty_months) values($1,$2,'QA Phone 128GB',900,'Smartphone','QA','Phone','128GB','B','All diagnostic checks passed',3) returning product_id", [item, refurb]);
  // A demo listing with no collection behind it.
  const looseItem = await scalar("insert into e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id) values($1,'Smartphone','QA','Demo','used','64GB',(select min(reference_id) from appraisal_price_reference)) returning item_id", [sellerId]);
  const looseRefurb = await scalar("insert into refurbishment_record(item_id,admin_id,condition_before,condition_after,repair_note,refurbishment_cost,refurbishment_status) values($1,$2,'used','tested','tested',25,'listed') returning refurbishment_id", [looseItem, adminId]);
  const loose = await scalar("insert into marketplace_product(item_id,refurbishment_id,product_name,price,category,brand,model,capacity,grade,diagnostics,warranty_months) values($1,$2,'QA Demo 64GB',300,'Smartphone','QA','Demo','64GB','C','All diagnostic checks passed',0) returning product_id", [looseItem, looseRefurb]);

  await test('a buyer reads the two descriptive fields and never the cost', async () => {
    await actor(buyer, 'authenticated');
    const notes = await rpc('marketplace_refurbishment_notes', { p_product_id: product });
    assert.deepEqual(notes, { condition_after: 'Screen and body cleaned, no marks', repair_note: 'Battery replaced and ports tested' });
    await assert.rejects(() => rpc('admin_marketplace_costs'), /admin/i);
    const day = await today();
    await assert.rejects(() => rpc('admin_resale_margin_rows', { p_from: day, p_to: day, p_include_demo: true }), /admin/i);
    assert.equal((await q('select refurbishment_cost from refurbishment_record')).length, 0);
    await actor(null, 'anon');
    await assert.rejects(() => rpc('marketplace_refurbishment_notes', { p_product_id: product }), /permission denied/);
  });

  await test('admin sees buyback price and refurbishment cost per listing', async () => {
    await actor(admin, 'authenticated');
    const costs = Object.fromEntries((await rpc('admin_marketplace_costs')).map(c => [c.product_id, c]));
    assert.equal(Number(costs[product].buyback_price), 500);
    assert.equal(Number(costs[product].refurbishment_cost), 80);
    assert.equal(costs[loose].buyback_price, null);
    assert.equal(Number(costs[loose].refurbishment_cost), 25);
  });

  const address = 'Local QA only, Kuala Lumpur';
  async function buy(id, price) {
    await actor(null, 'service_role');
    const checkout = await rpc('marketplace_reserve_checkout', { p_customer_user_id: buyer, p_items: [{ product_id: id, quantity: 1 }], p_delivery_address: address });
    await rpc('marketplace_attach_stripe_session', { p_checkout_id: checkout, p_session_id: `cs_test_${checkout}` });
    await rpc('marketplace_complete_checkout', { p_checkout_id: checkout, p_session_id: `cs_test_${checkout}`, p_amount_cents: price * 100, p_currency: 'myr', p_transaction_ref: `pi_${checkout}` });
  }

  await test('a sold device shows its margin in the report and the CSV rows', async () => {
    await buy(product, 900);
    await buy(loose, 300);
    await actor(admin, 'authenticated');
    const day = await today();
    const summary = await rpc('admin_scoped_report_summary', { p_from: day, p_to: day, p_include_demo: true });
    // Every figure the report already had is still there.
    for (const key of ['bookings', 'orders', 'revenue', 'refunds_count', 'refunds_amount', 'payouts_paid_amount']) assert.ok(key in summary, `missing ${key}`);
    assert.equal(Number(summary.revenue), 1200);
    const r = summary.resale;
    assert.equal(r.devices, 2);
    assert.equal(Number(r.sales), 1200);
    assert.equal(Number(r.buyback_cost), 500);
    assert.equal(Number(r.refurbishment_cost), 105);
    assert.equal(Number(r.gross_margin), 595);
    assert.equal(r.without_buyback, 1);

    const rows = await rpc('admin_resale_margin_rows', { p_from: day, p_to: day, p_include_demo: true });
    assert.equal(rows.length, 2);
    const row = rows.find(x => x.product === 'QA Phone 128GB');
    assert.match(row.order, /^ORD-[0-9A-F]{8}$/);
    assert.equal(Number(row.sale_price), 900);
    assert.equal(Number(row.buyback_price), 500);
    assert.equal(Number(row.refurbishment_cost), 80);
    assert.equal(Number(row.gross_margin), 320);
    assert.equal(row.repair_note, 'Battery replaced and ports tested');
    assert.equal(row.payment_source, 'Sandbox');
    assert.equal(rows.reduce((sum, x) => sum + Number(x.gross_margin), 0), Number(r.gross_margin));
  });

  await test('Sandbox sales stay out unless they are included', async () => {
    await actor(admin, 'authenticated');
    const day = await today();
    const live = await rpc('admin_scoped_report_summary', { p_from: day, p_to: day, p_include_demo: false });
    assert.equal(live.resale.devices, 0);
    assert.equal(Number(live.resale.gross_margin), 0);
    assert.deepEqual(await rpc('admin_resale_margin_rows', { p_from: day, p_to: day, p_include_demo: false }), []);
  });

  await test('after the sale only the buyer still reads the notes', async () => {
    await actor(buyer, 'authenticated');
    assert.ok(await rpc('marketplace_refurbishment_notes', { p_product_id: product }));
    await actor(other, 'authenticated');
    assert.equal(await rpc('marketplace_refurbishment_notes', { p_product_id: product }), null);
  });

  console.log(`${count} refurbishment visibility checks passed`);
} finally {
  await db.close();
}
