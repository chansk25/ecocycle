// Disposable PostgreSQL only. No cloud credentials, HTTP calls or saved output.
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';

const root = new URL('../../', import.meta.url);
const db = new PGlite({ extensions: { pgcrypto } });
const q = async (sql, args = []) => (await db.query(sql, args)).rows;
const one = async (sql, args = []) => (await q(sql, args))[0];
const scalar = async (sql, args = []) => Object.values(await one(sql, args))[0];
async function actor(id = null, role = id ? 'authenticated' : 'postgres') {
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)", [id ?? '', role]);
  if (role !== 'postgres') await db.exec(`set role ${role}`);
}
const rpc = (name, args, schema = 'public') => scalar(
  `select ${schema}.${name}(${Object.keys(args).map((k, i) => `${k}=>$${i + 1}`).join(',')})`,
  Object.entries(args).map(([k, v]) => k === 'p_image_check' && v !== null ? JSON.stringify(v) : v),
);
let passed = 0;
async function test(name, fn) { await fn(); passed++; console.log('PASS', name); }
const ids = Object.fromEntries(['a', 'b', 'admin', 'collector', 'otherCollector'].map(k => [k, randomUUID()]));
const save = 'create_customer_appraisal_with_image_check';
const read = item => rpc('staff_appraisal_evidence', { p_item_id: item });
const counts = () => one('select (select count(*)::int from e_waste_item) items, (select count(*)::int from price_appraisal) appraisals, (select count(*)::int from appraisal_image_check) checks');
const signatures = "integer,boolean,text,text,text,boolean,boolean,boolean,text[],text";

