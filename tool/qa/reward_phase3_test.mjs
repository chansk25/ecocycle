import {logisticsScenarios} from './marketplace_logistics_scenarios.mjs';
import {paymentReviewScenarios} from './payment_review_scenarios.mjs';
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';
import {offerAdminScenarios} from './reward_offer_admin_actions_scenarios.mjs';
import {walletSearchScenarios} from './reward_wallet_admin_search_scenarios.mjs';
import {tierBenefitScenarios} from './reward_tier_benefits_scenarios.mjs';
import {tierThresholdScenarios} from './reward_tier_thresholds_scenarios.mjs';
import {purchaseRewardScenarios} from './marketplace_purchase_rewards_scenarios.mjs';

// Isolated PostgreSQL fixture. No live database, credentials or network.
// PGlite serializes requests: separate-connection concurrency remains a release gate.
const db = new PGlite({ extensions: { pgcrypto } });
const root = new URL('../../', import.meta.url);
const q = async (sql, args = []) => (await db.query(sql, args)).rows;
const scalar = async (sql, args = []) => Object.values((await q(sql, args))[0])[0];
async function actor(id = null, role = id ? 'authenticated' : 'postgres') {
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)", [id ?? '',role]);
  if (role !== 'postgres') await db.exec(`set role ${role}`);
}
async function rejects(fn, pattern = /permission denied/) {
  await db.exec('savepoint denial');
  let error; try { await fn(); } catch (e) { error = e; }
  await db.exec('rollback to denial; release denial');
  assert.ok(error, 'Expected rejection'); assert.match(error.message,pattern);
}
let passed=0;
async function test(name, fn) {
  await actor(); await db.exec('begin');
  try { await fn(); passed++; console.log('PASS',name); }
  finally { await db.exec('rollback'); await actor(); }
}
const ids = Object.fromEntries(['a','b','admin','collector','deleted','inactive'].map(k => [k, randomUUID()]));
let ca,cb,aa,ab,rule;
const completed = '2026-01-02T00:00:00Z';
const inputRule = {rule_key:'usb',source_type:'smart_bin_disposal',item_category:'usb_cable',base_points:10,
  weight_points_per_kg:2.5,campaign_bonus_points:5,campaign_start_at:'2026-01-01T00:00:00Z',
  campaign_end_at:'2026-02-01T00:00:00Z',max_points:100,effective_from:'2026-01-01T00:00:00Z'};
