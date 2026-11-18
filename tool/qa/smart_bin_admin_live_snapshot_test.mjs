import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';

// OFFLINE rehearsal of a read-only PUBLIC DIRECTORY export. Never connects to
// Supabase, imports sensitive records, provisions a device or creates rewards.
const input = process.argv[2];
assert.ok(input, 'Supply the public-directory snapshot path.');
const raw = JSON.parse(await readFile(input, 'utf8'));
let snapshot = raw.rows?.[0]?.rollback_snapshot ?? raw;
if (typeof snapshot === 'string') snapshot = JSON.parse(snapshot);
assert.equal(snapshot.format, 'ecocycle-public-bin-directory-v1');
assert.deepEqual(Object.keys(snapshot.data).sort(), ['public.bin_location', 'public.smart_bin']);
assert.ok(Object.values(snapshot.excluded_table_counts).every(n => n === 0),
  'Sensitive tables are nonempty; this public-only rehearsal cannot represent that dataset.');
const db = new PGlite({ extensions: { pgcrypto } });
const root = new URL('../../', import.meta.url);
const q = async (sql, args = []) => (await db.query(sql, args)).rows;
const identifier = name => {
  assert.match(name, /^[a-z_][a-z0-9_]*$/);
  return `"${name}"`;
};
try {
  await db.exec(await readFile(new URL('bootstrap.sql', import.meta.url), 'utf8'));
  const harness = await readFile(new URL('database_test.mjs', import.meta.url), 'utf8');
  const migrations = [...harness.match(/const migrations = \[([\s\S]*?)\];/)[1]
    .matchAll(/'([^']+\.sql)'/g)].map(m => m[1]);
  for (const file of migrations) await db.exec(await readFile(new URL(`supabase/${file}`, root), 'utf8'));
  for (const table of ['bin_location', 'smart_bin']) {
    const columns = snapshot.columns.filter(c => c.nspname === 'public' && c.relname === table);
    assert.ok(columns.length > 0);
    const definitions = columns.map(c => `${identifier(c.attname)} ${c.type}` +
      (c.attnotnull ? ' not null' : '') + (c.default_expression ? ` default ${c.default_expression}` : ''));
    await db.exec(`create table public.${identifier(table)}(${definitions.join(',')})`);
    for (const c of snapshot.constraints.filter(c => c.relation.replace('public.', '') === table)) {
      assert.match(c.definition, /^(CHECK|PRIMARY KEY|FOREIGN KEY|UNIQUE)\s/);
      await db.exec(`alter table public.${identifier(table)} add constraint ${identifier(c.conname)} ${c.definition}`);
    }
    for (const row of snapshot.data[`public.${table}`]) {
      const keys = Object.keys(row);
      await q(`insert into public.${identifier(table)}(${keys.map(identifier).join(',')})
        values(${keys.map((_, i) => `$${i + 1}`).join(',')})`, Object.values(row));
    }
  }
  await db.exec(await readFile(new URL('supabase/smart_bin_phase2a_20261104.sql', root), 'utf8'));
  const beforeFunctions = await q(`select oid::regprocedure::text as signature,md5(prosrc) as body from pg_proc
    where proname like '%marketplace%' or proname like '%collection%' order by signature`);
  const migration = await readFile(new URL('supabase/smart_bin_admin_management_20261110.sql', root), 'utf8');
  await db.exec(migration);
  const columns = await q(`select column_name from information_schema.columns
    where table_schema='public' and table_name='smart_bin' order by ordinal_position`);
  assert.equal(columns.length, 8);
  assert.ok(!columns.some(c => ['bin_id', 'location_id', 'operating_status'].includes(c.column_name)));
  const locations = new Map(snapshot.data['public.bin_location'].map(l => [l.location_id, l]));
  for (const original of snapshot.data['public.smart_bin']) {
    const code = original.bin_code === '\tSB-JHR-001' ? 'SB-JHR-001' : original.bin_code;
    const [row] = await q('select * from public.smart_bin where bin_code=$1', [code]);
    assert.ok(row);
    const location = locations.get(original.location_id);
    for (const field of ['location_name', 'address']) {
      assert.equal(String(row[field]), String(location[field]));
    }
    // Compare in PostgreSQL: JSON drops numeric display scale and JS Date
    // truncates timestamp microseconds, neither of which is data loss.
    const [exact] = await q(`select latitude=$1::numeric and longitude=$2::numeric
      and fill_level=$3::numeric and last_updated=$4::timestamptz as preserved
      from public.smart_bin where bin_code=$5`,
    [location.latitude, location.longitude, original.fill_level, original.last_updated, code]);
    assert.equal(exact.preserved, true);
    const closed = location.operating_status !== 'active' || ['offline', 'maintenance'].includes(original.status);
    assert.equal(row.status, closed ? 'unavailable' : original.status);
  }
  assert.deepEqual(await q(`select oid::regprocedure::text as signature,md5(prosrc) as body from pg_proc
    where proname like '%marketplace%' or proname like '%collection%' order by signature`), beforeFunctions);
  for (const table of ['public.qr_code_session', 'public.disposal_record', 'smart_bin_private.device']) {
    assert.equal((await q(`select count(*)::int as n from ${table}`))[0].n, 0);
  }
  console.log(`PASS offline rehearsal: ${snapshot.data['public.smart_bin'].length} bins, eight columns,
one exact tab correction, preserved location/readings/timestamps, four statuses,
no devices/disposals/rewards generated, teammate function bodies unchanged.`);
} catch (error) {
  console.error('FAIL', error.message);
  if (/custom status constraint/.test(error.message)) {
    await db.exec('rollback');
    await db.exec(`create temporary table qa_status_expression(status varchar
      check(status in ('normal','almost_full','full','offline','maintenance')))`);
    console.error('Public status constraint comparison', await q(`select conrelid::regclass::text as relation,
      pg_get_expr(conbin,conrelid) as expression from pg_constraint where contype='c'
      and conrelid in ('public.smart_bin'::regclass,'qa_status_expression'::regclass)
      and conname like '%status%'`));
  }
  process.exitCode = 1;
} finally {
  await db.close();
}
