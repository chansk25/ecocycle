import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import assert from 'node:assert/strict';
import { runFlows } from './flow_scenarios.mjs';

const dir = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(dir, '../..');
const resultDir = process.env.ECOCYCLE_QA_RESULTS_DIR || path.join(dir, 'results');
const results = [];
const db = new PGlite({ extensions: { pgcrypto } });
const migrations = [
  'schema.sql', 'auth_setup.sql', 'profile_setup.sql', 'avatar_setup.sql',
  'appraisal_setup.sql', 'appraisal_catalog_seed.sql', 'appraisal_v2.sql',
  'appraisal_all_estimates.sql', 'appraisal_preview.sql', 'booking_setup.sql',
  'home_collection_setup.sql', 'live_tracking_setup.sql', 'onsite_collection_setup.sql',
  'pickup_exception_setup.sql', 'marketplace_setup.sql', 'precise_tracking_setup.sql',
  'collector_assignment_conflict.sql',
  'marketplace_payment_method_update.sql', 'reverse_geocoding_setup.sql',
  'service_flow_setup.sql', 'admin_operations_setup.sql',
  'appraisal_answers_fix.sql', 'marketplace_report_scope_20261126.sql',
];
async function test(name, fn) {
  try {
    const detail = await fn();
    results.push({ name, status: 'PASS', detail });
    console.log('PASS', name, detail ?? '');
    return true;
  } catch (error) {
    results.push({ name, status: 'FAIL', error: error.message, code: error.code, detail: error.detail, where: error.where });
    console.log('FAIL', name, error.message, error.code ?? '', error.where ?? '');
    return false;
  }
}
const q = async (sql, params = []) => (await db.query(sql, params)).rows;
const one = async (sql, params = []) => (await q(sql, params))[0];
async function actor(id, role = 'authenticated') {
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub', $1, false), set_config('request.jwt.claim.role', $2, false)", [id ?? '', role]);
  if (role !== 'postgres') await db.exec(`set role ${role}`);
}
async function rpc(name, params = {}) {
  const keys = Object.keys(params);
  const values = Object.entries(params).map(([k, v]) => k === 'p_issues' ? `{${v.join(',')}}` : v !== null && typeof v === 'object' ? JSON.stringify(v) : v);
  return (await one(`select public.${name}(${keys.map((k, i) => `${k} => $${i + 1}`).join(',')}) as value`, values)).value;
}
async function rejects(fn, pattern) {
  await assert.rejects(fn, pattern);
}
try {
  await db.exec(await readFile(path.join(dir, 'bootstrap.sql'), 'utf8'));
  for (const migration of migrations) {
    const ok = await test(`migration:${migration}`, async () => {
      await db.exec(await readFile(path.join(root, 'supabase', migration), 'utf8'));
    });
    if (!ok) { await db.exec('rollback'); break; }
  }
  if (!results.some(r => r.status === 'FAIL')) {
    await test('Project 1 section 4.2.2 required columns preserved', async () => {
      const contract=await readFile(path.join(root,'supabase/data_dictionary_contract.md'),'utf8');
      const table=contract.split('## Original baseline')[1]?.split('## Current Supabase mapping')[0];
      assert.ok(table, 'Original baseline dictionary section must exist');
      const excluded=new Set(['reward_account','reward_transaction','bin_location','smart_bin','qr_code_session','disposal_record','ai_recognition']);
      const required=[...table.matchAll(/^\| ([a-z_]+) \| (.+) \|$/gm)].filter(([,entity])=>!excluded.has(entity));
      assert.ok(required.length >= 10, 'Do not silently skip the original entity table');
      const missing=[];
      const userMap={user_id:['public','profiles','id'],full_name:['public','profiles','display_name'],email:['public','profiles','email'],password_hash:['auth','users','encrypted_password'],phone_no:['public','profiles','phone'],address:['public','profiles','address'],user_type:['public','profiles','role'],status:['public','profiles','status'],created_at:['public','profiles','created_at']};
      for(const [,entity,attributes] of required) {
        for(const attribute of attributes.split(', ')) {
          const [schema,relation,column]=entity==='user' ? userMap[attribute] : ['public',entity,attribute];
          const found=await one('select 1 from information_schema.columns where table_schema=$1 and table_name=$2 and column_name=$3',[schema,relation,column]);
          if(!found) missing.push(`${entity}.${attribute}`);
        }
      }
      assert.deepEqual(missing,[]);
      return {entities:required.length,checked:'required columns in implemented modules; Smart Bin and Reward excluded by user'};
    });
    const signatures = await q("select n.nspname as schema, p.proname as name, pg_get_function_arguments(p.oid) as arguments from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private') order by 1,2");
    await mkdir(resultDir, { recursive: true });
    await writeFile(path.join(resultDir, 'function_signatures.json'), JSON.stringify(signatures, null, 2));
    await runFlows({ db, q, one, actor, rpc, test, rejects });
  }
} finally {
  await mkdir(resultDir, { recursive: true });
  await writeFile(path.join(resultDir, 'database.json'), JSON.stringify({ startedFromCommit: process.env.ECOCYCLE_QA_COMMIT || 'fc0dae9', runtime: 'PGlite PostgreSQL; platform schemas are fixtures', results }, null, 2));
  await db.close();
}
console.log(`${results.filter(r => r.status === 'PASS').length} passed; ${results.filter(r => r.status === 'FAIL').length} failed`);
process.exitCode = results.some(r => r.status === 'FAIL') ? 1 : 0;