async function createRule(data = inputRule) {
  return scalar('select public.admin_create_reward_rule($1::jsonb)',[JSON.stringify(data)]);
}
async function earn({customer=ca,source='smart_bin_disposal',sourceId=randomUUID(),category='usb_cable',time=completed,weight=1.5,key=randomUUID()}={}) {
  return scalar('select reward_private.post_verified_earn($1,$2,$3,$4,$5,$6,$7)',[customer,source,sourceId,category,time,weight,key]);
}
async function balance(account=aa) { return scalar('select total_points from public.reward_account where reward_account_id=$1',[account]); }
async function history(account=aa, params='') { return scalar(`select public.get_reward_history($1${params})`,[account]); }
try {
  await db.exec(await readFile(new URL('bootstrap.sql',import.meta.url),'utf8'));
  const harness = await readFile(new URL('database_test.mjs',import.meta.url),'utf8');
  const names = [...harness.match(/const migrations = \[([\s\S]*?)\];/)[1].matchAll(/'([^']+\.sql)'/g)].map(x=>x[1]);
  for (const name of [...names,'feedback_security_20261102.sql','marketplace_feedback_20261102.sql',
    'notification_email_20261102.sql','collector_timetable_20261102.sql']) {
    await db.exec(await readFile(new URL(`supabase/${name}`,root),'utf8'));
  }
  // Same existing Phase 1 dictionary fixture used by the Phase 2A suite.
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
  await db.exec(await readFile(new URL('supabase/smart_bin_phase2a_20261104.sql',root),'utf8'));
  for (const [name,id] of Object.entries(ids)) {
    await q('insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())',[id,`${name}@example.invalid`]);
    if (['admin','collector'].includes(name)) await q('update public.profiles set role=$2::public.app_role where id=$1',[id,name]);
    if (name==='deleted') await q("update public.profiles set status='inactive',deleted_at=now() where id=$1",[id]);
    if (name==='inactive') await q("update public.profiles set status='inactive' where id=$1",[id]);
  }
  const migration = await readFile(new URL('supabase/shared_reward_phase3_20261105.sql',root),'utf8');
  await q('update public.profiles set reward_points=50 where id=$1',[ids.a]);
  await assert.rejects(()=>db.exec(migration),/preflight/); await db.exec('rollback');
  assert.equal(await scalar('select reward_points from public.profiles where id=$1',[ids.a]),50);
  assert.equal(await scalar("select to_regclass('public.reward_account') is null"),true);
  await q('update public.profiles set reward_points=0 where id=$1',[ids.a]);
  console.log('PASS unexplained nonzero legacy balance aborts without data loss'); passed++;
  await db.exec(migration); await db.exec(migration);
  const tierMigration=await readFile(new URL('supabase/reward_tiers_20261105.sql',root),'utf8');
  await db.exec(tierMigration); await db.exec(tierMigration);
  const voucherMigration=await readFile(new URL('supabase/reward_vouchers_20261105.sql',root),'utf8');
  await db.exec(voucherMigration); await db.exec(voucherMigration);
  const earnedMigration = await readFile(new URL('supabase/reward_lifetime_earned_20261106.sql',root),'utf8');
  await db.exec(earnedMigration); await db.exec(earnedMigration);
  ca=await scalar('select customer_id from public.customer where user_id=$1',[ids.a]);
  cb=await scalar('select customer_id from public.customer where user_id=$1',[ids.b]);
  aa=await scalar('select reward_account_id from public.reward_account where customer_id=$1',[ca]);
  ab=await scalar('select reward_account_id from public.reward_account where customer_id=$1',[cb]);
  await test('seed, rerun and all dictionary fields retained',async()=>{
    assert.notEqual(ca,ids.a);
    assert.equal(await scalar('select count(*)::int from public.reward_account'),3);
    assert.equal(await scalar('select count(*)::int from public.reward_transaction'),0);
    const contract=await readFile(new URL('supabase/data_dictionary_contract.md',root),'utf8');
    for (const name of ['reward_account','reward_transaction','reward_offer','reward_redemption','reward_voucher_reservation']) {
      const fields=contract.match(new RegExp(`^\\| ${name} \\| (.+) \\|$`,'m'))[1].split(', ');
      const columns=(await q('select column_name from information_schema.columns where table_schema=$1 and table_name=$2',['public',name])).map(x=>x.column_name);
      assert.ok(fields.every(f=>columns.includes(f)));
    }
  });
  await test('customer owns one wallet and cannot read another history',async()=>{
    await actor(ids.a); assert.equal((await scalar('select public.get_reward_wallet()')).reward_account_id,aa);
    assert.deepEqual((await history()).rows,[]);
    assert.equal((await scalar('select public.get_reward_wallet()')).lifetime_earned_points,0);
    await rejects(()=>history(ab),/access denied/);
    await rejects(()=>scalar('select public.admin_reward_accounts()'),/Administrator/);
  });
  await test('anonymous, collector, inactive and deleted denied',async()=>{
    await actor(null,'anon'); await rejects(()=>scalar('select public.get_reward_wallet()'));
    for (const id of [ids.admin,ids.collector,ids.inactive,ids.deleted]) {
      await actor(id); await rejects(()=>scalar('select public.get_reward_wallet()'),/Active customer/);
    }
  });
  await test('RLS enabled, no table writes/read bypass or private execution grants',async()=>{
    for (const id of [ids.a,ids.admin,ids.collector]) {
      await actor(id);
      for (const name of ['reward_account','reward_transaction','reward_rule']) {
        await rejects(()=>q(`select * from public.${name}`));
        await rejects(()=>q(`delete from public.${name}`));
      }
      await rejects(()=>earn());
    }
    await actor(null,'service_role'); await rejects(()=>earn());
    await actor();
    assert.equal(await scalar("select count(*)::int from pg_class where relname in ('reward_account','reward_transaction','reward_rule') and relrowsecurity"),3);
  });
  await test('new customer provisioning and role return reuse wallet without destroying history',async()=>{
    const id=randomUUID(); await q('insert into auth.users(id,email) values($1,$2)',[id,'new@example.invalid']);
    const wallet=await scalar('select a.reward_account_id from public.reward_account a join public.customer c using(customer_id) where c.user_id=$1',[id]);
    assert.ok(wallet);
    await q("update public.profiles set role='collector' where id=$1",[id]);
    await q("update public.profiles set role='customer' where id=$1",[id]);
    assert.equal(await scalar('select a.reward_account_id from public.reward_account a join public.customer c using(customer_id) where c.user_id=$1',[id]),wallet);
  });
  await test('customer cannot create rules; new versions inactive, authenticated actor and no overlap',async()=>{
    await actor(ids.a); await rejects(()=>createRule(),/Administrator/);
    await actor(ids.admin); const first=await createRule({...inputRule,is_active:true,created_by:ids.a,version:77});
    let rows=await scalar('select public.get_reward_rules()');
    assert.equal(rows[0].is_active,false); assert.equal(rows[0].created_by,ids.admin); assert.equal(rows[0].version,1);
    await q('select public.admin_set_reward_rule_active($1,true)',[first]);
    const second=await createRule();
    await rejects(()=>q('select public.admin_set_reward_rule_active($1,true)',[second]),/overlaps/);
    await q('select public.admin_set_reward_rule_active($1,false)',[first]);
    await q('select public.admin_set_reward_rule_active($1,true)',[second]);
    await actor(); assert.equal(await scalar("select count(*)::int from public.audit_log where action like 'reward.%'"),5);
  });
  await actor(ids.admin); rule=await createRule(); await q('select public.admin_set_reward_rule_active($1,true)',[rule]); await actor();
  await test('rules immutable; invalid rates and campaigns rejected',async()=>{
    await rejects(()=>q('update public.reward_rule set base_points=99 where rule_id=$1',[rule]),/new reward rule version/);
    await rejects(()=>q('delete from public.reward_rule'),/retained/);
    await actor(ids.admin);
    await rejects(()=>createRule({...inputRule,max_points:0}),/check constraint/);
    await rejects(()=>createRule({...inputRule,weight_points_per_kg:'NaN'}),/check constraint/);
    await rejects(()=>createRule({...inputRule,campaign_end_at:null}),/check constraint/);
  });
  await test('customer-context private posting rounds once and projects atomically',async()=>{
    // Fixture invokes owner-only routine with the real customer's auth.uid still
    // present. This exercises the profile guard; no API receives this privilege.
    await actor(ids.a,'postgres'); const id=await earn();
    assert.equal(await balance(),18);
    assert.equal(await scalar('select reward_points from public.profiles where id=$1',[ids.a]),18);
    const row=(await q('select * from public.reward_transaction where reward_transaction_id=$1',[id]))[0];
    assert.equal(row.balance_after,18); assert.equal(row.rule_id,rule);
    await actor(ids.a); const h=(await history()).rows[0];
    assert.ok(!('calculation_breakdown' in h)); assert.ok(!('reason' in h)); assert.ok(!('actor_user_id' in h));
    await actor(ids.admin); assert.ok('calculation_breakdown' in (await history()).rows[0]);
  });
  await test('global source dedup across keys, wallets, changed payload and rule versions',async()=>{
    const sourceId=randomUUID(),key=randomUUID(); const first=await earn({sourceId,key});
    assert.equal(await earn({sourceId,key}),first); assert.equal(await earn({sourceId,key:'retry-other-key'}),first);
    await rejects(()=>earn({sourceId,key,customer:cb}),/Conflicting/);
    await rejects(()=>earn({sourceId,key,weight:4}),/Conflicting/);
    await rejects(()=>earn({sourceId:randomUUID(),key}),/Conflicting/);
    await actor(ids.admin); await q('select public.admin_set_reward_rule_active($1,false)',[rule]);
    const next=await createRule({...inputRule,base_points:999}); await q('select public.admin_set_reward_rule_active($1,true)',[next]);
    await actor(); assert.equal(await earn({sourceId,key:'third-key'}),first); assert.equal(await balance(),18);
  });
  await test('unmatched/future/invalid inputs, inactive customer and unknown sources rejected',async()=>{
    await rejects(()=>earn({source:'qr_scan'}),/Invalid/);
    await rejects(()=>earn({category:'unclassified'}),/No approved/);
    await rejects(()=>earn({time:'2100-01-01T00:00:00Z'}),/Invalid/);
    await rejects(()=>earn({weight:-1}),/Invalid/);
    await rejects(()=>earn({weight:'NaN'}),/Invalid/);
    await rejects(()=>earn({weight:1001}),/Invalid/);
    await q("update public.customer set customer_status='inactive' where customer_id=$1",[ca]);
    await rejects(()=>earn(),/Active customer/); assert.equal(await balance(),0);
  });
  await test('caps, no-weight base award, campaign end exclusive and zero awards',async()=>{
    await earn({weight:100}); assert.equal(await balance(),100);
    await earn({weight:null}); assert.equal(await balance(),115);
    await earn({weight:0,time:'2026-02-01T00:00:00Z'}); assert.equal(await balance(),125);
    await actor(ids.admin); await q('select public.admin_set_reward_rule_active($1,false)',[rule]);
    const zero=await createRule({...inputRule,base_points:0,weight_points_per_kg:0,campaign_bonus_points:0});
    await q('select public.admin_set_reward_rule_active($1,true)',[zero]); await actor();
    assert.equal(await earn(),null); assert.equal(await balance(),125);
  });
  await test('full reversal is linked/idempotent, immutable and never enables re-earning',async()=>{
    const sourceId=randomUUID(); const first=await earn({sourceId});
    const reverse=()=>scalar('select reward_private.reverse_movement($1,$2,$3)',[first,'reverse-key','Fixture correction']);
    const second=await reverse(); assert.equal(await reverse(),second); assert.equal(await balance(),0);
    assert.equal(await earn({sourceId,key:'new-request'}),first); assert.equal(await balance(),0);
    await rejects(()=>scalar('select reward_private.reverse_movement($1,$2,$3)',[first,'reverse-key-2','Fixture correction']),/already reversed/);
    await rejects(()=>q('update public.reward_transaction set points=999'),/immutable/);
    await rejects(()=>q('delete from public.reward_transaction'),/immutable/);
  });
  await test('negative/overflow balance rejected with no ledger/projection side effects',async()=>{
    await rejects(()=>q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'admin_adjustment',-1,'adjust','negative','Fixture',0)",[aa]),/range/);
    await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'admin_adjustment',2147483647,'adjust','ceiling','Fixture',0)",[aa]);
    await rejects(()=>earn(),/range/); assert.equal(await balance(),2147483647);
    assert.equal(await scalar('select count(*)::int from public.reward_transaction'),1);
  });
  await test('forced projection failure rolls all ledger/wallet/profile changes back',async()=>{
    await db.exec("create function public.qa_fail_reward() returns trigger language plpgsql as $$ begin raise exception 'Fixture projection failure'; end $$; create trigger zzzz_qa_fail before update of reward_points on public.profiles for each row execute function public.qa_fail_reward();");
    await rejects(()=>earn(),/Fixture projection failure/);
    assert.equal(await balance(),0); assert.equal(await scalar('select count(*)::int from public.reward_transaction'),0);
    assert.equal(await scalar('select reward_points from public.profiles where id=$1',[ids.a]),0);
  });
  await test('direct points edits, GUC and privileged nested shallow updates blocked',async()=>{
    for (const id of [ids.a,ids.admin]) {
      await actor(id); await q("select set_config('ecocycle.account_change','self_delete',true)");
      await rejects(()=>q('update public.profiles set reward_points=1 where id=$1',[ids.a]));
    }
    await actor(); await rejects(()=>q('update public.profiles set reward_points=1 where id=$1',[ids.a]),/only change through/);
    await rejects(()=>q('update public.reward_account set total_points=1 where reward_account_id=$1',[aa]),/only change through/);
    await actor(ids.a); await q('update public.profiles set display_name=$2 where id=$1',[ids.a,'Changed name']);
    await rejects(()=>q("update public.profiles set role='admin' where id=$1",[ids.a]));
  });
  await test('stable cursor paging and source/type/date filters do not leak accounts',async()=>{
    for(let i=0;i<23;i++) await earn();
    await actor(ids.a); const first=(await history()).rows; assert.equal(first.length,21);
    const cursor=first[19];
    const next=(await scalar('select public.get_reward_history($1,$2,$3)',[aa,cursor.created_at,cursor.reward_transaction_id])).rows;
    assert.equal(next.length,3); assert.ok(next.every(t=>!first.slice(0,20).some(x=>x.reward_transaction_id===t.reward_transaction_id)));
    assert.deepEqual((await history(aa,",p_source=>'home_collection'")).rows,[]);
    assert.deepEqual((await history(aa,",p_type=>'redeem'")).rows,[]);
    assert.deepEqual((await history(aa,",p_to=>'2020-01-01'::timestamptz")).rows,[]);
    await rejects(()=>history(aa,',p_limit=>0'),/Invalid/);
  });
  await test('owner protections remain and combined role/balance edits cannot use projection exception',async()=>{
    await q("update public.admin set admin_role='owner',permission_level='owner' where user_id=$1",[ids.admin]);
    await actor(ids.admin,'postgres');
    await rejects(()=>q("update public.profiles set status='inactive' where id=$1",[ids.admin]),/owner administrator cannot/);
    await rejects(()=>q("update public.profiles set role='admin',reward_points=10 where id=$1",[ids.a]),/only change through/);
    await actor(ids.a,'postgres');
    await rejects(()=>q("update public.profiles set role='admin' where id=$1",[ids.a]),/Only the owner/);
  });
  await test('existing account deletion anonymizes customer but retains wallet, points and ledger',async()=>{
    await earn(); await actor(ids.a);
    assert.equal(await scalar('select public.delete_my_account()'),true);
    await rejects(()=>scalar('select public.get_reward_wallet()'),/Active customer/);
    await actor(); assert.equal(await balance(),18);
    assert.equal(await scalar('select count(*)::int from public.reward_transaction'),1);
    assert.equal(await scalar('select reward_points from public.profiles where id=$1',[ids.a]),18);
    assert.equal(await scalar('select display_name from public.profiles where id=$1',[ids.a]),'Deleted user');
    await rejects(()=>earn(),/Active customer/);
  });
  await test('admin audit pages; private earning/correction core stays inaccessible',async()=>{
    await actor(ids.admin); assert.equal((await scalar('select public.admin_reward_accounts()')).length,3);
    await actor();
    const funcs=await q("select p.proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='reward_private' and has_function_privilege('authenticated',p.oid,'execute')");
    assert.deepEqual(funcs,[]);
    const triggers=await q("select t.tgname from pg_trigger t join pg_class c on c.oid=t.tgrelid where t.tgname like 'reward_%' and c.relname in ('qr_code_session','disposal_record','booking_appointment')");
    assert.ok(!triggers.some(t=>/disposal|qr|booking/.test(t.tgname)));
  });
  await test('approved levels use lifetime eligible earnings, exclude imports and spending, reverse earnings correctly',async()=>{
    await actor(ids.admin); await q('select public.admin_set_reward_rule_active($1,false)',[rule]);
    const levelRule=await createRule({...inputRule,base_points:500,weight_points_per_kg:0,campaign_bonus_points:0,max_points:3000});
    await q('select public.admin_set_reward_rule_active($1,true)',[levelRule]); await actor();
    const level=()=>scalar('select tier_level from public.reward_account where reward_account_id=$1',[aa]);
    await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'legacy_opening_balance',2500,'adjust','tier-fixture-import','Fixture import',0)",[aa]);
    assert.equal(await level(),'basic');
    const first=await earn(); assert.equal(await level(),'silver');
    await q("insert into public.reward_transaction(reward_account_id,source_type,source_id,points,transaction_type,idempotency_key,balance_after) values($1,'reward_redemption',$2,-100,'redeem','tier-fixture-spend',0)",[aa,randomUUID()]);
    assert.equal(await level(),'silver');
    for(let i=0;i<3;i++) await earn();
    assert.equal(await level(),'gold');
    await scalar('select reward_private.reverse_movement($1,$2,$3)',[first,'tier-reversal','Fixture reversal']);
    assert.equal(await level(),'silver');
    await actor(ids.a); await rejects(()=>q('select reward_private.refresh_tier($1)',[aa]));
  });
  await test('lifetime total spans the complete ledger and excludes other customers', async()=>{
    for(let i=0;i<25;i++) await earn();
    await earn({customer:cb});
    await actor(ids.a); const wallet=await scalar('select public.get_reward_wallet()');
    assert.equal(wallet.lifetime_earned_points,25*18);
    assert.equal(wallet.total_points,25*18);
    assert.equal((await history()).rows.length,21);
    await actor(ids.b); assert.equal((await scalar('select public.get_reward_wallet()')).lifetime_earned_points,18);
  });
  await test('spending/imports/adjustments/refunds do not inflate lifetime earnings; earned reversals reduce it',async()=>{
    const first=await earn(); await earn();
    await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'legacy_opening_balance',100,'adjust','earned-import','Fixture',0)",[aa]);
    await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'admin_adjustment',50,'adjust','earned-adjust','Fixture',0)",[aa]);
    const spend=randomUUID();
    const movement=await scalar("insert into public.reward_transaction(reward_account_id,source_type,source_id,points,transaction_type,idempotency_key,balance_after) values($1,'reward_redemption',$2,-10,'redeem','earned-spend',0) returning reward_transaction_id",[aa,spend]);
    await scalar('select reward_private.reverse_movement($1,$2,$3)',[movement,'earned-refund','Fixture refund']);
    await scalar('select reward_private.reverse_movement($1,$2,$3)',[first,'earned-reversal','Fixture reversal']);
    await actor(ids.a); const wallet=await scalar('select public.get_reward_wallet()');
    assert.equal(wallet.lifetime_earned_points,18);
    assert.equal(wallet.total_points,168);
  });
  const offerData={offer_key:'rm5',title:'RM5 Marketplace voucher',points_cost:500,discount_cents:500,minimum_spend_cents:700,validity_days:30,stock_limit:10,terms:'One voucher per order. Valid 30 days.'};
  async function fundedOffer(stock=10,key=offerData.offer_key){
    await actor();
    await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'legacy_opening_balance',2000,'adjust',$2,'Fixture only',0)",[aa,randomUUID()]);
    await actor(ids.admin); const o=await scalar('select public.admin_create_reward_offer($1)',[JSON.stringify({...offerData,offer_key:key,stock_limit:stock})]);
    await q('select public.admin_publish_reward_offer($1,true)',[o]);
    await actor(ids.a);return o;
  }
  await db.exec(await readFile(new URL('supabase/reward_history_voucher_title_20261125.sql',root),'utf8'));
  await test('voucher redemption atomically deducts once, retains request identity, creates real entitlement',async()=>{
    const offer=await fundedOffer();
    const redeem=()=>scalar('select public.redeem_reward_offer($1,$2)',[offer,'voucher-request']);
    const id=await redeem(); assert.equal(await redeem(),id);
    const vouchers=await scalar('select public.get_my_reward_vouchers()');assert.equal(vouchers.length,1);assert.equal(vouchers[0].redemption_id,id);
    const historyRows=(await history(aa)).rows;
    const voucherRow=historyRows.find(row=>row.source_id===id);
    assert.equal(voucherRow.voucher_title,offerData.title);
    assert.equal(voucherRow.points,-500);
    assert.ok(!('reason' in voucherRow));
    assert.ok(historyRows.filter(row=>row.source_id!==id).every(row=>!('voucher_title' in row)));
    await actor();assert.equal(await balance(),1500);
    assert.equal(await scalar('select redeemed_count from public.reward_offer where offer_id=$1',[offer]),1);
    assert.equal(await scalar("select count(*)::int from public.reward_transaction where transaction_type='redeem'"),1);
    await actor(ids.b);await rejects(()=>redeem(),/Conflicting/);
    await rejects(()=>history(aa),/Reward account access denied/);
    assert.deepEqual(await scalar('select public.get_my_reward_vouchers()'),[]);
  });
  await test('voucher insufficient balance, stock, anonymous/direct writes fail without side effects',async()=>{
    const offer=await fundedOffer(1);
    await actor(ids.b);await rejects(()=>scalar('select public.redeem_reward_offer($1,$2)',[offer,'no-points']),/Not enough/);
    await actor(ids.a);await scalar('select public.redeem_reward_offer($1,$2)',[offer,'last-stock']);
    await rejects(()=>scalar('select public.redeem_reward_offer($1,$2)',[offer,'sold-out']),/unavailable/);
    await rejects(()=>q('delete from public.reward_redemption'));
    await actor(null,'anon');await rejects(()=>scalar('select public.get_reward_catalogue()'));
    await actor();assert.equal(await balance(),1500);
  });
  await test('voucher versions force inactive state and admin identity; customer cannot publish or change benefits',async()=>{
    await actor(ids.a); await rejects(()=>scalar('select public.admin_create_reward_offer($1)',[JSON.stringify(offerData)]),/Administrator/);
    await actor(ids.admin); const id=await scalar('select public.admin_create_reward_offer($1)',[JSON.stringify({...offerData,is_active:true,created_by:ids.a,version:99})]);
    await actor();const o=(await q('select * from public.reward_offer where offer_id=$1',[id]))[0];
    assert.equal(o.is_active,false);assert.equal(o.created_by,ids.admin);assert.equal(o.version,1);
    await rejects(()=>q('update public.reward_offer set discount_cents=10 where offer_id=$1',[id]),/new voucher version/);
    await actor(ids.a);await rejects(()=>q('select public.admin_publish_reward_offer($1,true)',[id]),/Administrator/);
  });
  await test('failed redemption projection rolls back entitlement, stock and points',async()=>{
    const offer=await fundedOffer();await actor();
    await db.exec("create function public.qa_voucher_fail() returns trigger language plpgsql as $$ begin raise exception 'Fixture voucher projection failure'; end $$; create trigger zzzz_voucher_fail before update of reward_points on public.profiles for each row execute function public.qa_voucher_fail();");
    await actor(ids.a);await rejects(()=>scalar('select public.redeem_reward_offer($1,$2)',[offer,'failed-voucher']),/Fixture voucher projection/);
    await actor();assert.equal(await scalar('select count(*)::int from public.reward_redemption'),0);
    assert.equal(await scalar('select redeemed_count from public.reward_offer where offer_id=$1',[offer]),0);assert.equal(await balance(),2000);
  });
  async function voucherCheckout(price=800){
    const offer=await fundedOffer(10,randomUUID());
    const entitlement=await scalar('select public.redeem_reward_offer($1,$2)',[offer,randomUUID()]);
    await actor();
    const adminId=await scalar('select admin_id from public.admin where user_id=$1',[ids.admin]);
    const item=await scalar("insert into public.e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id) values($1,'Smartphone','QA','Phone','used','128GB',(select min(reference_id) from public.appraisal_price_reference)) returning item_id",[ca]);
    const refurb=await scalar("insert into public.refurbishment_record(item_id,admin_id,condition_before,condition_after,repair_note,refurbishment_cost,refurbishment_status) values($1,$2,'used','tested','tested',10,'listed') returning refurbishment_id",[item,adminId]);
    const product=await scalar("insert into public.marketplace_product(item_id,refurbishment_id,product_name,price,category,brand,model,capacity,grade,diagnostics,warranty_months) values($1,$2,'Voucher test',$3,'Smartphone','QA','Phone','128GB','A','All diagnostic checks passed',3) returning product_id",[item,refurb,price]);
    await actor(null,'service_role');
    const checkout=await scalar('select public.marketplace_reserve_checkout($1,$2,$3)',[ids.a,JSON.stringify([{product_id:product,quantity:1}]),'Fixture address, Kuala Lumpur']);
    return {checkout,entitlement,product};
  }
  await test('voucher checkout rejects tampered totals, reserves once, cancellation releases it',async()=>{
    const {checkout,entitlement}=await voucherCheckout();
    await rejects(()=>scalar('select public.marketplace_apply_reward_voucher($1,$2,$3,$4)',[checkout,ids.a,entitlement,1]),/total changed/);
    await scalar('select public.marketplace_apply_reward_voucher($1,$2,$3,$4)',[checkout,ids.a,entitlement,79500]);
    await scalar('select public.marketplace_apply_reward_voucher($1,$2,$3,$4)',[checkout,ids.a,entitlement,79500]);
    await scalar('select public.marketplace_release_checkout($1)',[checkout]);
    await actor();assert.equal(await scalar('select redemption_status from public.reward_redemption where redemption_id=$1',[entitlement]),'issued');
    assert.equal(await scalar('select count(*)::int from public.reward_voucher_reservation'),1);
  });
  await test('expired or foreign vouchers cannot reserve a checkout',async()=>{
    const {checkout,entitlement}=await voucherCheckout();
    await rejects(()=>scalar('select public.marketplace_apply_reward_voucher($1,$2,$3,$4)',[checkout,ids.b,entitlement,79500]),/Checkout is unavailable/);
    await actor();await q("update public.reward_redemption set issued_at=now()-interval '2 days',expires_at=now()-interval '1 day' where redemption_id=$1",[entitlement]);
    await actor(null,'service_role');await rejects(()=>scalar('select public.marketplace_apply_reward_voucher($1,$2,$3,$4)',[checkout,ids.a,entitlement,79500]),/expired/);
    await actor();assert.equal(await scalar('select count(*)::int from public.reward_voucher_reservation'),0);
  });
  await test('ordinary checkout after voucher migration keeps full price and does not consume an owned voucher',async()=>{
    const {checkout,entitlement}=await voucherCheckout();
    await scalar('select public.marketplace_attach_stripe_session($1,$2)',[checkout,`cs_${checkout}`]);
    const order=await scalar('select public.marketplace_complete_checkout($1,$2,$3,$4,$5)',[checkout,`cs_${checkout}`,80000,'myr',`pi_${checkout}`]);
    await actor();const row=(await q('select subtotal_cents,discount_cents,redemption_id from public.orders where order_id=$1',[order]))[0];
    assert.equal(row.subtotal_cents,80000);assert.equal(row.discount_cents,0);assert.equal(row.redemption_id,null);
    assert.equal(await scalar('select redemption_status from public.reward_redemption where redemption_id=$1',[entitlement]),'issued');
    assert.equal(await balance(),1500);
  });
  await test('canonical payment/refund functions preserve voucher discount, idempotency and restoration',async()=>{
    const {checkout,entitlement}=await voucherCheckout();
    await scalar('select public.marketplace_apply_reward_voucher($1,$2,$3,$4)',[checkout,ids.a,entitlement,79500]);
    await scalar('select public.marketplace_attach_stripe_session($1,$2)',[checkout,`cs_${checkout}`]);
    await rejects(()=>scalar('select public.marketplace_complete_checkout($1,$2,$3,$4,$5)',[checkout,`cs_${checkout}`,80000,'myr',`pi_${checkout}`]),/does not match/);
    const pay=()=>scalar('select public.marketplace_complete_checkout($1,$2,$3,$4,$5)',[checkout,`cs_${checkout}`,79500,'myr',`pi_${checkout}`]);
    const order=await pay();assert.equal(await pay(),order);
    await actor();const snapshot=(await q('select subtotal_cents,discount_cents,redemption_id,total_amount from public.orders where order_id=$1',[order]))[0];
    assert.equal(snapshot.subtotal_cents,80000);assert.equal(snapshot.discount_cents,500);assert.equal(snapshot.redemption_id,entitlement);assert.equal(Number(snapshot.total_amount),795);
    assert.equal(await scalar('select redemption_status from public.reward_redemption where redemption_id=$1',[entitlement]),'used');
    await actor(ids.admin);const ret=await scalar('select public.admin_cancel_marketplace_order($1,$2)',[order,'Fixture full refund request']);
    await actor(null,'service_role');await scalar('select public.marketplace_prepare_refund($1,$2,$3)',[ret,ids.admin,`pi_${checkout}`]);
    await scalar('select public.marketplace_apply_refund($1,$2,$3,$4,$5,$6)',[ret,`re_${ret}`,`pi_${checkout}`,79500,'myr','succeeded']);
    await actor();assert.equal(await scalar('select redemption_status from public.reward_redemption where redemption_id=$1',[entitlement]),'issued');
    assert.equal(await balance(),1500); // restored voucher, never an additional point refund
  });
  await test('real Phase 2A QR issuance, verification and pending disposal never award points',async()=>{
    const location=await scalar("insert into public.bin_location(location_name,address,latitude,longitude) values('Fixture','Fixture',2.5,102.8) returning location_id");
    const bin=await scalar("insert into public.smart_bin(location_id,bin_code) values($1,'REWARD-QA') returning bin_id",[location]);
    // Disposable database device fixture only. No physical/live provisioning.
    const device=await scalar("select public.provision_smart_bin_device($1,'Reward fixture')",[bin]);
    await scalar('select public.smart_bin_device_heartbeat($1,$2)',[device.device_id,device.device_secret]);
    await scalar('select public.smart_bin_device_telemetry($1,$2,0,0,now())',[device.device_id,device.device_secret]);
    await actor(ids.a); const qr=await scalar('select public.create_smart_bin_qr_session($1)',[bin]);
    await actor(null,'service_role');
    const result=await scalar('select public.verify_smart_bin_qr_session($1,$2,$3,$4,$5)',
      [device.device_id,device.device_secret,qr.qr_session_id,qr.qr_payload.split(':').at(-1),randomUUID()]);
    assert.equal(result.ok,true);
    await scalar('select public.record_smart_bin_disposal($1,$2,$3,$4)',[device.device_id,device.device_secret,qr.qr_session_id,randomUUID()]);
    await actor(); assert.equal(await balance(),0);
    assert.equal(await scalar('select count(*)::int from public.reward_transaction'),0);
    assert.equal(await scalar('select disposal_status from public.disposal_record'),'pending');
  });
  // Rerun after a populated ledger must preserve balances and identities.
  await earn(); await db.exec(migration); await db.exec(earnedMigration);
  assert.equal(await balance(),18); assert.equal(await scalar('select count(*)::int from public.reward_transaction'),1);
  passed++; console.log('PASS populated migration rerun preserves the ledger');
  await actor(ids.a);
  assert.equal((await scalar('select public.get_reward_wallet()')).lifetime_earned_points,18);
  await actor();
  await offerAdminScenarios({db,q,scalar,actor,rejects,test,root,ids,aa,voucherCheckout});
  await walletSearchScenarios({db,q,scalar,actor,rejects,test,root,ids});
  await tierBenefitScenarios({db,q,scalar,actor,rejects,test,root,ids,voucherCheckout});
  await tierThresholdScenarios({db,q,scalar,actor,rejects,test,root,ids});
  await purchaseRewardScenarios({db,q,scalar,actor,rejects,test,root,ids,aa,voucherCheckout});
  await paymentReviewScenarios({db,q,scalar,actor,rejects,test,root,ids,voucherCheckout});
  await logisticsScenarios({db,q,scalar,actor,rejects,test,root,ids,voucherCheckout});
  const walletDefinition=await scalar("select pg_get_functiondef('public.get_reward_wallet()'::regprocedure)");
  await db.exec(walletDefinition.replace('return result;', '-- teammate extension\n  return result;'));
  await assert.rejects(()=>db.exec(earnedMigration),/Unknown get_reward_wallet/);
  await db.exec('rollback');
  assert.ok((await scalar("select prosrc from pg_proc where oid='public.get_reward_wallet()'::regprocedure")).includes('teammate extension'));
  passed++; console.log('PASS unknown teammate RPC extension is not overwritten');
  console.log(`${passed} reward database scenarios passed`);
} finally { await db.close(); }