try {
  await db.exec(await readFile(new URL('bootstrap.sql', import.meta.url), 'utf8'));
  const baseline = await readFile(new URL('database_test.mjs', import.meta.url), 'utf8');
  const migrations = [...baseline.match(/const migrations = \[([\s\S]*?)\];/)[1].matchAll(/'([^']+\.sql)'/g)].map(x => x[1]);
  for (const name of [...migrations, 'feedback_security_20261102.sql', 'marketplace_feedback_20261102.sql',
    'notification_email_20261102.sql', 'collector_timetable_20261102.sql', 'marketplace_relist_20261105.sql']) {
    await db.exec(await readFile(new URL(`supabase/${name}`, root), 'utf8'));
  }
  const originalRpc = () => scalar(`select pg_get_functiondef('public.create_customer_appraisal_v2(${signatures})'::regprocedure)`);
  const originalDefinition = await originalRpc();
  const columns = () => q("select table_name,column_name,data_type,is_nullable,column_default from information_schema.columns where table_schema='public' and table_name<>'appraisal_image_check' order by table_name,ordinal_position");
  const originalColumns = await columns();
  const customerPolicies = () => q("select policyname,cmd,qual,with_check from pg_policies where schemaname='storage' and policyname like 'Customers % own appraisal photos' order by policyname");
  const originalPolicies = await customerPolicies();
  assert.equal(originalPolicies.length, 3);
  const migration = await readFile(new URL('supabase/appraisal_image_check.sql', root), 'utf8');
  await test('migration applies twice, preserves existing columns/RPC/customer Storage policies', async () => {
    await db.exec(migration); await db.exec(migration);
    assert.deepEqual(await columns(), originalColumns);
    assert.equal(await originalRpc(), originalDefinition);
    assert.deepEqual(await customerPolicies(), originalPolicies);
  });
  await test('exact signatures, default args, invoker/definer and authenticated-only execute', async () => {
    const f = await one(`select proargnames,pronargdefaults,prosecdef,prorettype::regtype::text result from pg_proc where oid='public.${save}(${signatures},jsonb)'::regprocedure`);
    assert.deepEqual(f.proargnames, ['p_reference_id','p_unlocked','p_screen_condition','p_body_condition','p_battery','p_biometric_ok','p_core_functions_ok','p_cameras_ok','p_issues','p_image_path','p_image_check']);
    assert.equal(f.pronargdefaults, 2); assert.equal(f.prosecdef, false); assert.equal(f.result, 'uuid');
    assert.equal(await scalar(`select prosecdef from pg_proc where oid='private.${save}(${signatures},jsonb)'::regprocedure`), true);
    assert.equal(await scalar("select provolatile from pg_proc where oid='public.staff_appraisal_evidence(uuid)'::regprocedure"), 's');
    for (const signature of [`public.${save}(${signatures},jsonb)`, `private.${save}(${signatures},jsonb)`, 'public.staff_appraisal_evidence(uuid)']) {
      for (const role of ['anon', 'authenticated']) assert.equal(await scalar('select has_function_privilege($1,$2,\'EXECUTE\')', [role, signature]), role === 'authenticated');
    }
  });

  for (const [name, id] of Object.entries(ids)) await q("insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values($1,$2,now(),$3)", [id, `${name}@qa.invalid`, JSON.stringify({ display_name: name })]);
  await q("update profiles set role='admin' where id=$1", [ids.admin]);
  await q("update profiles set role='collector' where id=any($1::uuid[])", [[ids.collector, ids.otherCollector]]);
  await q("update collector set vehicle_no='QA1234',assigned_area='QA only',availability_status='available'");
  await q("insert into collector_schedule(collector_id,work_date,time_slot,schedule_status) select collector_id,current_date+1,'09:00-11:00','working' from collector");
  const ref = await scalar('select min(reference_id) from appraisal_price_reference where active');
  const args = { p_reference_id: ref, p_unlocked: true, p_screen_condition: 'flawless', p_body_condition: 'minor_scratches', p_battery: 'weak', p_biometric_ok: false, p_core_functions_ok: true, p_cameras_ok: false, p_issues: ['liquid_damage'] };
  const photo = `${ids.a}/${randomUUID()}.jpg`, otherPhoto = `${ids.b}/${randomUUID()}.jpg`;
  for (const name of [photo, otherPhoto]) await q("insert into storage.objects(bucket_id,name) values('ecocycle-appraisals',$1)", [name]);
  const evidence = { prediction: 'cracked', confidence: 0.8, model_version: 'mobile-screen-v1', image_sha256: 'Ab'.repeat(32), declared_screen_condition: 'flawless', confirmed_screen_condition: 'flawless', consistency_status: 'possible_mismatch', user_decision: 'kept_answer', reason: 'Client-reported possible crack; customer kept answer.' };
  const pricing = id => one('select estimated_price,final_price,grade,reference_price,rule_version,condition_answers,calculation_breakdown,appraisal_status from price_appraisal where appraisal_id=$1', [id]);
  let checkId, legacyId, noPhotoId;
  await actor(ids.a);
  await test('preview writes nothing; absent and SQL-null evidence work with/without photo', async () => {
    const before = await counts(); await rpc('preview_customer_appraisal_v2', args); assert.deepEqual(await counts(), before);
    noPhotoId = await rpc(save, args);
    legacyId = await rpc(save, { ...args, p_image_path: photo, p_image_check: null });
    assert.equal(await scalar('select count(*)::int from appraisal_image_check'), 0);
  });
  await test('evidence does not affect pricing; changed confirmed answer follows original RPC', async () => {
    const originalId = await rpc('create_customer_appraisal_v2', args);
    checkId = await rpc(save, { ...args, p_image_path: photo, p_image_check: evidence });
    assert.deepEqual(await pricing(checkId), await pricing(originalId));
    const row = await one('select * from appraisal_image_check where appraisal_id=$1', [checkId]);
    assert.equal(Object.keys(row).length, 13); assert.ok(row.check_id); assert.ok(row.created_at); assert.equal(row.photo_path, photo);
    for (const [key, value] of Object.entries(evidence)) assert.equal(row[key], value);
    const changed = { ...args, p_screen_condition: 'cracked' };
    const changedBaseline = await rpc('create_customer_appraisal_v2', changed);
    const changedId = await rpc(save, { ...changed, p_image_path: photo, p_image_check: { ...evidence, confirmed_screen_condition: 'cracked', user_decision: 'changed_answer' } });
    assert.deepEqual(await pricing(changedId), await pricing(changedBaseline));
  });
  await test('all enums and confidence endpoints/null/omitted accepted', async () => {
    for (const patch of [
      { prediction: 'no_obvious_crack', consistency_status: 'consistent', user_decision: 'not_needed', confidence: 0 },
      { prediction: 'inconclusive', consistency_status: 'inconclusive', user_decision: 'acknowledged', confidence: 1 },
      { consistency_status: 'not_applicable', confidence: null }, { confidence: undefined, reason: '', model_version: 'x'.repeat(100) }, { reason: 'x'.repeat(500) },
    ]) {
      const id = await rpc(save, { ...args, p_image_path: photo, p_image_check: { ...evidence, ...patch } });
      assert.equal(await scalar('select confidence from appraisal_image_check where appraisal_id=$1', [id]), Object.hasOwn(patch, 'confidence') ? patch.confidence ?? null : 0.8);
    }
  });
  await test('invalid evidence and photos roll back item, appraisal and check', async () => {
    const invalid = [[], 'text', {},
      ...[-0.01, 1.01, 1e200, '0.8', 'NaN', true].map(confidence => ({ ...evidence, confidence })),
      ...Object.entries({ prediction: 'perfect', consistency_status: 'verified', user_decision: 'ignored', declared_screen_condition: 'unknown', confirmed_screen_condition: 'cracked', model_version: 'x'.repeat(101), reason: 'x'.repeat(501), image_sha256: 'z'.repeat(64), photo_path: otherPhoto, appraisal_id: checkId, created_at: '2020-01-01' }).map(([k, v]) => ({ ...evidence, [k]: v })),
      { ...evidence, model_version: ' ' }, { ...evidence, image_sha256: 'a'.repeat(63) }, { ...evidence, reason: '😀'.repeat(1100) },
    ];
    for (const key of Object.keys(evidence).filter(k => k !== 'confidence')) {
      const missing = { ...evidence }; delete missing[key]; invalid.push(missing, { ...evidence, [key]: null }, { ...evidence, [key]: {} });
    }
    for (const value of invalid) {
      const before = await counts(); await assert.rejects(() => rpc(save, { ...args, p_image_path: photo, p_image_check: value }), /image check/i); assert.deepEqual(await counts(), before);
    }
    const before = await counts();
    await assert.rejects(() => scalar(`select public.${save}($1,true,'flawless','flawless','healthy',true,true,true,'{}',$2,'null'::jsonb)`, [ref, photo]), /JSON object/);
    for (const path of [null, otherPhoto, `${ids.a}/${randomUUID()}.jpg`]) await assert.rejects(() => rpc(save, { ...args, p_image_path: path, p_image_check: evidence }), /photo/);
    await assert.rejects(() => rpc(save, { ...args, p_image_path: otherPhoto, p_image_check: null }), /photo/);
    assert.deepEqual(await counts(), before);
    console.log(`  ${invalid.length} invalid JSON payloads plus JSON null/photo failures`);
  });

  await actor();
  const item = await scalar('select item_id from price_appraisal where appraisal_id=$1', [checkId]);
  const legacyItem = await scalar('select item_id from price_appraisal where appraisal_id=$1', [legacyId]);
  const noPhotoItem = await scalar('select item_id from price_appraisal where appraisal_id=$1', [noPhotoId]);
  const customer = await scalar('select customer_id from customer where user_id=$1', [ids.a]);
  const collector = await scalar('select collector_id from collector where user_id=$1', [ids.collector]);
  const otherCollector = await scalar('select collector_id from collector where user_id=$1', [ids.otherCollector]);
  const booking = await scalar("insert into booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status) values($1,$2,'QA address only',current_date+1,'09:00-11:00','assigned') returning booking_id", [customer, item]);
  const task = await scalar('insert into pickup_task(booking_id,collector_id) values($1,$2) returning pickup_task_id', [booking, collector]);
  const visible = () => scalar('select count(*)::int from appraisal_image_check where appraisal_id=$1', [checkId]);
  const photoVisible = path => scalar("select count(*)::int from storage.objects where bucket_id='ecocycle-appraisals' and name=$1", [path]);

  await test('owner/admin/assigned collector SELECT RLS; others denied', async () => {
    for (const [user, expected] of [[ids.a, 1], [ids.b, 0], [ids.admin, 1], [ids.collector, 1], [ids.otherCollector, 0]]) {
      await actor(user); assert.equal(await visible(), expected);
    }
  });
  await test('staff read returns stored fields and is read-only; customer/unassigned denied', async () => {
    for (const user of [ids.admin, ids.collector]) {
      await actor(user); const result = await read(item);
      assert.equal(result.photo_path, photo); assert.equal(result.appraisal_id, checkId);
      assert.equal(result.declared_screen_condition, evidence.declared_screen_condition);
      assert.equal(result.confirmed_screen_condition, args.p_screen_condition);
      for (const [key, value] of Object.entries(evidence)) assert.equal(result.image_check[key], value);
      assert.equal(await photoVisible(photo), 1);
    }
    for (const user of [ids.a, ids.b, ids.otherCollector]) {
      await actor(user); await assert.rejects(() => read(item), /active admin or the assigned collector/);
    }
    await actor(ids.collector); assert.equal(await photoVisible(otherPhoto), 0);
    await assert.rejects(() => read(legacyItem), /assigned collector/);
    await assert.rejects(() => read(randomUUID()), /assigned collector/);
  });
  await test('legacy photo/answer preserved without fabricating check or initial answer', async () => {
    await actor(ids.admin);
    const legacy = await read(legacyItem); assert.equal(legacy.image_check, null); assert.equal(legacy.photo_path, photo);
    assert.equal(legacy.declared_screen_condition, null); assert.equal(legacy.confirmed_screen_condition, 'flawless');
    assert.equal((await read(noPhotoItem)).photo_path, null); assert.equal(await read(randomUUID()), null);
  });
  await test('reassignment revokes old collector RPC, evidence and new photo authorizations', async () => {
    await actor(); await q('update pickup_task set collector_id=$1 where pickup_task_id=$2', [otherCollector, task]);
    await actor(ids.collector); assert.equal(await visible(), 0); assert.equal(await photoVisible(photo), 0); await assert.rejects(() => read(item), /assigned collector/);
    await actor(ids.otherCollector); assert.equal(await visible(), 1); assert.equal(await photoVisible(photo), 1); assert.ok((await read(item)).image_check);
  });
  await test('inactive staff/owner denied evidence; no save guard bypass through private wrapper', async () => {
    for (const user of [ids.a, ids.admin, ids.otherCollector]) {
      await actor(); await q("update profiles set status='inactive' where id=$1", [user]);
      await actor(user); assert.equal(await visible(), 0); await assert.rejects(() => read(item), /active admin/);
      if (user !== ids.a) assert.equal(await photoVisible(photo), 0);
      for (const schema of ['public', 'private']) await assert.rejects(() => rpc(save, args, schema), /active customer/);
      await actor(); await q("update profiles set status='active' where id=$1", [user]);
    }
    for (const user of [ids.admin, ids.collector]) { await actor(user); await assert.rejects(() => rpc(save, args), /active customer/); }
    await actor(null, 'authenticated'); await assert.rejects(() => rpc(save, args), /active customer/); await assert.rejects(() => read(item), /active admin/);
    await actor(); await q("update customer set customer_status='inactive' where user_id=$1", [ids.a]);
    await actor(ids.a); await assert.rejects(() => rpc(save, args), /Customer record/);
    await actor(); await q("update customer set customer_status='active' where user_id=$1", [ids.a]);
  });
  await test('customers/admins/collectors cannot write evidence directly; staff cannot upload/delete customer photo', async () => {
    for (const user of [ids.a, ids.admin, ids.otherCollector]) {
      await actor(user);
      for (const sql of ['insert into appraisal_image_check default values', "update appraisal_image_check set reason='tampered'", 'delete from appraisal_image_check']) await assert.rejects(() => db.exec(sql), /permission denied/);
    }
    await actor(ids.otherCollector);
    await assert.rejects(() => q("insert into storage.objects(bucket_id,name) values('ecocycle-appraisals',$1)", [`${ids.otherCollector}/${randomUUID()}.jpg`]), /row-level security/);
    assert.equal((await q("delete from storage.objects where bucket_id='ecocycle-appraisals' and name=$1 returning id", [photo])).length, 0);
    assert.equal(await photoVisible(photo), 1);
  });
  await test('anonymous cannot read evidence, staff RPC or save wrapper', async () => {
    await actor(null, 'anon'); await assert.rejects(() => visible(), /permission denied/); await assert.rejects(() => read(item), /permission denied/); await assert.rejects(() => rpc(save, args), /permission denied/);
  });
  await actor();
  await test('unique FK, non-finite confidence constraints and delete cascade', async () => {
    await assert.rejects(() => q('insert into appraisal_image_check select gen_random_uuid(),appraisal_id,photo_path,prediction,confidence,model_version,image_sha256,declared_screen_condition,confirmed_screen_condition,consistency_status,user_decision,reason,created_at from appraisal_image_check where appraisal_id=$1', [checkId]), /unique constraint/);
    for (const value of ['NaN', 'Infinity', '-Infinity', '1.1', '-0.1']) await assert.rejects(() => q('update appraisal_image_check set confidence=$1 where appraisal_id=$2', [value, checkId]), /check constraint/);
    await assert.rejects(() => q('update appraisal_image_check set appraisal_id=$1 where appraisal_id=$2', [randomUUID(), checkId]), /foreign key/);
    await q('delete from price_appraisal where appraisal_id=$1', [checkId]); assert.equal(await visible(), 0);
  });
  await test('rerun keeps stored checks, original save RPC and customer photo policies', async () => {
    const rows = await q('select * from appraisal_image_check order by check_id');
    await db.exec(migration); assert.deepEqual(await q('select * from appraisal_image_check order by check_id'), rows);
    assert.equal(await originalRpc(), originalDefinition); assert.deepEqual(await customerPolicies(), originalPolicies);
  });
  console.log(`RESULT ${passed} test groups passed; local PostgreSQL only, no cloud changes.`);
} finally { await db.close(); }
