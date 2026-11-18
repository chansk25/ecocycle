import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const db = new PGlite();
const migration = await readFile(new URL('../../supabase/admin_dashboard_bin_alerts_20261118.sql', import.meta.url), 'utf8');
const select = 'select public.admin_dashboard_bin_alerts() as bins';
const load = async () => (await db.query(select)).rows[0].bins;
try {
  await db.exec(`
    create role anon; create role authenticated; create role service_role;
    create type app_role as enum ('admin','customer','collector');
    create function current_app_role() returns app_role language sql stable as
      $$ select nullif(current_setting('qa.role',true),'')::public.app_role $$;
    create schema smart_bin_private; create schema smart_bin_notification_private;
    create table smart_bin(bin_code text primary key, location_name text, address text, latitude numeric, longitude numeric,
      status text, fill_level numeric, last_updated timestamptz default now(), archived_at timestamptz);
    create table bin_clearance(bin_code text, status text, task_id uuid default gen_random_uuid(), revision int default 0, opened_at timestamptz default now());
    create table smart_bin_private.device(bin_code text,last_seen_at timestamptz, revoked_at timestamptz);
    create table smart_bin_notification_private.bin_state(bin_code text primary key,ever_connected boolean,last_contact_at timestamptz);
    insert into smart_bin(bin_code,location_name,fill_level) values
      ('A','Full offline',95),('B','Just entered warning',70),('C','Online normal',69.99),
      ('D','New bin',0),('E','Revoked device',0),('F','Queued below 90',82),
      ('G','Ongoing',77),('H','Previously connected',0),('I','Archived',95),('J','Expired heartbeat',30),
      ('K','Healthy multiple devices',35),('L','Returned to warning',89.99);
    update smart_bin set archived_at=now() where bin_code='I';
    insert into smart_bin_private.device values ('A',now()-interval '2 hours',null),
      ('B',now(),null),('C',now(),null),('E',now(),now()),('F',now(),null),('G',now(),null),
      ('J',now()-interval '91 seconds',null),('K',now(),null),('K',now()-interval '1 day',now()),('L',now(),null);
    insert into smart_bin_notification_private.bin_state values ('H',true,null);
    insert into bin_clearance(bin_code,status) values ('A','queued'),('F','queued'),('G','awaiting_reading'),
      ('I','queued'),('L','completed'),('L','cancelled');
  `);
  await db.exec(migration);
  await db.exec(migration);
  await db.exec("set role authenticated; set qa.role = 'admin'");
  const rows = await load();
  const groups = rows.map(b=>b.reason);
  assert.deepEqual(groups,['dispatch','dispatch','offline','offline','offline','almost_full','almost_full','setup']);
  const byCode = new Map(rows.map(b=>[b.bin_code,b]));
  assert.equal(byCode.size,rows.length);
  assert.equal(byCode.get('A').connection,'lost');
  assert.ok(byCode.get('A').task_id);
  assert.equal(byCode.get('F').reason,'dispatch');
  assert.equal(byCode.get('E').connection,'lost');
  assert.equal(byCode.get('H').connection,'lost');
  assert.equal(byCode.get('H').last_contact_at,null);
  assert.equal(byCode.get('D').connection,'never');
  assert.deepEqual(rows.filter(b=>b.reason==='almost_full').map(b=>b.bin_code),['L','B']);
  assert.ok(!['C','G','I','K'].some(b=>byCode.has(b)));
  await db.exec(`reset role; update bin_clearance set status='assigned',revision=1 where bin_code='A';
    set role authenticated`);
  const assigned=(await load()).filter(b=>b.bin_code==='A');
  assert.equal(assigned.length,1);
  assert.equal(assigned[0].reason,'offline');
  assert.equal(assigned[0].revision,1);
  await db.exec("reset role; update smart_bin_private.device set last_seen_at=now() where bin_code='A'; set role authenticated");
  assert.ok(!(await load()).some(b=>b.bin_code==='A'));
  for (const role of ['collector','customer','']) {
    await db.exec(`set qa.role='${role}'`);
    await assert.rejects(load(),/administrator/);
  }
  await db.exec('reset role; set role anon');
  await assert.rejects(load(),/permission denied/);
  console.log('PASS dispatch and fill boundaries, stale and revoked heartbeats, deduplication, reconnect, initial setup, authorization and reinstall');
} finally {
  await db.close();
}

