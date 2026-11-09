import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';

// Disposable in-memory PostgreSQL; no network, live credentials, or output files.
// PGlite serializes statements. These tests do NOT prove multi-connection races.
const root = new URL('../../', import.meta.url);
const db = new PGlite({ extensions: { pgcrypto } });
const q = async (sql, args = []) => (await db.query(sql, args)).rows;
const scalar = async (sql, args = []) => Object.values((await q(sql, args))[0])[0];
const rpc = (name, args = {}) => scalar(
  `select public.${name}(${Object.keys(args).map((k, i) => `${k}=>$${i + 1}`).join(',')})`, Object.values(args));
async function actor(id = null, role = id ? 'authenticated' : 'postgres') {
  assert.ok(['postgres', 'authenticated', 'anon', 'service_role'].includes(role));
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)", [id ?? '', role]);
  if (role !== 'postgres') await db.exec(`set role ${role}`);
}
async function rejects(fn, pattern = /permission denied/) {
  await db.exec('savepoint expected_denial');
  let error;
  try { await fn(); } catch (e) { error = e; }
  await db.exec('rollback to expected_denial; release expected_denial');
  assert.ok(error, 'Expected rejection'); assert.match(error.message, pattern);
}
let passed = 0;
async function test(name, fn) {
  await actor(); await db.exec('begin');
  try { await fn(); passed++; console.log('PASS', name); }
  finally { await db.exec('rollback'); await actor(); }
}
const ids = { a: randomUUID(), b: randomUUID(), admin: randomUUID(), collector: randomUUID() };
let bin, otherBin, device, otherDevice, customer, migration;
const credentials = (d = device) => ({ p_device_id: d.device_id, p_device_secret: d.device_secret });
async function issue(user = ids.a, target = bin) {
  await actor(user);
  return rpc('create_smart_bin_qr_session', { p_bin_id: target });
}
async function verify(session, request = randomUUID(), d = device, token = session.qr_payload.split(':').at(-1)) {
  await actor(null, 'service_role');
  return rpc('verify_smart_bin_qr_session', {
    ...credentials(d), p_qr_session_id: session.qr_session_id, p_token: token, p_request_id: request,
  });
}
async function record(session, event = randomUUID(), d = device) {
  await actor(null, 'service_role');
  return rpc('record_smart_bin_disposal', { ...credentials(d), p_qr_session_id: session.qr_session_id, p_event_id: event });
}
async function ageSessions() {
  await actor(); await q("update public.qr_code_session set created_at=now()-interval '10 seconds'");
}
try {
  await db.exec(await readFile(new URL('bootstrap.sql', import.meta.url), 'utf8'));
  const harness = await readFile(new URL('database_test.mjs', import.meta.url), 'utf8');
  const names = [...harness.match(/const migrations = \[([\s\S]*?)\];/)[1].matchAll(/'([^']+\.sql)'/g)].map(x => x[1]);
  for (const name of [...names, 'feedback_security_20261102.sql', 'marketplace_feedback_20261102.sql',
    'notification_email_20261102.sql', 'collector_timetable_20261102.sql']) {
    await db.exec(await readFile(new URL(`supabase/${name}`, root), 'utf8'));
  }
  // Exact dictionary Phase 1 shape from Database.txt; fixture only, never deployed.
  await db.exec(`create table public.bin_location (
    location_id uuid primary key default gen_random_uuid(), location_name varchar not null,
    address text not null, latitude numeric not null check(latitude between -90 and 90),
    longitude numeric not null check(longitude between -180 and 180),
    operating_status varchar not null default 'active' check(operating_status in ('active','inactive','maintenance')));
    create table public.smart_bin (
    bin_id uuid primary key default gen_random_uuid(), location_id uuid not null references public.bin_location,
    bin_code varchar not null unique, fill_level numeric not null default 0 check(fill_level between 0 and 100),
    status varchar not null default 'normal' check(status in ('normal','almost_full','full','offline','maintenance')),
    last_updated timestamptz not null default now());`);
  migration = await readFile(new URL('supabase/smart_bin_phase2a_20261104.sql', root), 'utf8');
  await db.exec(migration);
  for (const [role, id] of Object.entries(ids)) {
    await q("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())", [id, `${role}@example.invalid`]);
    if (['admin','collector'].includes(role)) await q('update public.profiles set role=$2::public.app_role where id=$1', [id, role]);
  }
  customer = await scalar('select customer_id from public.customer where user_id=$1', [ids.a]);
  assert.notEqual(customer, ids.a);
  const location = await scalar("insert into public.bin_location(location_name,address,latitude,longitude) values('QA','QA fixture',2.5,102.8) returning location_id");
  bin = await scalar("insert into public.smart_bin(location_id,bin_code) values($1,'QA-BIN-A') returning bin_id", [location]);
  otherBin = await scalar("insert into public.smart_bin(location_id,bin_code) values($1,'QA-BIN-B') returning bin_id", [location]);
  device = await rpc('provision_smart_bin_device', { p_bin_id: bin, p_label: 'Fixture A' });
  otherDevice = await rpc('provision_smart_bin_device', { p_bin_id: otherBin, p_label: 'Fixture B' });
  for (const d of [device, otherDevice]) assert.equal((await rpc('smart_bin_device_heartbeat', credentials(d))).ok, true);
  for (const d of [device,otherDevice]) assert.equal((await rpc('smart_bin_device_telemetry',{
    ...credentials(d),p_sequence:0,p_fill_level:0,p_sampled_at:new Date().toISOString(),
  })).ok,true);
  await q('update public.profiles set reward_points=17 where id=$1', [ids.a]);

  await test('dictionary attributes, hashes and Realtime publication are preserved', async () => {
    const contract = await readFile(new URL('supabase/data_dictionary_contract.md', root), 'utf8');
    for (const entity of ['qr_code_session','disposal_record']) {
      const fields = contract.match(new RegExp(`^\\| ${entity} \\| (.+) \\|$`, 'm'))[1].split(', ');
      const columns = (await q('select column_name from information_schema.columns where table_schema=$1 and table_name=$2', ['public', entity])).map(x => x.column_name);
      assert.ok(fields.every(f => columns.includes(f)));
      assert.ok(!columns.includes('token_hash') && !columns.includes('device_secret'));
      assert.equal(await scalar("select count(*)::int from pg_publication_tables where pubname='supabase_realtime' and tablename=$1", [entity]), 1);
    }
    assert.equal(await scalar("select to_regclass('public.reward_account') is null and to_regclass('public.reward_transaction') is null"), true);
  });
  await test('issuance resolves customer ID, returns expiring QR and persists only its hash', async () => {
    const s = await issue();
    assert.match(s.qr_payload, /^ecocycle:disposal:v1:[0-9a-f-]{36}:[0-9a-f]{64}$/);
    assert.equal(Date.parse(s.expired_at) - Date.parse(s.created_at), 120000);
    await actor();
    assert.equal(await scalar('select customer_id from public.qr_code_session where qr_session_id=$1', [s.qr_session_id]), customer);
    assert.equal(await scalar('select octet_length(token_hash) from smart_bin_private.session_secret where qr_session_id=$1', [s.qr_session_id]), 32);
    assert.equal(await scalar('select count(*)::int from public.disposal_record'), 0);
  });
  await test('anonymous, collector, admin and inactive customers cannot issue customer sessions', async () => {
    await actor(null, 'anon'); await rejects(() => rpc('create_smart_bin_qr_session', { p_bin_id: bin }));
    for (const id of [ids.admin, ids.collector]) {
      await actor(id); await rejects(() => rpc('create_smart_bin_qr_session', { p_bin_id: bin }), /Active customer/);
    }
    await actor(); await q("update public.profiles set status='inactive' where id=$1", [ids.a]);
    await actor(ids.a); await rejects(() => rpc('create_smart_bin_qr_session', { p_bin_id: bin }), /Active customer/);
  });
  await test('customer isolation, admin reads, no client writes or secret access', async () => {
    const s = await issue(); assert.equal((await verify(s)).ok, true); await record(s);
    await actor(ids.b); assert.equal(await scalar('select count(*)::int from public.qr_code_session'), 0);
    assert.equal(await scalar('select count(*)::int from public.disposal_record'), 0);
    await actor(ids.a); assert.equal(await scalar('select count(*)::int from public.disposal_record'), 1);
    await rejects(() => q("update public.disposal_record set disposal_status='accepted',verified_at=now(),item_type='USB Cable'"));
    await rejects(() => q("update public.qr_code_session set session_status='used'"));
    await rejects(() => q('select * from smart_bin_private.session_secret'));
    await actor(ids.admin); assert.equal(await scalar('select count(*)::int from public.disposal_record'), 1);
    await actor(ids.collector); assert.equal(await scalar('select count(*)::int from public.disposal_record'), 0);
  });
  await test('device and provisioning RPCs cannot be executed by app roles', async () => {
    for (const role of ['anon','authenticated']) {
      await actor(role === 'authenticated' ? ids.admin : null, role);
      for (const [name,args] of [
        ['provision_smart_bin_device',{p_bin_id:bin,p_label:'Attack'}],
        ['revoke_smart_bin_device',{p_device_id:device.device_id}],
        ['smart_bin_device_heartbeat',credentials()],
        ['smart_bin_device_telemetry',{...credentials(),p_sequence:0,p_fill_level:10,p_sampled_at:new Date().toISOString()}],
        ['abort_smart_bin_session',{...credentials(),p_qr_session_id:randomUUID(),p_request_id:randomUUID()}],
        ['verify_smart_bin_qr_session',{...credentials(),p_qr_session_id:randomUUID(),p_token:'a'.repeat(64),p_request_id:randomUUID()}],
        ['record_smart_bin_disposal',{...credentials(),p_qr_session_id:randomUUID(),p_event_id:randomUUID()}],
        ['expire_smart_bin_sessions',{}],
      ]) await rejects(() => rpc(name,args));
    }
  });
  await test('current_app_role is hardened and RLS denies inactive, missing and anonymous identities', async () => {
    const s=await issue(); await verify(s); await record(s); await actor();
    const [helper]=await q("select prosecdef,proconfig,prosrc from pg_proc where oid='public.current_app_role()'::regprocedure");
    assert.equal(helper.prosecdef,true); assert.ok(helper.proconfig.includes('search_path=""'));
    assert.match(helper.prosrc,/status\s*=\s*'active'/);
    for(const [id,role] of [[ids.a,'customer'],[ids.admin,'admin'],[ids.collector,'collector']]) {
      await actor(id); assert.equal(await rpc('current_app_role'),role);
    }
    for(const id of [ids.a,ids.admin]) {
      await actor(); await q("update public.profiles set status='inactive' where id=$1",[id]);
      await actor(id); assert.equal(await rpc('current_app_role'),null);
      assert.equal(await scalar('select count(*)::int from public.qr_code_session'),0);
      assert.equal(await scalar('select count(*)::int from public.disposal_record'),0);
    }
    await actor(randomUUID()); assert.equal(await rpc('current_app_role'),null);
    assert.equal(await scalar('select count(*)::int from public.disposal_record'),0);
    await actor(null,'anon'); await rejects(()=>rpc('current_app_role'));
    await rejects(()=>q('select * from public.disposal_record'));
  });
  await test('device telemetry derives thresholds, updates only assigned bin and preserves maintenance', async () => {
    await actor(null,'service_role');
    let sequence=1;
    for(const [fill,status] of [[0,'normal'],[69.99,'normal'],[70,'almost_full'],[89.99,'almost_full'],[90,'full'],[100,'full']]) {
      const r=await rpc('smart_bin_device_telemetry',{...credentials(),p_sequence:sequence++,p_fill_level:fill,p_sampled_at:new Date().toISOString()});
      assert.equal(r.status,status); assert.equal(r.ok,true);
    }
    await actor(); assert.equal(await scalar('select fill_level::float from public.smart_bin where bin_id=$1',[otherBin]),0);
    await q("update public.smart_bin set status='maintenance' where bin_id=$1",[bin]);
    await actor(null,'service_role');
    assert.equal((await rpc('smart_bin_device_telemetry',{...credentials(),p_sequence:sequence++,p_fill_level:5,p_sampled_at:new Date().toISOString()})).status,'maintenance');
  });
  await test('stale, invalid, conflicting and replayed telemetry cannot refresh freshness', async () => {
    await actor(null,'service_role'); const args={...credentials(),p_sequence:1,p_fill_level:20,p_sampled_at:new Date().toISOString()};
    assert.equal((await rpc('smart_bin_device_telemetry',args)).ok,true);
    await actor(); await q("update public.smart_bin set last_updated=now()-interval '6 minutes' where bin_id=$1",[bin]);
    await q("update smart_bin_private.device set last_seen_at=now()-interval '2 minutes' where device_id=$1",[device.device_id]);
    await actor(null,'service_role'); assert.equal((await rpc('smart_bin_device_telemetry',args)).replayed,true);
    assert.equal((await rpc('smart_bin_device_telemetry',{...args,p_fill_level:21})).code,'telemetry_conflict');
    for(const override of [{p_sequence:0},{p_sequence:2,p_sampled_at:'2000-01-01T00:00:00Z'},
      {p_sequence:2,p_sampled_at:'2099-01-01T00:00:00Z'},{p_sequence:2,p_fill_level:101},{p_sequence:2,p_fill_level:'NaN'}]) {
      assert.equal((await rpc('smart_bin_device_telemetry',{...args,...override})).ok,false);
    }
    await actor(); assert.equal(await scalar("select last_updated<now()-interval '5 minutes' from public.smart_bin where bin_id=$1",[bin]),true);
    assert.equal(await scalar("select last_seen_at<now()-interval '90 seconds' from smart_bin_private.device where device_id=$1",[device.device_id]),true);
    await actor(null,'service_role'); assert.equal((await rpc('smart_bin_device_telemetry',{...args,p_device_secret:'f'.repeat(64),p_sequence:3})).code,'unauthorized');
  });
  await test('NOT NULL rejects orphan disposal even for a privileged writer', async () => {
    await rejects(()=>q("insert into public.disposal_record(customer_id,bin_id,qr_session_id,recorded_by_device_id,device_event_id) values($1,$2,null,$3,$4)",[customer,bin,device.device_id,randomUUID()]),/not-null constraint/);
  });
  await test('lost-response abort is scoped, retry-safe and releases bin without reopening old QR', async () => {
    const s=await issue(), request=randomUUID(); await verify(s,request);
    const args={...credentials(),p_qr_session_id:s.qr_session_id,p_request_id:request};
    await actor(null,'service_role');
    assert.equal((await rpc('abort_smart_bin_session',{...args,p_request_id:randomUUID()})).ok,false);
    assert.equal((await rpc('abort_smart_bin_session',{...args,...credentials(otherDevice)})).ok,false);
    assert.equal((await rpc('abort_smart_bin_session',args)).actuate,false);
    assert.equal((await rpc('abort_smart_bin_session',args)).replayed,true);
    assert.equal((await verify(s,request)).code,'session_closed');
    assert.equal((await record(s)).code,'evidence_window_closed');
    await ageSessions(); const fresh=await issue(); assert.equal((await verify(fresh)).actuate,true);
  });
  await test('completed or timed-out sessions cannot reopen on verification retry', async () => {
    const s=await issue(), request=randomUUID(); await verify(s,request); await record(s);
    await actor(null,'service_role');
    assert.equal((await rpc('abort_smart_bin_session',{...credentials(),p_qr_session_id:s.qr_session_id,p_request_id:request})).code,'disposal_already_recorded');
    assert.equal((await verify(s,request)).code,'session_closed');
  });
  await test('refresh revokes the old token; throttle prevents rapid regeneration', async () => {
    const old = await issue();
    await rejects(() => rpc('create_smart_bin_qr_session', {p_bin_id:bin}), /rate limit/);
    await ageSessions(); const fresh = await issue();
    assert.notEqual(old.qr_payload, fresh.qr_payload);
    assert.equal((await verify(old)).code, 'session_unavailable');
    assert.equal((await verify(fresh)).code, 'verified');
  });
  await test('cancel belongs to customer and cannot cancel a consumed session', async () => {
    const s = await issue(); await actor(ids.b);
    await rejects(() => rpc('cancel_smart_bin_qr_session',{p_qr_session_id:s.qr_session_id}), /No cancellable/);
    await actor(ids.a); await rpc('cancel_smart_bin_qr_session',{p_qr_session_id:s.qr_session_id});
    assert.equal((await verify(s)).code,'session_unavailable');
    await ageSessions(); const fresh = await issue(); await verify(fresh); await actor(ids.a);
    await rejects(() => rpc('cancel_smart_bin_qr_session',{p_qr_session_id:fresh.qr_session_id}), /No cancellable/);
  });
  await test('tampered, null, wrong-bin and expired QR codes cannot authorize disposal', async () => {
    const s = await issue();
    assert.equal((await verify(s, randomUUID(), device, 'a'.repeat(64))).code,'invalid_qr');
    assert.equal((await verify(s, randomUUID(), device, null)).code,'invalid_qr');
    assert.equal((await verify(s, randomUUID(), otherDevice)).code,'invalid_qr');
    await actor(); await q("update public.qr_code_session set created_at=now()-interval '3 minutes', expired_at=now()-interval '1 second'");
    assert.equal((await verify(s)).code,'expired');
    await actor(); assert.equal(await scalar('select session_status from public.qr_code_session'),'expired');
  });
  await test('verification rechecks bin and account availability', async () => {
    const s = await issue(); await actor(); await q("update public.smart_bin set status='full' where bin_id=$1",[bin]);
    assert.equal((await verify(s)).code,'bin_unavailable');
    await actor(); await q("update public.smart_bin set status='normal' where bin_id=$1",[bin]);
    await q("update public.profiles set status='inactive' where id=$1",[ids.a]);
    assert.equal((await verify(s)).code,'account_inactive');
  });
  await test('expiry uses wall clock even inside an older transaction', async () => {
    const s = await issue(); await actor();
    await q("update public.qr_code_session set created_at=now()-interval '1 minute', expired_at=clock_timestamp()+interval '50 milliseconds'");
    await db.exec('select pg_sleep(0.1)');
    assert.equal((await verify(s)).code,'expired');
  });
  await test('inactive locations, stale telemetry and stale heartbeat block issuance', async () => {
    for (const sql of ["update public.bin_location set operating_status='maintenance'",
      "update public.smart_bin set last_updated=now()-interval '6 minutes'",
      "update smart_bin_private.device set last_seen_at=now()-interval '2 minutes'",
      'update smart_bin_private.device set telemetry_sequence=-1',
      'update public.smart_bin set fill_level=90']) {
      await actor(); await db.exec('savepoint availability'); await db.exec(sql); await actor(ids.a);
      await rejects(() => rpc('create_smart_bin_qr_session',{p_bin_id:bin}), /Bin/);
      await actor(); await db.exec('rollback to availability; release availability');
    }
  });
  await test('scan replay does not actuate twice or create records or points', async () => {
    const s = await issue(), request = randomUUID();
    assert.equal((await verify(s,request)).actuate,true);
    const again = await verify(s,request);
    assert.equal(again.actuate,false); assert.equal(again.replayed,true);
    assert.equal((await verify(s)).code,'already_used');
    await actor(); assert.equal(await scalar('select count(*)::int from public.disposal_record'),0);
    assert.equal(await scalar('select reward_points from public.profiles where id=$1',[ids.a]),17);
  });
  await test('unverified and wrong-device deposit events are rejected', async () => {
    const s = await issue(); assert.equal((await record(s)).code,'unverified_session');
    await verify(s); assert.equal((await record(s,randomUUID(),otherDevice)).code,'unverified_session');
  });
  await test('disposal is pending and retry-safe; changed event IDs conflict', async () => {
    const s = await issue(), event = randomUUID(); await verify(s);
    const first = await record(s,event), again = await record(s,event);
    assert.equal(first.disposal_status,'pending'); assert.equal(first.replayed,false);
    assert.equal(again.disposal_id,first.disposal_id); assert.equal(again.replayed,true);
    assert.equal((await record(s)).code,'event_conflict');
    await actor(); const [d] = await q('select * from public.disposal_record');
    assert.equal(d.item_type,'unclassified'); assert.equal(d.verified_at,null);
    assert.equal(await scalar('select reward_points from public.profiles where id=$1',[ids.a]),17);
    await rejects(() => q("update public.disposal_record set disposal_status='accepted'"), /check constraint/);
  });
  await test('one bin operation at a time; release only after deposit or timeout', async () => {
    const a = await issue(), b = await issue(ids.b); await verify(a);
    assert.equal((await verify(b)).code,'busy'); await record(a);
    assert.equal((await verify(b)).ok,true);
  });
  await test('request IDs and event IDs cannot be rebound to another session', async () => {
    const a = await issue(), b = await issue(ids.b), request = randomUUID(), event = randomUUID();
    await verify(a,request); await record(a,event);
    assert.equal((await verify(b,request)).code,'request_conflict'); await verify(b);
    assert.equal((await record(b,event)).code,'event_conflict');
  });
  await test('late evidence fails safely and abandoned scans create no disposals', async () => {
    const s = await issue(); await verify(s); await actor();
    await q("update public.qr_code_session set verified_at=now()-interval '10 minutes',evidence_deadline=now()-interval '1 second'");
    assert.equal((await record(s)).code,'evidence_window_closed');
    await actor(null,'service_role'); await rpc('expire_smart_bin_sessions'); await actor();
    assert.equal(await scalar('select failure_reason from public.qr_code_session'),'no_disposal_event');
    assert.equal(await scalar('select count(*)::int from public.disposal_record'),0);
  });
  await test('wrong/revoked device credentials fail; rotation is isolated per bin', async () => {
    const s = await issue();
    assert.equal((await verify(s,randomUUID(),{...device,device_secret:'f'.repeat(64)})).code,'unauthorized');
    await actor(null,'service_role'); await rpc('revoke_smart_bin_device',{p_device_id:device.device_id});
    assert.equal((await verify(s)).code,'unauthorized');
    assert.equal((await rpc('smart_bin_device_heartbeat',credentials(otherDevice))).ok,true);
    const replacement = await rpc('provision_smart_bin_device',{p_bin_id:bin,p_label:'Replacement'});
    assert.equal((await rpc('smart_bin_device_heartbeat',credentials(replacement))).ok,true);
    assert.equal((await rpc('smart_bin_device_telemetry',{...credentials(replacement),p_sequence:0,p_fill_level:0,p_sampled_at:new Date().toISOString()})).ok,true);
    assert.equal((await verify(s,randomUUID(),replacement)).ok,true);
  });
  await test('invalid token attempts consume durable device rate limit', async () => {
    const s = await issue(); await actor();
    await q('update smart_bin_private.device set request_count=59 where device_id=$1',[device.device_id]);
    assert.equal((await verify(s,randomUUID(),device,'f'.repeat(64))).code,'invalid_qr');
    assert.equal((await verify(s)).code,'rate_limited');
    await actor(); assert.equal(await scalar('select request_count from smart_bin_private.device where device_id=$1',[device.device_id]),60);
  });
  await test('hourly issuance limit persists across token replacements', async () => {
    for (let i=0;i<30;i++) { await issue(); await ageSessions(); }
    await actor(ids.a);
    await rejects(() => rpc('create_smart_bin_qr_session',{p_bin_id:bin}), /rate limit/);
    await actor(); assert.equal(await scalar('select count(*)::int from public.qr_code_session'),30);
  });
  await test('migration has no reward DDL or writes and leaves teammate functions intact', async () => {
    assert.ok(!/\b(?:create|alter)\s+table[^;]*reward_(?:account|transaction)|\bupdate\s+public\.profiles/i.test(migration));
    assert.equal(await scalar("select count(*)::int from pg_proc where proname in ('create_customer_pickup_booking','marketplace_reserve_checkout','delete_my_account')"),3);
    const unsafe = await q("select proname from pg_proc join pg_namespace n on n.oid=pronamespace where n.nspname='public' and proname in ('verify_smart_bin_qr_session','record_smart_bin_disposal') and (not prosecdef or not ('search_path=\"\"'=any(proconfig)))");
    assert.equal(unsafe.length,0);
  });
  const retainedSession = await issue(); await verify(retainedSession);
  const retainedDisposal = await record(retainedSession);
  await actor(); const before = device.device_id;
  await db.exec(migration);
  assert.equal(await scalar('select device_id from smart_bin_private.device where bin_id=$1 and revoked_at is null',[bin]),before);
  assert.equal(await scalar('select disposal_status from public.disposal_record where disposal_id=$1',[retainedDisposal.disposal_id]),'pending');
  assert.equal(await scalar('select reward_points from public.profiles where id=$1',[ids.a]),17);
  console.log('PASS migration reapplication preserves devices, pending disposal and existing balance'); passed++;
  // Simulate an earlier local draft with nullable QR references. Failed upgrade
  // must preserve the orphan for reconciliation, never invent an authorization.
  await db.exec('alter table public.disposal_record alter column qr_session_id drop not null');
  const orphan=await scalar('insert into public.disposal_record(customer_id,bin_id,recorded_by_device_id,device_event_id) values($1,$2,$3,$4) returning disposal_id',
    [customer,bin,device.device_id,randomUUID()]);
  let upgradeError;
  try { await db.exec(migration); } catch(error) { upgradeError=error; await db.exec('rollback'); }
  assert.ok(upgradeError); assert.match(upgradeError.message,/null values/);
  assert.equal(await scalar('select count(*)::int from public.disposal_record where disposal_id=$1',[orphan]),1);
  await q('delete from public.disposal_record where disposal_id=$1',[orphan]);
  await db.exec(migration);
  console.log('PASS nullable-draft upgrade refuses orphan rows without deleting or fabricating history'); passed++;
  console.log(`RESULT ${passed} passed; local PostgreSQL only; hardware/concurrent connections not tested.`);
} finally { await db.close(); }
