import {PGlite} from '@electric-sql/pglite';
import {pgcrypto} from '@electric-sql/pglite/contrib/pgcrypto';
import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';
import {archiveDeleteScenarios} from './smart_bin_archive_delete_scenarios.mjs';
import {restoreScenarios} from './smart_bin_restore_scenarios.mjs';
import {allFilterScenarios} from './smart_bin_admin_all_filter_scenarios.mjs';
import {sortingScenarios} from './smart_bin_admin_sorting_scenarios.mjs';
import {disposalScenarios} from './smart_bin_admin_disposals_scenarios.mjs';
import {demoScenarios} from './smart_bin_demo_scenarios.mjs';
import {connectedDemoScenarios} from './smart_bin_connected_demo_scenarios.mjs';
import {itemTypeRewardScenarios} from './smart_bin_item_type_reward_scenarios.mjs';
import {itemTypeRateScenarios} from './smart_bin_item_type_rates_scenarios.mjs';
import {simpleRuleScenarios} from './reward_rule_simple_admin_scenarios.mjs';
import {ruleDeleteScenarios} from './reward_rule_delete_scenarios.mjs';
import {notificationScenarios} from './smart_bin_notification_scenarios.mjs';
import {reportScenarios} from './smart_bin_admin_report_scenarios.mjs';
import {autoCodeScenarios} from './smart_bin_auto_code_scenarios.mjs';
import {uniqueRuleScenarios} from './reward_rule_publish_unique_scenarios.mjs';
import {activationSupportScenarios} from './reward_rule_activation_support_scenarios.mjs';
import {acceptedItemScenarios} from './smart_bin_customer_accepted_items_scenarios.mjs';
import {clearanceReviewScenarios} from './bin_clearance_review_scenarios.mjs';
import {stationScenarios} from './smart_bin_station_scenarios.mjs';
import {deleteDependencyScenarios} from './smart_bin_delete_dependencies_scenarios.mjs';
import {deviceAssignmentScenarios} from './smart_bin_device_assignment_scenarios.mjs';
// Disposable local PostgreSQL. No hosted project, credentials or SQL execution.
const db=new PGlite({extensions:{pgcrypto}});
const root=new URL('../../',import.meta.url);
const q=async(sql,args=[]) => (await db.query(sql,args)).rows;
const scalar=async(sql,args=[])=>Object.values((await q(sql,args))[0])[0];
const rpc=(name,args)=>scalar(`select public.${name}(${Object.keys(args).map((k,i)=>`${k}=>$${i+1}`).join(',')})`,Object.values(args));
async function actor(id=null,role=id?'authenticated':'postgres') {
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub',$1,false)",[id??'']);
  await q("select set_config('request.jwt.claim.role',$1,false)",[role]);
  if(role!=='postgres') await db.exec(`set role ${role}`);
}
async function rejects(fn,pattern) {
  await db.exec('savepoint expected_failure');
  let error;try{await fn();}catch(e){error=e;}
  await db.exec('rollback to expected_failure;release expected_failure');
  assert.ok(error,'Expected failure');assert.match(error.message,pattern);
}
let passed=0;
async function test(name,fn) {
  await actor();await db.exec('begin');
  try{await fn();passed++;console.log('PASS',name);}
  finally{await db.exec('rollback');await actor();}
}
const admin=randomUUID(),customer=randomUUID(),collector=randomUUID();
const location=randomUUID(),legacyBin=randomUUID(),legacyOtherBin=randomUUID(),bin='BASE-BIN',otherBin='OTHER-BIN';
const newBin=(code='NEW-BIN')=>({p_bin_code:code,p_location_name:'New hall',p_address:'New address',p_latitude:2.6,p_longitude:102.9,p_accepting_disposals:false,p_expected:null});
const editBin=(expected,changes={})=>({...newBin(bin),p_bin_code:'BASE-BIN',p_location_name:'Hall',p_address:'Address',p_latitude:2.5,p_longitude:102.8,p_accepting_disposals:true,p_expected:expected,...changes});
const binSnapshot=()=>scalar('select smart_bin_private.bin_edit_snapshot(b) from public.smart_bin b where bin_code=$1',[bin]);
async function seedHistory(target=legacyBin) {
  const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
  const did=await scalar("insert into smart_bin_private.device(bin_id,label,secret_hash,revoked_at) values($1,'Local history fixture',decode(repeat('00',32),'hex'),now()) returning device_id",[target]);
  const sid=randomUUID();
  await q("insert into public.qr_code_session(qr_session_id,customer_id,bin_id,session_status,created_at,expired_at,verified_at,verified_device_id,verification_request_id,evidence_deadline,closed_at) values($1,$2,$3,'used',now()-interval '10 minutes',now()-interval '8 minutes',now()-interval '9 minutes',$4,$5,now()-interval '4 minutes',now()-interval '8 minutes')",[sid,cid,target,did,randomUUID()]);
  await q('insert into public.disposal_record(customer_id,bin_id,qr_session_id,recorded_by_device_id,device_event_id) values($1,$2,$3,$4,$5)',[cid,target,sid,did,randomUUID()]);
  await q('update public.profiles set reward_points=17 where id=$1',[customer]);
}
try {
  await db.exec(await readFile(new URL('bootstrap.sql',import.meta.url),'utf8'));
  const harness=await readFile(new URL('database_test.mjs',import.meta.url),'utf8');
  const names=[...harness.match(/const migrations = \[([\s\S]*?)\];/)[1].matchAll(/'([^']+\.sql)'/g)].map(x=>x[1]);
  for(const name of names) await db.exec(await readFile(new URL(`supabase/${name}`,root),'utf8'));
  await db.exec(`create table public.bin_location(location_id uuid primary key default gen_random_uuid(),
    location_name varchar not null,address text not null,latitude numeric not null check(latitude between -90 and 90),
    longitude numeric not null check(longitude between -180 and 180),operating_status varchar not null default 'active'
    check(operating_status in ('active','inactive','maintenance')));
    create table public.smart_bin(bin_id uuid primary key default gen_random_uuid(),location_id uuid not null references public.bin_location,
    bin_code varchar not null unique,fill_level numeric not null default 0 check(fill_level between 0 and 100),
    status varchar not null default 'normal' check(status in ('normal','almost_full','full','offline','maintenance')),
    last_updated timestamptz not null default now());
    grant all on public.smart_bin,public.bin_location to authenticated;
    grant update(fill_level),insert(bin_code) on public.smart_bin to authenticated;`);
  await db.exec(await readFile(new URL('supabase/smart_bin_phase2a_20261104.sql',root),'utf8'));
  for(const [id,role] of [[admin,'admin'],[customer,'customer'],[collector,'collector']]) {
    await q("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())",[id,`${id}@example.invalid`]);
    await q('update public.profiles set role=$2::public.app_role where id=$1',[id,role]);
  }
  await q("insert into public.bin_location values($1,'Hall','Address',2.5,102.8,'active')",[location]);
  await q("insert into public.smart_bin values($1,$2,'BASE-BIN',40,'normal',now()-interval '10 minutes')",[legacyBin,location]);
  const migration=await readFile(new URL('supabase/smart_bin_admin_management_20261110.sql',root),'utf8');
  const rlsFix=await readFile(new URL('supabase/smart_bin_directory_rls_fix_20261110.sql',root),'utf8');
  const rlsFixBody=rlsFix.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,'');

  // Strip only the outer transaction in this LOCAL harness so each scenario can
  // roll back its complete fixture. The reviewed migration itself stays atomic.
  const body=migration.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,'');
  async function mergeRejects(pattern) {
    await rejects(()=>db.exec(body),pattern);
    assert.equal(await scalar("select to_regclass('public.bin_location')::text"),'bin_location');
  }
  await test('migration stops rather than discard unused locations',async()=>{
    await q("insert into public.bin_location(location_name,address,latitude,longitude) values('Unused','Other',2.6,102.9)");
    await mergeRejects(/Unused locations/);
  });
  await test('migration stops when one location has multiple bins',async()=>{
    await q("insert into public.smart_bin(location_id,bin_code) values($1,'SECOND')",[location]);
    await mergeRejects(/multiple bins/);
  });
  await test('migration stops for conflicting previously copied metadata',async()=>{
    await db.exec("alter table public.smart_bin add column address text; update public.smart_bin set address='Conflicting';");
    await mergeRejects(/Conflicting location metadata/);
  });
  await test('migration stops rather than discard an unknown location attribute',async()=>{
    await db.exec("alter table public.bin_location add column owner_note text default 'Keep this';");
    await mergeRejects(/Additional bin_location attributes/);
    assert.equal(await scalar('select owner_note from public.bin_location'),'Keep this');
  });
  for(const [name,sql,pattern] of [
    ['foreign-key dependency',`create table public.qa_reference(id uuid references public.bin_location)`,/Another table references/],
    ['view dependency',`create view public.qa_locations as select * from public.bin_location`,/depend/],
    ['function dependency',`create function public.qa_locations() returns bigint language plpgsql as $$ begin return (select count(*) from public.bin_location);end $$`,/unexpected function/],
    ['monitoring trigger',`create function public.qa_touch() returns trigger language plpgsql as $$ begin new.last_updated=clock_timestamp();return new;end $$;create trigger qa_touch before update on public.smart_bin for each row execute function public.qa_touch()`,/trigger altered/],
  ]) await test(`migration stops for unexpected ${name}`,async()=>{await db.exec(sql);await mergeRejects(pattern);});
  for(const duplicate of ['coordinates','normalized address']) await test(`migration rejects duplicate ${duplicate}`,async()=>{
    const loc=await scalar("insert into public.bin_location(location_name,address,latitude,longitude) values('Second',$1,$2,$3) returning location_id",
      duplicate==='coordinates'?['Other',2.5,102.8]:['  ADDRESS  ',2.6,102.9]);
    await q("insert into public.smart_bin(location_id,bin_code) values($1,'SECOND')",[loc]);
    await mergeRejects(/unique|duplicate|already registered/);
  });
  await test('location-ID text consumers block removal without changing schema',async()=>{
    await db.exec(`create function public.qa_legacy_location() returns text language plpgsql as $$ begin return (select location_id::text from public.smart_bin limit 1);end $$`);
    await mergeRejects(/unexpected function refers to location_id/);
    assert.equal(await scalar('select location_id from public.smart_bin'),location);
  });
  await test('dependent bin-location-ID views block the entire migration',async()=>{
    await db.exec('create view public.qa_legacy_bin_ids as select location_id from public.smart_bin');
    await mergeRejects(/depend/);
    assert.equal(await scalar('select location_id from public.smart_bin'),location);
  });
  await test('unknown UUID consumers stop migration',async()=>{
    await db.exec(`create function public.qa_old_bin() returns text language plpgsql as $$ begin return (select bin_id::text from public.smart_bin limit 1);end $$`);
    await mergeRejects(/unexpected function refers to bin_id/);
  });
  await test('unknown bin reference tables stop migration',async()=>{
    await db.exec('create table public.qa_bin_link(id uuid references public.smart_bin(bin_id))');
    await mergeRejects(/Another table references smart_bin/);
  });
  await test('UUID-dependent views block removal rather than being dropped',async()=>{
    await db.exec('create view public.qa_uuid_bins as select bin_id from public.smart_bin');
    await mergeRejects(/depend/);
    assert.equal(await scalar('select bin_id from public.smart_bin'),legacyBin);
  });
  await test('custom foreign-key delete semantics require explicit review',async()=>{
    await db.exec('alter table smart_bin_private.device drop constraint device_bin_id_fkey; alter table smart_bin_private.device add foreign key(bin_id) references public.smart_bin(bin_id) on delete cascade');
    await mergeRejects(/Custom bin foreign-key semantics/);
  });
  await test('invalid existing codes stop without silently renaming the bin',async()=>{
    await q("update public.smart_bin set bin_code='not a permanent code' where bin_id=$1",[legacyBin]);
    await mergeRejects(/Existing bin codes/);
    assert.equal(await scalar('select bin_code from public.smart_bin'),'not a permanent code');
  });
  await test('unknown operating-state consumers stop migration',async()=>{
    await db.exec(`create function public.qa_old_operating() returns text language plpgsql as $$ begin return (select operating_status from public.smart_bin limit 1);end $$`);
    await mergeRejects(/unexpected function refers to operating_status/);
  });
  await test('custom status checks require review rather than being silently dropped',async()=>{
    await db.exec("alter table public.smart_bin add constraint qa_custom_status check(status<>'full')");
    await mergeRejects(/custom status constraint/);
  });
  await test('equivalent restored enum checks with per-element casts are accepted',async()=>{
    await db.exec(`alter table public.smart_bin add constraint qa_restored_status
      check(status::text=any(array[('normal'::varchar)::text,('almost_full'::varchar)::text,
        ('full'::varchar)::text,('offline'::varchar)::text,('maintenance'::varchar)::text]))`);
    await db.exec(body);
    assert.equal(await scalar('select status from public.smart_bin'),'normal');
  });
  await test('explicit leading-tab correction preserves the bin and mapped history',async()=>{
    await q('update public.smart_bin set bin_code=chr(9)||$1 where bin_id=$2',['SB-JHR-001',legacyBin]);
    await seedHistory();
    const original=(await q('select fill_level,last_updated from public.smart_bin'))[0];
    await db.exec(body);
    assert.equal(await scalar('select bin_code from public.smart_bin'),'SB-JHR-001');
    assert.equal(await scalar('select bin_code from public.disposal_record'),'SB-JHR-001');
    assert.deepEqual((await q('select fill_level,last_updated from public.smart_bin'))[0],original);
    assert.equal(await scalar('select reward_points from public.profiles where id=$1',[customer]),17);
  });
  await test('leading-tab correction stops if the canonical code already exists',async()=>{
    await q('update public.smart_bin set bin_code=chr(9)||$1 where bin_id=$2',['SB-JHR-001',legacyBin]);
    const loc=await scalar("insert into public.bin_location(location_name,address,latitude,longitude) values('Other','Other address',2.6,102.9) returning location_id");
    await q("insert into public.smart_bin(location_id,bin_code) values($1,'SB-JHR-001')",[loc]);
    await mergeRejects(/already in use/);
    assert.equal(await scalar('select bin_code from public.smart_bin where bin_id=$1',[legacyBin]),'\tSB-JHR-001');
  });
  for(const [legacyStatus,legacyOperating,expected] of [
    ['normal','active','normal'],['almost_full','active','almost_full'],['full','active','full'],
    ['offline','active','unavailable'],['maintenance','active','unavailable'],
    ['normal','inactive','unavailable'],['normal','maintenance','unavailable'],
  ]) await test(`legacy ${legacyStatus}/${legacyOperating} maps to ${expected}`,async()=>{
    await q('update public.smart_bin set status=$1 where bin_id=$2',[legacyStatus,legacyBin]);
    await q('update public.bin_location set operating_status=$1 where location_id=$2',[legacyOperating,location]);
    const original=await q('select fill_level,last_updated from public.smart_bin');
    await db.exec(body);
    assert.equal(await scalar('select status from public.smart_bin'),expected);
    assert.deepEqual(await q('select fill_level,last_updated from public.smart_bin'),original);
    assert.equal(await scalar("select count(*) from pg_attribute where attrelid='public.smart_bin'::regclass and attname='operating_status' and not attisdropped"),0);
  });
  await test('an active legacy QR and existing device credential survive conversion',async()=>{
    await actor(null,'service_role');
    const device=await rpc('provision_smart_bin_device',{p_bin_id:legacyBin,p_label:'Before migration'});
    const credentials={p_device_id:device.device_id,p_device_secret:device.device_secret};
    await rpc('smart_bin_device_telemetry',{...credentials,p_sequence:0,p_fill_level:35,p_sampled_at:new Date().toISOString()});
    await actor(customer);const session=await rpc('create_smart_bin_qr_session',{p_bin_id:legacyBin});
    await actor();await db.exec(body);
    await actor(null,'service_role');
    assert.equal((await rpc('verify_smart_bin_qr_session',{...credentials,p_qr_session_id:session.qr_session_id,p_token:session.qr_payload.split(':').at(-1),p_request_id:randomUUID()})).ok,true);
    assert.equal((await rpc('record_smart_bin_disposal',{...credentials,p_qr_session_id:session.qr_session_id,p_event_id:randomUUID()})).ok,true);
    await actor();assert.equal(await scalar('select bin_code from public.disposal_record'),bin);
  });
  await test('history-altering triggers abort and preserve the UUID schema',async()=>{
    await seedHistory();
    await db.exec(`create function public.qa_touch_disposal() returns trigger language plpgsql as $$ begin new.disposed_at=clock_timestamp();return new;end $$;
      create trigger qa_touch_disposal before update on public.disposal_record for each row execute function public.qa_touch_disposal();`);
    await mergeRejects(/trigger altered linked history/);
    assert.equal(await scalar('select bin_id from public.disposal_record'),legacyBin);
  });
  await test('location backfill cannot silently change existing disposal history',async()=>{
    await seedHistory();
    await db.exec(`create function public.qa_backfill_history() returns trigger language plpgsql as $$ begin update public.disposal_record set disposed_at=clock_timestamp();return new;end $$;
      create trigger qa_backfill_history before update on public.smart_bin for each row execute function public.qa_backfill_history();`);
    await mergeRejects(/trigger altered linked history/);
  });
  const secondLocation=await scalar("insert into public.bin_location(location_name,address,latitude,longitude) values('Second hall','Second address',2.7,102.9) returning location_id");
  await q("insert into public.smart_bin(bin_id,location_id,bin_code) values($1,$2,$3)",[legacyOtherBin,secondLocation,otherBin]);
  await seedHistory();await seedHistory(legacyOtherBin);
  const oldBin=(await q('select * from public.smart_bin'))[0];
  const oldLocation=(await q('select * from public.bin_location'))[0];
  const oldSessions=await q('select * from public.qr_code_session');
  const oldDisposals=await q('select * from public.disposal_record');
  const oldDevices=await q('select * from smart_bin_private.device');
  const teammateHash=()=>scalar("select md5(string_agg(prosrc,'' order by oid)) from pg_proc where proname like '%marketplace%' or proname like '%collection%'");
  const oldTeammateHash=await teammateHash();
  const sortRows=rows=>rows.sort((a,b)=>String(a.disposal_id??a.qr_session_id??a.device_id).localeCompare(String(b.disposal_id??b.qr_session_id??b.device_id)));
  const mapHistory=rows=>sortRows(rows.map(({bin_id,...rest})=>({...rest,bin_code:bin_id===legacyBin?bin:otherBin})));
  await db.exec(migration);
  await db.exec(rlsFix);
  const connectionMigration=await readFile(new URL('supabase/smart_bin_admin_connections_20261111.sql',root),'utf8');
  await db.exec(connectionMigration);
  const connectionArgs={p_bin_codes:[bin,otherBin]};
  for(const [name,id,role] of [['customer',customer,'authenticated'],['collector',collector,'authenticated'],['missing identity',null,'authenticated'],['anonymous',null,'anon']]) {
    await test(`connection metadata rejects ${name}`,async()=>{
      await actor(id,role);
      await rejects(()=>rpc('admin_smart_bin_connections',connectionArgs),/administrator|permission denied/);
    });
  }
  await test('connection metadata rejects inactive admin',async()=>{
    await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin);
    await rejects(()=>rpc('admin_smart_bin_connections',connectionArgs),/administrator/);
  });
  for(const codes of [null,[],Array(26).fill(bin),['bad(code)'],[null]]) {
    await test(`connection request validates bounded codes: ${JSON.stringify(codes)}`,async()=>{
      await actor(admin);
      await rejects(()=>rpc('admin_smart_bin_connections',{p_bin_codes:codes}),/1 and 25 valid bin codes/);
    });
  }
  await test('connection projection is read only and omits device credentials and reasons',async()=>{
    const before=await q('select * from public.smart_bin order by bin_code');
    const devicesBefore=await q('select * from smart_bin_private.device order by device_id');
    await actor(admin);await db.exec('set transaction read only');
    const result=await rpc('admin_smart_bin_connections',connectionArgs);
    assert.deepEqual(Object.keys(result).sort(),['connections','server_time']);
    assert.equal(result.connections.length,2);
    for(const row of result.connections) {
      assert.deepEqual(Object.keys(row).sort(),['bin_code','connected_until']);
      assert.equal(row.connected_until,null);
    }
    await actor();
    assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),before);
    assert.deepEqual(await q('select * from smart_bin_private.device order by device_id'),devicesBefore);
  });
  for(const [name,age,revoked] of [['recent',30,false],['expired',91,false],['never connected',null,false],['revoked',30,true],['invalid future',-30,false]]) {
    await test(`connection indicator handles ${name} device`,async()=>{
      await q("insert into smart_bin_private.device(bin_code,label,secret_hash,last_seen_at,revoked_at) values($1,'Disposable test',decode(repeat('00',32),'hex'),case when $2::int is null then null else statement_timestamp()-$2::int*interval '1 second' end,case when $3 then now() else null end)",[bin,age,revoked]);
      await actor(admin);
      const result=await rpc('admin_smart_bin_connections',{p_bin_codes:[bin]});
      assert.equal(result.connections[0].connected_until!==null,name==='recent');
    });
  }
  await test('new connection RPC does not open direct private reads or provisioning',async()=>{
    assert.equal(await scalar("select has_function_privilege('anon','public.admin_smart_bin_connections(text[])','EXECUTE')"),false);
    assert.equal(await scalar("select has_function_privilege('service_role','public.admin_smart_bin_connections(text[])','EXECUTE')"),false);
    await actor(admin);
    await rejects(()=>q('select * from smart_bin_private.device'),/permission denied/);
    await rejects(()=>rpc('provision_smart_bin_device',{p_bin_code:bin,p_label:'Denied'}),/permission denied/);
  });
  await test('merge retires location_id and preserves bin identity, remaining attributes and history',async()=>{
    const merged=(await q('select * from public.smart_bin where bin_code=$1',[bin]))[0];
    for(const [key,value] of Object.entries({...oldBin,...oldLocation})) {
      if(!['location_id','bin_id','operating_status'].includes(key)) assert.deepEqual(merged[key],value,key);
    }
    assert.equal(Object.keys(merged).length,8);
    assert.equal('location_id' in merged,false);assert.equal('bin_id' in merged,false);assert.equal('operating_status' in merged,false);
    assert.equal(merged.bin_code,bin);
    assert.equal(await scalar("select a.attname from pg_constraint c join pg_attribute a on a.attrelid=c.conrelid and a.attnum=any(c.conkey) where c.conrelid='public.smart_bin'::regclass and c.contype='p'"),'bin_code');
    assert.equal(await scalar("select to_regclass('public.bin_location')::text"),null);
    assert.deepEqual(sortRows(await q('select * from public.qr_code_session')),mapHistory(oldSessions));
    assert.deepEqual(sortRows(await q('select * from public.disposal_record')),mapHistory(oldDisposals));
    assert.deepEqual(sortRows(await q('select * from smart_bin_private.device')),mapHistory(oldDevices));
    assert.equal(await scalar('select reward_points from public.profiles where id=$1',[customer]),17);
    assert.equal(await teammateHash(),oldTeammateHash);
  });
  await test('only active authenticated administrators can save a combined bin',async()=>{
    for(const id of [customer,collector]) {await actor(id);await rejects(()=>rpc('admin_save_smart_bin',newBin()),/administrator/);}
    await actor(admin);await rpc('admin_save_smart_bin',newBin());
    await actor();await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin);await rejects(()=>rpc('admin_save_smart_bin',newBin()),/administrator/);
    for(const role of ['anon','service_role']) {await actor(null,role);await rejects(()=>rpc('admin_save_smart_bin',newBin()),/permission denied/);}
  });
  await test('registration and response-loss retry create one unavailable bin and audit once',async()=>{
    const args=newBin();await actor(admin);await rpc('admin_save_smart_bin',args);await rpc('admin_save_smart_bin',args);
    const row=(await q('select * from public.smart_bin where bin_code=$1',[args.p_bin_code]))[0];
    assert.equal(row.status,'unavailable');assert.equal('location_id' in row,false);
    assert.equal(await scalar('select count(*) from public.audit_log where target_id=$1',[args.p_bin_code]),1);
    await actor();assert.equal(await scalar('select count(*) from smart_bin_private.device where bin_code=$1',[args.p_bin_code]),0);
  });
  await test('disable is a single status latch and enable requires healthy telemetry',async()=>{
    const original=(await q('select fill_level,last_updated from public.smart_bin where bin_code=$1',[bin]))[0];
    let expected=await binSnapshot();await actor(admin);
    await rpc('admin_save_smart_bin',editBin(expected,{p_accepting_disposals:false}));
    assert.equal(await scalar('select status from public.smart_bin where bin_code=$1',[bin]),'unavailable');
    await actor();expected=await binSnapshot();await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/Fresh device telemetry/);
    await actor(null,'service_role');
    const d=await rpc('provision_smart_bin_device',{p_bin_code:bin,p_label:'Local enable fixture'});
    const credentials={p_device_id:d.device_id,p_device_secret:d.device_secret};
    await rpc('smart_bin_device_telemetry',{...credentials,p_sequence:0,p_fill_level:75,p_sampled_at:new Date().toISOString()});
    await actor();assert.equal(await scalar('select status from public.smart_bin where bin_code=$1',[bin]),'unavailable');
    const updated=(await q('select fill_level,last_updated from public.smart_bin where bin_code=$1',[bin]))[0];
    await actor(admin);const args=editBin(expected);await rpc('admin_save_smart_bin',args);await rpc('admin_save_smart_bin',args);
    assert.equal(await scalar('select status from public.smart_bin where bin_code=$1',[bin]),'almost_full');
    assert.deepEqual((await q('select fill_level,last_updated from public.smart_bin where bin_code=$1',[bin]))[0],updated);
    assert.equal(await scalar('select count(*) from public.audit_log where target_id=$1',[bin]),2);
  });
  await test('only four canonical status values can be persisted',async()=>{
    for(const value of ['offline','maintenance','inactive','unknown']) {
      await rejects(()=>q('update public.smart_bin set status=$1 where bin_code=$2',[value,bin]),/check constraint/);
    }
  });
  for(const [fill,status] of [[15,'normal'],[70,'almost_full'],[90,'full']]) {
    await test(`enabled telemetry derives ${status} at ${fill} percent`,async()=>{
      await actor(null,'service_role');
      const d=await rpc('provision_smart_bin_device',{p_bin_code:bin,p_label:'Local thresholds'});
      const credentials={p_device_id:d.device_id,p_device_secret:d.device_secret};
      const result=await rpc('smart_bin_device_telemetry',{...credentials,p_sequence:0,p_fill_level:fill,p_sampled_at:new Date().toISOString()});
      assert.equal(result.status,status);
      await actor();const expected=await binSnapshot();await actor(admin);
      await rpc('admin_save_smart_bin',editBin(expected,{p_accepting_disposals:false}));
      await actor(null,'service_role');
      assert.equal((await rpc('smart_bin_device_telemetry',{...credentials,p_sequence:1,p_fill_level:0,p_sampled_at:new Date().toISOString()})).status,'unavailable');
      await actor(customer);await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin}),/unavailable/);
    });
  }
  await test('coordinate move disables the same permanent bin code',async()=>{
    const expected=await binSnapshot();await actor(admin);
    await rpc('admin_save_smart_bin',editBin(expected,{p_latitude:2.7}));
    const row=(await q('select status,bin_code from public.smart_bin where bin_code=$1',[bin]))[0];
    assert.equal(row.status,'unavailable');assert.equal(row.bin_code,bin);
  });
  await test('permanent code cannot be renamed through RPC or privileged table update',async()=>{
    const expected=await binSnapshot();await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected,{p_bin_code:'RENAMED'})),/cannot be changed/);
    await actor();await rejects(()=>q("update public.smart_bin set bin_code='RENAMED' where bin_code=$1",[bin]),/cannot be changed/);
  });
  await test('legacy UUID overloads are removed, not left as alternate identifiers',async()=>{
    assert.equal(await scalar("select to_regprocedure('public.create_smart_bin_qr_session(uuid)')::text"),null);
    assert.equal(await scalar("select to_regprocedure('public.provision_smart_bin_device(uuid,text)')::text"),null);
    for(const t of ['public.smart_bin','public.qr_code_session','public.disposal_record','smart_bin_private.device']) {
      assert.equal(await scalar('select count(*) from pg_attribute where attrelid=$1::regclass and attname=\'bin_id\' and not attisdropped',[t]),0);
    }
  });
  await test('stale combined edits cannot overwrite a concurrent metadata change',async()=>{
    const expected=await binSnapshot();await actor(admin);
    await rpc('admin_save_smart_bin',editBin(expected,{p_location_name:'Updated hall'}));
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected,{p_address:'OVERWRITE'})),/changed/);
    assert.equal(await scalar('select location_name from public.smart_bin where bin_code=$1',[bin]),'Updated hall');
  });
  await test('one place one bin rejects reused code, coordinates and normalized address',async()=>{
    await actor(admin);
    for(const change of [{p_bin_code:'BASE-BIN'},{p_latitude:2.5,p_longitude:102.8},{p_address:'  ADDRESS  '}]) {
      await rejects(()=>rpc('admin_save_smart_bin',{...newBin(),...change}),/unique|duplicate|already registered/);
    }
  });
  await test('server rejects invalid coordinates, empty fields and unknown availability',async()=>{
    await actor(admin);
    for(const change of [{p_latitude:91},{p_longitude:181},{p_bin_code:' '},{p_location_name:''},{p_address:''},{p_accepting_disposals:null}]) {
      await rejects(()=>rpc('admin_save_smart_bin',{...newBin(),...change}),/Provide a bin code/);
    }
  });
  await test('active QR blocks metadata edits and authorized deposits block closing',async()=>{
    const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
    const sid=randomUUID();await q("insert into public.qr_code_session(qr_session_id,customer_id,bin_code,expired_at) values($1,$2,$3,now()+interval '2 minutes')",[sid,cid,bin]);
    const expected=await binSnapshot();await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected,{p_address:'Moved'})),/active QR/);
    await actor();const did=await scalar("insert into smart_bin_private.device(bin_code,label,secret_hash) values($1,'Local fixture',decode(repeat('00',32),'hex')) returning device_id",[bin]);
    await q("update public.qr_code_session set session_status='used',verified_at=now(),verified_device_id=$2,verification_request_id=$3,evidence_deadline=now()+interval '5 minutes' where qr_session_id=$1",[sid,did,randomUUID()]);
    await actor(admin);await rejects(()=>rpc('admin_save_smart_bin',editBin(expected,{p_accepting_disposals:false})),/deposits/);
  });
  await test('RLS reads admit active app roles and reject anonymous and inactive accounts',async()=>{
    for(const id of [admin,customer,collector]) {await actor(id);assert.equal(await scalar('select count(*) from public.smart_bin'),2);}
    await actor();await q("update public.profiles set status='inactive' where id=$1",[customer]);
    await actor(customer);assert.equal(await scalar('select count(*) from public.smart_bin'),0);
    await actor(null,'anon');await rejects(()=>q('select * from public.smart_bin'),/permission denied/);
  });
  await test('authenticated roles cannot bypass checked RPCs with table or column DML',async()=>{
    for(const id of [admin,customer,collector]) {await actor(id);
      for(const sql of ["update public.smart_bin set fill_level=1","update public.smart_bin set address='Bypass'","delete from public.smart_bin","insert into public.smart_bin(bin_code) values('BYPASS')"]) {
        await rejects(()=>q(sql),/permission denied/);
      }
    }
  });
  await test('composite attribution rejects a disposal assigned to the wrong bin code',async()=>{
    const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
    const sid=await scalar("insert into public.qr_code_session(customer_id,bin_code,expired_at) values($1,$2,now()+interval '2 minutes') returning qr_session_id",[cid,bin]);
    const did=await scalar('select device_id from smart_bin_private.device where bin_code=$1 limit 1',[otherBin]);
    await rejects(()=>q('insert into public.disposal_record(customer_id,bin_code,qr_session_id,recorded_by_device_id,device_event_id) values($1,$2,$3,$4,$5)',[cid,otherBin,sid,did,randomUUID()]),/foreign key/);
  });
  await test('audit failure rolls back the whole bin and location change',async()=>{
    await db.exec(`create function public.qa_block_audit() returns trigger language plpgsql as $$ begin raise exception 'QA audit unavailable';end $$;
      create trigger qa_block before insert on public.audit_log for each row execute function public.qa_block_audit();`);
    const expected=await binSnapshot();await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected,{p_address:'Changed'})),/QA audit unavailable/);
    assert.equal(await scalar('select address from public.smart_bin where bin_code=$1',[bin]),'Address');
  });
  await test('metadata edits preserve disposal history and reward balance',async()=>{
    const expected=await binSnapshot();await actor(admin);
    await rpc('admin_save_smart_bin',editBin(expected,{p_location_name:'Renamed hall'}));
    await actor();assert.deepEqual(sortRows(await q('select * from public.disposal_record')),mapHistory(oldDisposals));
    assert.equal(await scalar('select reward_points from public.profiles where id=$1',[customer]),17);
  });
  await test('unexpected monitoring trigger rolls back metadata editing',async()=>{
    await db.exec(`create function public.qa_touch() returns trigger language plpgsql as $$ begin new.last_updated=clock_timestamp();return new;end $$;
      create trigger qa_touch before update on public.smart_bin for each row execute function public.qa_touch();`);
    const expected=await binSnapshot();await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected,{p_location_name:'Altered hall'})),/Monitoring fields changed/);
    assert.equal(await scalar('select bin_code from public.smart_bin where bin_code=$1',[bin]),'BASE-BIN');
  });
  await test('merged availability, telemetry, QR response-loss retry and pending disposal flow',async()=>{
    await actor(null,'service_role');
    const device=await rpc('provision_smart_bin_device',{p_bin_code:bin,p_label:'Local fixture'});
    const credentials={p_device_id:device.device_id,p_device_secret:device.device_secret};
    assert.equal((await rpc('smart_bin_device_telemetry',{...credentials,p_sequence:0,p_fill_level:45,p_sampled_at:new Date().toISOString()})).ok,true);
    await actor();await q("update public.smart_bin set status='unavailable' where bin_code=$1",[bin]);
    await actor(customer);await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin}),/unavailable/);
    await actor();await q("update public.smart_bin set status='normal' where bin_code=$1",[bin]);
    await actor(customer);const session=await rpc('create_smart_bin_qr_session',{p_bin_code:bin});
    await actor(null,'service_role');
    const wrongDevice=await rpc('provision_smart_bin_device',{p_bin_code:otherBin,p_label:'Other bin local fixture'});
    assert.equal((await rpc('verify_smart_bin_qr_session',{p_device_id:wrongDevice.device_id,p_device_secret:wrongDevice.device_secret,p_qr_session_id:session.qr_session_id,p_token:session.qr_payload.split(':').at(-1),p_request_id:randomUUID()})).ok,false);
    const verifyArgs={...credentials,p_qr_session_id:session.qr_session_id,p_token:session.qr_payload.split(':').at(-1),p_request_id:randomUUID()};
    assert.equal((await rpc('verify_smart_bin_qr_session',verifyArgs)).ok,true);
    assert.equal((await rpc('verify_smart_bin_qr_session',verifyArgs)).replayed,true);
    const depositArgs={...credentials,p_qr_session_id:session.qr_session_id,p_event_id:randomUUID()};
    assert.equal((await rpc('record_smart_bin_disposal',depositArgs)).ok,true);
    assert.equal((await rpc('record_smart_bin_disposal',depositArgs)).ok,true);
    await actor();const rows=await q('select * from public.disposal_record where qr_session_id=$1',[session.qr_session_id]);
    assert.equal(rows.length,1);assert.equal(rows[0].disposal_status,'pending');
    assert.equal(await scalar('select reward_points from public.profiles where id=$1',[customer]),17);
  });
  await test('restrictive policy defeats a pre-existing authenticated read-all policy',async()=>{
    await db.exec('drop policy sb_directory_active_role on public.smart_bin; create policy qa_phase1_read_all on public.smart_bin for select to authenticated using(true)');
    await q("update public.profiles set status='inactive' where id=$1",[customer]);
    await actor(customer);assert.equal(await scalar('select count(*) from public.smart_bin'),2);
    await actor();await db.exec(rlsFixBody);
    await actor(customer);assert.equal(await scalar('select count(*) from public.smart_bin'),0);
  });
  await test('deployment role verification runs without writes',async()=>{
    await db.exec('set transaction read only');
    const results=await db.exec(await readFile(new URL('tool/qa/smart_bin_admin_deploy_roles.sql',root),'utf8'));
    assert.equal(results.at(-1).rows[0].role_verification.all_passed,true);
  });
  await test('connection deployment checks exercise roles inside a read-only transaction',async()=>{
    await db.exec('set transaction read only');
    const result=await db.exec(await readFile(new URL('tool/qa/smart_bin_admin_connections_roles.sql',root),'utf8'));
    assert.equal(result.at(-1).rows[0].connection_roles.all_passed,true);
    assert.equal(result.at(-1).rows[0].connection_roles.enforced_read_only,'on');
  });
  await test('reapplying merge preserves the directory and teammate functions',async()=>{
    const before=await q('select * from public.smart_bin');await db.exec(body);
    assert.deepEqual(await q('select * from public.smart_bin'),before);assert.equal(await teammateHash(),oldTeammateHash);
  });
  const manualEnable=await readFile(new URL('supabase/smart_bin_admin_manual_enable_20261111.sql',root),'utf8');
  const otherFunctions=()=>scalar(`select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,''),'|' order by p.oid::regprocedure::text)) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private') and p.oid<>'public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb)'::regprocedure`);
  const untouchedFunctions=await otherFunctions();
  const beforeManualEnable=await q('select * from public.smart_bin order by bin_code');
  await db.exec(manualEnable);
  assert.equal(await otherFunctions(),untouchedFunctions);
  assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),beforeManualEnable);
  for(const [fill,status] of [[0,'normal'],[69.99,'normal'],[70,'almost_full'],[89.99,'almost_full'],[90,'full'],[100,'full']]) {
    await test(`manual enable uses saved ${fill}% without devices or recent readings`,async()=>{
      await q("update public.smart_bin set status='unavailable',fill_level=$1,last_updated=now()-interval '10 days' where bin_code=$2",[fill,bin]);
      const before=(await q('select * from public.smart_bin where bin_code=$1',[bin]))[0];
      const expected=await binSnapshot();
      assert.equal(await scalar('select count(*) from smart_bin_private.device where bin_code=$1 and revoked_at is null',[bin]),0);
      await actor(admin);
      const request=editBin(expected);
      await rpc('admin_save_smart_bin',request);
      await rpc('admin_save_smart_bin',request);
      const after=(await q('select * from public.smart_bin where bin_code=$1',[bin]))[0];
      assert.deepEqual(after,{...before,status});
      const connections=await rpc('admin_smart_bin_connections',{p_bin_codes:[bin]});
      assert.equal(connections.connections[0].connected_until,null);
      assert.equal(await scalar('select count(*) from public.audit_log where target_id=$1',[bin]),1);
      await actor(customer);
      await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin}),/unavailable/i);
    });
  }
  await test('manual enable remains admin-only and keeps direct writes blocked',async()=>{
    const expected=await binSnapshot();
    for(const id of [customer,collector]) {
      await actor(id);
      await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/administrator/);
      await rejects(()=>q("update public.smart_bin set status='normal' where bin_code=$1",[bin]),/permission denied/);
    }
    await actor(null,'service_role');
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/permission denied/);
  });
  await test('manual enable still protects active deposit windows',async()=>{
    await q("update public.smart_bin set status='unavailable' where bin_code=$1",[bin]);
    await q("update public.qr_code_session set closed_at=null,evidence_deadline=now()+interval '2 minutes' where bin_code=$1",[bin]);
    const expected=await binSnapshot();await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/deposits/);
  });
  await test('manual enable retains optimistic locking and audit rollback',async()=>{
    await q("update public.smart_bin set status='unavailable' where bin_code=$1",[bin]);
    const expected=await binSnapshot();
    await q("update public.smart_bin set address='Changed by another admin' where bin_code=$1",[bin]);
    await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/changed/);
    await actor();
    const current=await binSnapshot();
    await db.exec(`create function public.qa_block_manual_audit() returns trigger language plpgsql as $$ begin raise exception 'QA audit unavailable';end $$;create trigger qa_manual_audit before insert on public.audit_log for each row execute function public.qa_block_manual_audit();`);
    await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(current,{p_address:'Changed by another admin'})),/QA audit unavailable/);
    assert.equal(await scalar('select status from public.smart_bin where bin_code=$1',[bin]),'unavailable');
  });
  await test('manual correction can be reapplied without touching data or QR functions',async()=>{
    const before=await q('select * from public.smart_bin order by bin_code');
    await db.exec(manualEnable.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,''));
    assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),before);
    assert.equal(await otherFunctions(),untouchedFunctions);
  });
  await test('manual correction stops for an unexpected existing save function',async()=>{
    const start=manualEnable.indexOf('create or replace function public.admin_save_smart_bin(');
    const end=manualEnable.indexOf('\nend $$;',start)+'\nend $$;'.length;
    await db.exec(manualEnable.slice(start,end).replace('-- Admin enablement','-- Unreviewed change to admin enablement'));
    await rejects(()=>db.exec(manualEnable.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,'')),/Unexpected bin-management function/);
  });
  const connectedEnable=await readFile(new URL('supabase/smart_bin_admin_connected_enable_20261111.sql',root),'utf8');
  const beforeConnectedEnable=await q('select * from public.smart_bin order by bin_code');
  await db.exec(connectedEnable);
  assert.equal(await otherFunctions(),untouchedFunctions);
  assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),beforeConnectedEnable);
  for(const [kind,age,revoked,allowed] of [
    ['missing device',null,false,false],['never connected',null,false,false],
    ['disconnected',91,false,false],['future contact',-30,false,false],
    ['revoked',30,true,false],['connected without fill readings',30,false,true],
  ]) {
    await test(`connected-only enable handles ${kind}`,async()=>{
      await q("update public.smart_bin set status='unavailable',fill_level=75,last_updated=now()-interval '10 days' where bin_code=$1",[bin]);
      if(kind!=='missing device') {
        await q("insert into smart_bin_private.device(bin_code,label,secret_hash,last_seen_at,revoked_at) values($1,'Disposable connection test',decode(repeat('00',32),'hex'),case when $2::int is null then null else clock_timestamp()-$2::int*interval '1 second' end,case when $3 then now() else null end)",[bin,age,revoked]);
      }
      const before=(await q('select * from public.smart_bin where bin_code=$1',[bin]))[0];
      const expected=await binSnapshot();await actor(admin);
      if(allowed) {
        await rpc('admin_save_smart_bin',editBin(expected));
        assert.deepEqual((await q('select * from public.smart_bin where bin_code=$1',[bin]))[0],{...before,status:'almost_full'});
      } else {
        await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/Connect the ESP32/);
        assert.deepEqual((await q('select * from public.smart_bin where bin_code=$1',[bin]))[0],before);
      }
      const connection=await rpc('admin_smart_bin_connections',{p_bin_codes:[bin]});
      assert.equal(connection.connections[0].connected_until!==null,allowed);
      await actor(customer);await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin}),/unavailable/i);
    });
  }
  for(const [fill,status] of [[15,'normal'],[70,'almost_full'],[95,'full']]) {
    await test(`connected-only enable uses saved ${fill}% with old fill timestamp`,async()=>{
      await q("update public.smart_bin set status='unavailable',fill_level=$1,last_updated=now()-interval '10 days' where bin_code=$2",[fill,bin]);
      await q("insert into smart_bin_private.device(bin_code,label,secret_hash,last_seen_at) values($1,'No telemetry required',decode(repeat('00',32),'hex'),clock_timestamp()-interval '30 seconds')",[bin]);
      const before=(await q('select * from public.smart_bin where bin_code=$1',[bin]))[0];
      const expected=await binSnapshot();await actor(admin);
      await rpc('admin_save_smart_bin',editBin(expected));
      assert.deepEqual((await q('select * from public.smart_bin where bin_code=$1',[bin]))[0],{...before,status});
      await actor(customer);await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin}),/unavailable/i);
    });
  }
  await test('a new fill reading cannot replace an ESP32 connection when enabling',async()=>{
    await q("update public.smart_bin set status='unavailable',last_updated=now() where bin_code=$1",[bin]);
    const expected=await binSnapshot();await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/Connect the ESP32/);
  });
  await test('disabling and editing an already enabled bin work while disconnected',async()=>{
    const expected=await binSnapshot();await actor(admin);
    await rpc('admin_save_smart_bin',editBin(expected,{p_location_name:'Updated while disconnected'}));
    await actor();const current=await binSnapshot();await actor(admin);
    await rpc('admin_save_smart_bin',editBin(current,{p_location_name:'Updated while disconnected',p_accepting_disposals:false}));
    assert.equal(await scalar('select status from public.smart_bin where bin_code=$1',[bin]),'unavailable');
  });
  await test('connected-only enable keeps account and direct-write protections',async()=>{
    const expected=await binSnapshot();
    for(const id of [customer,collector]) {
      await actor(id);
      await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/administrator/);
      await rejects(()=>q("update public.smart_bin set status='normal' where bin_code=$1",[bin]),/permission denied/);
    }
    await actor(null,'service_role');await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/permission denied/);
  });
  await test('connected-only correction is idempotent and leaves QR/connection functions unchanged',async()=>{
    const before=await q('select * from public.smart_bin order by bin_code');
    await db.exec(connectedEnable.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,''));
    assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),before);
    assert.equal(await otherFunctions(),untouchedFunctions);
  });
  await archiveDeleteScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin,newBin,editBin,binSnapshot});
  await restoreScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin,editBin,binSnapshot});
  await allFilterScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await sortingScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector});
  await disposalScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await demoScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await connectedDemoScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await itemTypeRewardScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await itemTypeRateScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await simpleRuleScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await ruleDeleteScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await notificationScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await reportScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await autoCodeScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin});
  await uniqueRuleScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector});
  await activationSupportScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector});
  await acceptedItemScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector});
  await clearanceReviewScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector});
  await stationScenarios({db,q,scalar,rpc,actor,rejects,test,root,customer,collector,bin});
  await deleteDependencyScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin,newBin});
  await deviceAssignmentScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin,newBin});
  await actor();
  await db.exec(await readFile(new URL('supabase/smart_bin_disposal_timeout_20261126.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/smart_bin_finish_disposal_grace_20261127.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/smart_bin_customer_ended_history_20261128.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/smart_bin_empty_tray_result_20261128.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/smart_bin_unverified_item_result_20261128.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/smart_bin_cancelled_qr_feedback_20261128.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/smart_bin_expired_qr_feedback_20261128.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/smart_bin_timeout_on_read_20261128.sql',root),'utf8'));
  for (const [scenario, reason, firstCode] of [
    ['cancelled', 'cancelled', 'session_unavailable'],
    ['already expired', 'expired', 'session_unavailable'],
    ['expired on scan', 'expired', 'expired'],
  ]) await test(`a QR ${scenario} reports the rejection only to its owner`, async () => {
    await q('insert into smart_bin_private.intake_bin values($1) on conflict do nothing', [bin]);
    await actor(null, 'service_role');
    const station = await rpc('provision_smart_bin_device', {p_bin_code:bin, p_label:'Rejected QR fixture'});
    const auth = {p_device_id:station.device_id, p_device_secret:station.device_secret};
    await rpc('smart_bin_device_telemetry', {...auth, p_sequence:1,
      p_fill_level:10, p_sampled_at:new Date().toISOString()});
    await actor(customer);
    const qr = await rpc('create_smart_bin_qr_session', {p_bin_code:bin, p_declared_category:null});
    const ref = {p_qr_session_id:qr.qr_session_id};
    const feedback = () => rpc('my_smart_bin_rejected_qr_scanned', ref);
    if (reason === 'cancelled') {
      await rpc('cancel_smart_bin_qr_session', ref);
    } else {
      await actor();
      await q(`update public.qr_code_session
        set created_at=clock_timestamp()-interval '3 minutes', expired_at=clock_timestamp()-interval '1 minute'
        where qr_session_id=$1`, [qr.qr_session_id]);
      if (scenario === 'already expired') {
        await q(`update public.qr_code_session
          set session_status='expired', failure_reason='expired', closed_at=expired_at
          where qr_session_id=$1`, [qr.qr_session_id]);
      }
      await actor(customer);
    }
    assert.equal(await feedback(), false);

    const scan = async token => {
      await actor(null, 'service_role');
      return rpc('verify_smart_bin_intake_qr', {...auth, ...ref,
        p_token:token, p_request_id:randomUUID()});
    };
    assert.equal((await scan('0'.repeat(64))).code, 'invalid_qr');
    await actor(customer);
    assert.equal(await feedback(), false);
    const secret = qr.qr_payload.split(':').at(-1);
    assert.equal((await scan(secret)).code, firstCode);
    assert.equal((await scan(secret)).code, 'session_unavailable');
    await actor(customer);
    assert.equal(await feedback(), true);
    assert.equal(await rpc('my_cancelled_smart_bin_qr_scanned', ref), reason === 'cancelled');
    await actor(collector);
    assert.equal(await feedback(), false);
    await actor(null, 'anon');
    await rejects(feedback, /permission denied/);
    await actor();
    assert.equal(await scalar(`select count(*)::int from smart_bin_private.event
      where qr_session_id=$1 and event_type=$2`, [qr.qr_session_id, `qr.${reason}_scan`]), 1);
    assert.equal(await scalar('select count(*)::int from smart_bin_private.station_command where qr_session_id=$1', [qr.qr_session_id]), 0);
    assert.equal(await scalar('select count(*)::int from public.disposal_record where qr_session_id=$1', [qr.qr_session_id]), 0);
  });
  const timeoutModel=JSON.parse(await readFile(new URL('tool/smart_bin_station/item_model/metadata.json',root),'utf8'));
  async function timeoutSession() {
    await actor();
    await q('insert into smart_bin_private.intake_bin values($1) on conflict do nothing',[bin]);
    const device=async(name,args={})=>{
      await actor(null,'service_role');
      return rpc(name,args);
    };
    const provisioned=await device('provision_smart_bin_device',{p_bin_code:bin,p_label:'Timeout fixture'});
    const auth={p_device_id:provisioned.device_id,p_device_secret:provisioned.device_secret};
    await device('smart_bin_device_telemetry',{...auth,p_sequence:1,p_fill_level:10,p_sampled_at:new Date().toISOString()});
    await actor(customer);
    const qr=await rpc('create_smart_bin_qr_session',{p_bin_code:bin,p_declared_category:null});
    const ref={p_qr_session_id:qr.qr_session_id};
    const owner=async(name,args={})=>{
      await actor(customer);
      const flags=name==='smart_bin_station_state'?{p_include_photo:true,p_include_timeout:true}:{};
      return rpc(name,{...ref,...flags,...args});
    };
    const result=(command,fields={})=>device('smart_bin_station_result',{...auth,...ref,
      p_command_id:command,p_success:true,...fields});
    const claim=()=>device('smart_bin_station_claim',{...auth,...ref});
    const recovery=()=>device('smart_bin_intake_recovery_claim',auth);
    const request=(kind,id=randomUUID(),capture=null)=>owner('smart_bin_station_request',{
      p_kind:kind,p_request_id:id,p_capture_id:capture});
    const moveDeadline=async(seconds)=>{
      await actor();
      await q(`update public.qr_code_session set created_at=clock_timestamp()-interval '6 minutes',
        expired_at=clock_timestamp()-interval '4 minutes',
        verified_at=clock_timestamp()-interval '5 minutes'+$2::int*interval '1 second',
        evidence_deadline=clock_timestamp()+$2::int*interval '1 second' where qr_session_id=$1`,
      [qr.qr_session_id,seconds]);
    };
    assert.equal((await device('verify_smart_bin_intake_qr',{...auth,...ref,p_token:qr.qr_payload.split(':').at(-1),
      p_request_id:randomUUID()})).code,'verified');
    assert.equal((await result((await claim()).command.id)).ok,true);
    return {qr,ref,request,claim,recovery,result,moveDeadline,owner};
  }
  await test('a customer-ended attempt records one unsuccessful disposal after the close succeeds',async()=>{
    const s=await timeoutSession();
    await s.moveDeadline(50);
    const photo=Buffer.from([255,216,255,225,1,2,255,217]).toString('base64');
    for(const label of ['empty_tray','unverified_item']) {
      const capture=randomUUID();
      await s.request('capture',capture);
      assert.equal((await s.claim()).command.id,capture);
      const recognition={label,confidence:0,model_version:timeoutModel.version};
      assert.equal((await s.result(capture,{p_photo_base64:photo,
        p_recognition:JSON.stringify({...recognition,confidence:.8})})).code,'invalid_recognition');
      assert.equal((await s.result(capture,{p_photo_base64:photo,p_recognition:JSON.stringify(recognition)})).ok,true);
      const scan=await s.owner('smart_bin_station_state');
      assert.equal(scan.stage,'item_uncertain');
      assert.equal(scan.detected_item,label);
      assert.equal((await s.request('open_tray',randomUUID(),capture)).code,'invalid_stage');
      const reopen=randomUUID();
      await s.request('open_intake',reopen);
      assert.equal((await s.claim()).command.id,reopen);
      assert.equal((await s.result(reopen)).ok,true);
      assert.equal((await s.owner('smart_bin_station_state')).detected_item,null);
    }
    const failedClose=randomUUID();
    await s.request('end_intake',failedClose);
    assert.equal((await s.claim()).command.id,failedClose);
    assert.equal((await s.result(failedClose,{p_success:false})).ok,true);
    await actor();
    assert.equal(await scalar('select count(*)::int from public.disposal_record where qr_session_id=$1',[s.qr.qr_session_id]),0);
    const close=randomUUID();
    await s.request('end_intake',close);
    assert.equal((await s.claim()).command.id,close);
    assert.equal((await s.result(close)).ok,true);
    assert.equal((await s.result(close)).replayed,true);
    assert.equal((await s.owner('smart_bin_station_state')).stage,'intake_ended');
    await actor();
    assert.deepEqual(await q(`select d.disposal_status,d.item_type,s.failure_reason,
      smart_bin_private.timeout_receipt(s) as timeout from public.disposal_record d
      join public.qr_code_session s using(qr_session_id) where d.qr_session_id=$1`,[s.qr.qr_session_id]),
      [{disposal_status:'rejected',item_type:'unclassified',failure_reason:'intake_ended',timeout:false}]);
    assert.equal(await scalar('select count(*)::int from public.reward_transaction t join public.disposal_record d on t.source_id=d.disposal_id where d.qr_session_id=$1',[s.qr.qr_session_id]),0);
  });
  async function closeDuringFinishingWindow(requestAfterCountdown) {
    const s=await timeoutSession();
    await s.moveDeadline(30);
    const capture=randomUUID();
    await s.request('capture',capture);
    assert.equal((await s.claim()).command.id,capture);
    assert.equal((await s.result(capture,{p_success:false})).ok,true);
    const reopen=randomUUID();
    await s.request('open_intake',reopen);
    assert.equal((await s.claim()).command.id,reopen);
    assert.equal((await s.result(reopen)).ok,true);
    if (requestAfterCountdown) {
      await actor();
      await q("update public.qr_code_session set verified_at=clock_timestamp()-interval '5 minutes 1 second' where qr_session_id=$1",[s.qr.qr_session_id]);
    }
    const close=randomUUID();
    await s.request('end_intake',close);
    assert.equal((await s.claim()).command.id,close);
    if (!requestAfterCountdown) {
      await actor();
      // The acknowledgement is late, but the user requested the close in time.
      await q(`update public.qr_code_session s
        set verified_at=c.created_at-interval '5 minutes'+interval '1 microsecond'
        from smart_bin_private.station_command c where s.qr_session_id=$1 and c.command_id=$2`,
      [s.qr.qr_session_id,close]);
    }
    assert.equal((await s.result(close)).ok,true);
    assert.equal((await s.result(close)).replayed,true);
    assert.equal((await s.owner('smart_bin_station_state')).stage,'intake_ended');
    await actor();
    return s.qr.qr_session_id;
  }
  const reasonFix=await readFile(new URL('supabase/smart_bin_timeout_close_reason_20261129.sql',root),'utf8');
  const reasonFor=id=>scalar('select failure_reason from public.qr_code_session where qr_session_id=$1',[id]);
  async function checkCloseHistory(id,reason) {
    assert.equal(await reasonFor(id),reason);
    assert.deepEqual(await q('select disposal_status from public.disposal_record where qr_session_id=$1',[id]),
      [{disposal_status:'rejected'}]);
    assert.equal(await scalar('select count(*)::int from public.reward_transaction t join public.disposal_record d on t.source_id=d.disposal_id where d.qr_session_id=$1',[id]),0);
    assert.equal(await scalar("select count(*)::int from public.notification where event_key='sb_deposit_missing'"),0);
  }
  await test('existing grace-window closes are corrected without creating another receipt or notice',async()=>{
    const id=await closeDuringFinishingWindow(true);
    assert.equal(await reasonFor(id),'intake_ended');
    await db.exec(reasonFix.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,''));
    await checkCloseHistory(id,'no_disposal_event');
  });
  await db.exec(reasonFix);
  await db.exec(await readFile(new URL('supabase/smart_bin_empty_tray_timeout_20261203.sql',root),'utf8'));
  for (const scenario of ['empty before timeout', 'empty after timeout', 'door reopened after empty scan']) {
    await test(`${scenario} uses the latest confirmed intake state`,async()=>{
      const s=await timeoutSession();
      await s.moveDeadline(20);
      const capture=randomUUID();
      await s.request('capture',capture);
      assert.equal((await s.claim()).command.id,capture);
      if(scenario==='empty after timeout') {
        await actor();
        await q("update public.qr_code_session set verified_at=clock_timestamp()-interval '5 minutes 1 second' where qr_session_id=$1",[s.qr.qr_session_id]);
        assert.equal((await s.owner('smart_bin_station_state')).stage,'capturing');
      }
      const photo=Buffer.from([255,216,255,225,1,2,255,217]).toString('base64');
      const recognition=JSON.stringify({label:'empty_tray',confidence:0,model_version:timeoutModel.version});
      assert.equal((await s.result(capture,{p_photo_base64:photo,p_recognition:recognition})).ok,true);
      if(scenario!=='empty after timeout') {
        const scan=await s.owner('smart_bin_station_state');
        assert.equal(scan.detected_item,'empty_tray');
        await actor();
        assert.equal(await scalar("select evidence_deadline=verified_at+interval '5 minutes' from public.qr_code_session where qr_session_id=$1",[s.qr.qr_session_id]),true);
      }
      if(scenario==='door reopened after empty scan') {
        const reopen=randomUUID();
        await s.request('open_intake',reopen);
        assert.equal((await s.claim()).command.id,reopen);
        assert.equal((await s.result(reopen)).ok,true);
        await s.moveDeadline(-1);
        assert.equal((await s.owner('smart_bin_station_state')).stage,'timeout_end');
        return;
      }
      if(scenario==='empty before timeout') await s.moveDeadline(-1);
      assert.equal((await s.owner('smart_bin_station_state')).stage,'expired');
      assert.deepEqual(await rpc('my_smart_bin_tray_recoveries',{p_include_timeout:true}),[]);
      assert.equal((await s.request('open_intake')).code,'session_closed');
      assert.equal((await s.recovery()).command,null);
      await actor();
      assert.equal(await reasonFor(s.qr.qr_session_id),'no_disposal_event');
      assert.deepEqual(await q('select disposal_status from public.disposal_record where qr_session_id=$1',[s.qr.qr_session_id]),
        [{disposal_status:'rejected'}]);
      assert.equal(await scalar("select count(*)::int from public.notification where event_key='sb_intake_timeout'"),0);
      assert.equal(await scalar("select count(*)::int from smart_bin_private.station_command where qr_session_id=$1 and kind in ('open_intake','end_intake')",[s.qr.qr_session_id]),1);
      await actor(customer);
      assert.ok((await rpc('create_smart_bin_qr_session',{p_bin_code:bin,p_declared_category:null})).qr_session_id);
    });
  }
  await test('a close requested during finishing grace is recorded as a timeout',async()=>{
    const id=await closeDuringFinishingWindow(true);
    await checkCloseHistory(id,'no_disposal_event');
  });
  await test('a close requested before the countdown ends remains a cancellation with a late acknowledgement',async()=>{
    const id=await closeDuringFinishingWindow(false);
    await checkCloseHistory(id,'intake_ended');
  });
  await test('timeout records one failed attempt, blocks use, and only sends a confirmed recovery close',async()=>{
    const s=await timeoutSession();
    await s.moveDeadline(-1);
    await actor(customer);
    await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin,p_declared_category:null}),/timed-out disposal/);
    await actor(collector);
    assert.equal((await rpc('smart_bin_station_state',{
      ...s.ref,p_include_photo:false,p_include_timeout:true,
    })).code,'session_unavailable');
    await actor();
    assert.equal(await scalar('select closed_at from public.qr_code_session where qr_session_id=$1',[s.qr.qr_session_id]),null);
    assert.equal((await s.owner('smart_bin_station_state',{p_include_photo:false})).stage,'timeout_end');
    await actor();
    await rpc('expire_smart_bin_sessions',{});
    await rpc('expire_smart_bin_sessions',{});
    assert.deepEqual(await q('select disposal_status,item_type from public.disposal_record where qr_session_id=$1',[s.qr.qr_session_id]),
      [{disposal_status:'rejected',item_type:'unclassified'}]);
    assert.equal(await scalar("select count(*)::int from public.notification where event_key='sb_intake_timeout'"),1);
    assert.equal((await s.recovery()).command,null);
    assert.equal((await s.owner('smart_bin_station_state')).stage,'timeout_end');
    assert.equal((await rpc('smart_bin_station_state',s.ref)).stage,'expired');
    assert.deepEqual(await rpc('my_smart_bin_tray_recoveries',{}),[]);
    assert.equal((await rpc('my_smart_bin_tray_recoveries',{p_include_timeout:true}))[0].stage,'timeout_end');
    assert.equal((await s.request('capture')).code,'invalid_stage');
    await actor(customer);
    await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin,p_declared_category:null}),/timed-out disposal/);
    const close=randomUUID();
    assert.equal((await s.request('end_intake',close)).stage,'timeout_closing');
    assert.equal((await s.recovery()).command.id,close);
    assert.equal((await s.recovery()).command,null);
    assert.equal((await s.result(close)).ok,true);
    assert.equal((await s.result(close)).replayed,true);
    assert.equal((await s.owner('smart_bin_station_state')).stage,'intake_ended');
    await actor();
    assert.equal(await scalar('select count(*)::int from public.reward_transaction t join public.disposal_record d on t.source_id=d.disposal_id where d.qr_session_id=$1',[s.qr.qr_session_id]),0);
    await actor(customer);
    assert.ok((await rpc('create_smart_bin_qr_session',{p_bin_code:bin,p_declared_category:null})).qr_session_id);
  });
  await test('a claimed scan can finish during grace, and a failed scan allows retrieval before closing',async()=>{
    const s=await timeoutSession();
    await s.moveDeadline(10);
    const capture=randomUUID();
    assert.equal((await s.request('capture',capture)).stage,'capture_requested');
    const claimed=await s.claim();
    assert.ok(Date.parse(claimed.command.expires_at)>Date.now()+20000);
    await actor();
    await q("update public.qr_code_session set verified_at=clock_timestamp()-interval '5 minutes 1 second' where qr_session_id=$1",[s.qr.qr_session_id]);
    assert.equal((await s.owner('smart_bin_station_state')).stage,'capturing');
    assert.equal((await s.request('capture')).code,'session_closed');
    assert.equal((await s.result(capture,{p_success:false})).ok,true);
    await s.moveDeadline(-1);
    assert.equal((await s.owner('smart_bin_station_state')).stage,'timeout_retrieve');
    assert.equal((await s.request('end_intake')).code,'invalid_stage');
    const open=randomUUID();
    assert.equal((await s.request('open_intake',open)).stage,'timeout_opening');
    assert.equal((await s.recovery()).command.id,open);
    assert.equal((await s.result(open)).ok,true);
    assert.equal((await s.owner('smart_bin_station_state')).stage,'timeout_end');
  });
  await test('a scan started earlier than 45 seconds can still be deposited during grace',async()=>{
    const s=await timeoutSession();
    await s.moveDeadline(50);
    const capture=randomUUID();
    await s.request('capture',capture);
    assert.equal((await s.claim()).command.id,capture);
    await actor();
    await q("update public.qr_code_session set verified_at=clock_timestamp()-interval '5 minutes 1 second' where qr_session_id=$1",[s.qr.qr_session_id]);
    const photo=Buffer.from([255,216,255,225,1,2,255,217]).toString('base64');
    const recognition=JSON.stringify({label:'phone_charger',confidence:1,model_version:timeoutModel.version});
    assert.equal((await s.result(capture,{p_photo_base64:photo,p_recognition:recognition})).ok,true);
    assert.equal((await s.owner('smart_bin_station_state')).stage,'item_matched');
    const tray=randomUUID();
    assert.equal((await s.request('open_tray',tray,capture)).stage,'tray_requested');
    assert.equal((await s.claim()).command.id,tray);
    assert.equal((await s.result(tray)).ok,true);
    await actor();
    assert.equal(await scalar('select disposal_status from public.disposal_record where qr_session_id=$1',[s.qr.qr_session_id]),'accepted');
  });
  await test('an unrecognized item can be retrieved during grace and cannot be rescanned or deposited',async()=>{
    const s=await timeoutSession();
    await s.moveDeadline(50);
    const capture=randomUUID();
    await s.request('capture',capture);
    assert.equal((await s.claim()).command.id,capture);
    await actor();
    await q("update public.qr_code_session set verified_at=clock_timestamp()-interval '5 minutes 1 second' where qr_session_id=$1",[s.qr.qr_session_id]);
    const photo=Buffer.from([255,216,255,225,1,2,255,217]).toString('base64');
    const recognition=JSON.stringify({label:'unknown',confidence:0.6,model_version:timeoutModel.version});
    assert.equal((await s.result(capture,{p_photo_base64:photo,p_recognition:recognition})).ok,true);
    assert.equal((await s.owner('smart_bin_station_state')).stage,'item_uncertain');
    assert.equal((await s.request('capture')).code,'session_closed');
    assert.equal((await s.request('open_tray',randomUUID(),capture)).code,'invalid_stage');
    assert.equal((await s.request('open_intake')).stage,'intake_opening');
  });
  await test('an abandoned door stays blocked until a scoped admin inspection is recorded',async()=>{
    const s=await timeoutSession();
    await s.moveDeadline(-1);
    await rpc('expire_smart_bin_sessions',{});
    const args={...s.ref,p_bin_code:bin,p_door_checked:true};
    await actor(customer);
    await rejects(()=>rpc('admin_resolve_smart_bin_intake_timeout',args),/administrator/);
    await actor(admin);
    assert.equal((await rpc('admin_smart_bin_device',{p_bin_code:bin})).intake_recovery_session_id,s.qr.qr_session_id);
    await rejects(()=>rpc('admin_resolve_smart_bin_intake_timeout',{...args,p_door_checked:false}),/door is closed/);
    await rpc('admin_resolve_smart_bin_intake_timeout',args);
    await rpc('admin_resolve_smart_bin_intake_timeout',args);
    assert.equal((await rpc('admin_smart_bin_device',{p_bin_code:bin})).intake_recovery_session_id,null);
    assert.equal((await s.recovery()).command,null);
    await actor();
    assert.equal(await scalar("select count(*)::int from public.audit_log where action='smart_bin.timeout_door_inspected'"),1);
  });
  await test('expiry preserves an unconfirmed physical deposit as pending review and awards no points',async()=>{
    const s=await timeoutSession();
    const capture=randomUUID();
    await s.request('capture',capture);
    await s.claim();
    const photo=Buffer.from([255,216,255,225,1,2,255,217]).toString('base64');
    const recognition=JSON.stringify({label:'phone_charger',confidence:1,model_version:timeoutModel.version});
    assert.equal((await s.result(capture,{p_photo_base64:photo,p_recognition:recognition})).ok,true);
    const tray=randomUUID();
    await s.request('open_tray',tray,capture);
    assert.equal((await s.claim()).command.id,tray);
    await s.moveDeadline(-1);
    await rpc('expire_smart_bin_sessions',{});
    assert.equal(await scalar('select disposal_status from public.disposal_record where qr_session_id=$1',[s.qr.qr_session_id]),'pending');
    assert.equal((await s.owner('smart_bin_station_state')).stage,'review_pending');
    await actor();
    assert.equal(await scalar('select count(*)::int from public.reward_transaction t join public.disposal_record d on t.source_id=d.disposal_id where d.qr_session_id=$1',[s.qr.qr_session_id]),0);
  });
  console.log(`RESULT ${passed} passed; disposable local PostgreSQL only; concurrent connections not tested.`);
}catch(error){console.error('FAIL',error.message);process.exitCode=1;}finally{await db.close();}
