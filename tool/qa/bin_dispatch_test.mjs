// Local native PostgreSQL only. Each run creates its own database on the specified loopback port.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {createRequire} from 'node:module';
import {readFile} from 'node:fs/promises';
import {clearanceDoorScenarios} from './bin_clearance_door_scenarios.mjs';
import {clearanceAnytimeScenarios} from './bin_clearance_anytime_scenarios.mjs';
import {doorBootHomeScenarios} from './bin_door_boot_home_scenarios.mjs';
const port=Number(process.env.ECOCYCLE_TEST_PGPORT);
if(!Number.isInteger(port)||port<1024)throw Error('Set ECOCYCLE_TEST_PGPORT for a local disposable PostgreSQL cluster.');
const {Client}=createRequire(import.meta.url)(process.env.ECOCYCLE_TEST_PG_MODULE||'pg');
const root=new URL('../../',import.meta.url);
const read=p=>readFile(new URL(p,root),'utf8');
const dbName='clearance_qa_'+randomUUID().replaceAll('-','');
const connections=[];
async function connection(database){
  const c=new Client({database,user:'ecoqa',host:'127.0.0.1',port,statement_timeout:20000});
  await c.connect();connections.push(c);return c;
}
const first=async(c,sql,args=[])=>(await c.query(sql,args)).rows[0];
const value=async(c,sql,args=[])=>Object.values(await first(c,sql,args))[0];
const rpc=(c,name,...args)=>value(c,'select public.'+name+'('+args.map((_,i)=>'$'+(i+1)).join(',')+')',args);
async function actor(c,id){
  await c.query('reset role');
  await c.query("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)",[id??'',id?'authenticated':'postgres']);
  if(id)await c.query('set role authenticated');
}
try{
  const master=await connection('postgres');await master.query('create database '+dbName);
  const db=await connection(dbName), left=await connection(dbName),right=await connection(dbName);
  let bootstrap=await read('tool/qa/bootstrap.sql');
  for(const r of ['anon','authenticated','service_role']){
    if(await value(db,'select exists(select 1 from pg_roles where rolname=$1)',[r]))bootstrap=bootstrap.replace(new RegExp('create role '+r+'[^;]*;'),'');
  }
  await db.query(bootstrap);
  async function migrate(name){try{await db.query(await read('supabase/'+name+'.sql'));}catch(e){throw Error(name+': '+e.message,{cause:e});}}
  const base=(await read('tool/qa/database_test.mjs')).match(/const migrations = \[([\s\S]*?)\];/)[1];
  for(const m of base.matchAll(/'([^']+)\.sql'/g))await migrate(m[1]);
  // Original Smart Bin tables are supplied independently by the two subsystems.
  const harness=await read('tool/qa/smart_bin_admin_management_test.mjs');
  const legacy=harness.match(/await db\.exec\(`(create table public\.bin_location[\s\S]*?)`\);/)[1];
  await db.query(legacy);
  for(const name of ['smart_bin_phase2a_20261104','smart_bin_admin_management_20261110','smart_bin_directory_rls_fix_20261110',
    'smart_bin_admin_connections_20261111','smart_bin_admin_manual_enable_20261111','smart_bin_admin_connected_enable_20261111',
    'smart_bin_archive_delete_20261111','smart_bin_restore_20261111','smart_bin_admin_all_filter_20261111','smart_bin_admin_sorting_20261111',
    'feedback_security_20261102','marketplace_feedback_20261102','notification_email_20261102','collector_timetable_20261102',
    'shared_reward_phase3_20261105','collector_planning_20261110','smart_bin_admin_disposals_20261117','reward_tiers_20261105','reward_vouchers_20261105',
    'reward_offer_admin_actions_20261118','smart_bin_notifications_20261118'])await migrate(name);
  const ids={};for(const [name,role] of [['admin','admin'],['one','collector'],['two','collector'],['customer','customer']]){
    const id=ids[name]=randomUUID();
    await db.query("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())",[id,name+'@qa.invalid']);
    await db.query("update public.profiles set role=$2::public.app_role where id=$1",[id,role]);
  }
  async function bin(code,lat,fill){await db.query("insert into public.smart_bin(bin_code,location_name,address,latitude,longitude,fill_level,status) values($1::text,$1::text,$1::text,$2,102.82,$3,'normal')",[code,lat,fill]);}
  await bin('QA-FIRST',2.51,95);
  await migrate('bin_dispatch_20261118');await migrate('bin_dispatch_20261118');
  const count=(sql,args=[])=>value(db,sql,args);
  const task=code=>first(db,'select * from public.bin_clearance where bin_code=$1 order by opened_at desc limit 1',[code]);
  assert.equal(await count('select count(*)::int from public.bin_clearance'),1);
  await bin('QA-SECOND',2.511,50);
  await db.query("update public.smart_bin set fill_level=90 where bin_code='QA-SECOND'");
  await db.query("update public.smart_bin set fill_level=98 where bin_code='QA-SECOND'");
  assert.equal(await count("select count(*)::int from public.notification where recipient_id=$1 and event_key='sb_bin_full'",[ids.admin]),1);
  assert.equal(await count("select count(*)::int from public.bin_clearance where bin_code='QA-SECOND'"),1);
  console.log('PASS installation, rerun, existing full bin, threshold and deduplicated alert/task');
  await db.query("update public.collector set assigned_area='Segamat',vehicle_no='QA1234',availability_status='available'");
  await actor(left,ids.admin);await actor(right,ids.admin);
  const area=await rpc(left,'admin_save_collection_area',JSON.stringify({name:'Segamat',latitude:2.51,longitude:102.82,radius_km:10}));
  const today=await count("select private.kl_today()::text"),day=await count("select (private.kl_today()+1)::text");
  const staff=async id=>count("select collector_id from public.collector where user_id=$1",[id]);
  const a=await staff(ids.one),b=await staff(ids.two),slot='09:00-11:00';
  async function shift(id){return count("insert into public.collector_schedule(collector_id,work_date,time_slot,schedule_status,service_area_id)values($1,$2,$3,'working',$4)returning schedule_id",[id,day,slot,area]);}
  const sa=await shift(a);
  const customer=await count('select customer_id from public.customer where user_id=$1',[ids.customer]);
  async function item(){const id=await count("insert into public.e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id) values($1,'Smartphone','QA','Phone','used','128GB',(select min(reference_id) from public.appraisal_price_reference)) returning item_id",[customer]);await db.query("insert into public.price_appraisal(item_id,estimated_price,appraisal_status,grade,reference_price,rule_version,condition_answers,calculation_breakdown) values($1,500,'estimated','A',600,1,'{}','{}')",[id]);return id;}
  const book=(c,id,date,time=slot)=>value(c,"select public.create_customer_pickup_booking(p_item_id=>$1,p_pickup_address=>'QA only Jalan Segamat',p_pickup_date=>$2,p_pickup_time=>$3,p_pickup_lat=>2.51,p_pickup_lng=>102.82,p_data_removal_confirmed=>true,p_factory_reset_allowed=>true,p_wipe_certificate_requested=>false,p_payout_method=>'cash')",[id,date,time]);
  const client=await connection(dbName);await actor(client,ids.customer);
  await assert.rejects(book(client,await item(),today),/tomorrow/);
  await assert.rejects(rpc(client,'pickup_slot_availability_at',today,2.51,102.82),/tomorrow/);
  await assert.rejects(rpc(client,'pickup_slot_availability',today),/tomorrow/);
  const booking=await book(client,await item(),day);
  await assert.rejects(rpc(client,'change_customer_booking',booking,'reschedule',today,slot),/tomorrow/);
  const x=(await task('QA-FIRST')).task_id,y=(await task('QA-SECOND')).task_id;
  const options=(c,id)=>rpc(c,'bin_clearance_options',id,day);
  assert.equal((await options(left,x)).length,0);
  await assert.rejects(rpc(left,'dispatch_bin_clearance',x,0,sa),/unavailable/);
  console.log('PASS same-day booking and slot query rejected, tomorrow accepted, unassigned booking reserves last place');
  const sb=await shift(b);
  assert.equal((await options(left,x)).length,2);
  async function race(first,second,pattern){
    await left.query('begin');
    try{
      await first();
      const competing=second().then(()=>null,e=>e);
      let blocked=false;
      for(let i=0;i<60&&!blocked;i++){
        blocked=await count('select cardinality(pg_blocking_pids($1))>0',[right.processID]);
        if(!blocked)await new Promise(r=>setTimeout(r,20));
      }
      assert.ok(blocked,'Second PostgreSQL connection actually waited for the first');
      await left.query('commit');
      const err=await competing;assert.match(err?.message??'',pattern);
    }catch(e){await left.query('rollback');throw e;}
  }
  await race(()=>rpc(left,'dispatch_bin_clearance',x,0,sa),()=>rpc(right,'dispatch_bin_clearance',x,0,sb),/changed/);
  assert.equal((await task('QA-FIRST')).schedule_id,sa);
  assert.equal((await options(left,y)).length,0);
  const choice=await rpc(left,'pickup_assignment_options',booking);
  assert.equal(choice.find(r=>r.collector_id===a).eligible,false);
  assert.equal(choice.find(r=>r.collector_id===b).eligible,true);
  await rpc(left,'dispatch_bin_clearance',x,1,null);
  await race(()=>rpc(left,'dispatch_bin_clearance',y,0,sa),()=>rpc(right,'dispatch_bin_clearance',x,2,sa),/unavailable/);
  console.log('PASS two admins/same task and two bins/same shift on independent connections; home assignment avoids bin collector');
  const otherItem=await item();await rpc(left,'dispatch_bin_clearance',y,1,null);
  await actor(right,ids.customer);
  await race(()=>rpc(left,'dispatch_bin_clearance',x,2,sb),()=>book(right,otherItem,day),/booked|capacity|collection service/i);
  assert.equal((await task('QA-FIRST')).schedule_id,sb);
  await assert.rejects(db.query("update public.collector_schedule set schedule_status='off' where schedule_id=$1",[sb]),/clearance/);
  await rpc(left,'admin_decide_booking',booking,'confirm');
  await assert.rejects(rpc(left,'admin_assign_pickup',booking,b),/Smart Bin clearance/);
  await rpc(left,'admin_assign_pickup',booking,a);
  const late='11:00-13:00';
  const spare=await count("insert into public.collector_schedule(collector_id,work_date,time_slot,schedule_status,service_area_id)values($1,$2,$3,'working',$4)returning schedule_id",[b,day,late,area]);
  await actor(left,ids.customer);await actor(right,ids.admin);
  await race(()=>book(left,otherItem,day,late),()=>rpc(right,'dispatch_bin_clearance',y,2,spare),/unavailable/);
  await actor(left,ids.admin);
  console.log('PASS home-first race preserves the unassigned booking, home assignment cannot claim the bin shift');
  const tt=await rpc(left,'collector_timetable_planned',day,day,b);
  assert.ok(tt.entries.some(r=>r.bin_code==='QA-FIRST' && r.bin_task_id===x));
  assert.ok(tt.area_capacity.some(r=>r.time_slot===slot && r.bin_jobs===1 && r.capacity===1 && r.booked===1));
  const employee=await connection(dbName);await actor(employee,ids.one);
  assert.deepEqual(await rpc(employee,'bin_clearance_list','QA-FIRST'),[]);
  await assert.rejects(rpc(employee,'advance_bin_clearance',x,3,'start'),/Assigned collector/);
  await assert.rejects(rpc(client,'bin_clearance_list',null),/Staff/);
  await actor(employee,ids.two);
  await assert.rejects(rpc(employee,'advance_bin_clearance',x,3,'start'),/scheduled day/);
  console.log('PASS concurrent booking vs clearance, timetable, shift edit, ownership and future start guards');
  // Advance the isolated scheduling clock one day without changing the computer date.
  await db.query("create or replace function private.kl_today() returns date language sql stable as $$select date '"+day+"'$$");
  await rpc(employee,'advance_bin_clearance',x,3,'start');
  await assert.rejects(rpc(employee,'advance_bin_clearance',x,3,'start'),/changed/);
  await rpc(employee,'advance_bin_clearance',x,4,'arrive');
  const photo=x+'/test.jpg';
  await assert.rejects(rpc(employee,'advance_bin_clearance',x,5,'report',photo),/Upload a photo/);
  await employee.query("insert into storage.objects(bucket_id,name)values('bin-clearance-proof',$1)",[photo]);
  await rpc(employee,'advance_bin_clearance',x,5,'report',photo);
  assert.equal((await task('QA-FIRST')).status,'awaiting_reading');
  await actor(employee,ids.one);
  assert.equal(await value(employee,"select count(*)::int from storage.objects where bucket_id='bin-clearance-proof' and name=$1",[photo]),0);
  assert.equal(await value(left,"select count(*)::int from storage.objects where bucket_id='bin-clearance-proof' and name=$1",[photo]),1);
  await db.query("update public.smart_bin set fill_level=12 where bin_code='QA-FIRST'");
  assert.equal((await task('QA-FIRST')).status,'awaiting_reading');
  const device=await rpc(db,'provision_smart_bin_device','QA-FIRST','Clearance QA');
  const stamp=await count('select clock_timestamp()::text');
  const tel=await rpc(db,'smart_bin_device_telemetry',device.device_id,device.device_secret??device.secret,1,12,stamp);
  assert.equal(tel.ok,true,JSON.stringify(tel));assert.equal((await task('QA-FIRST')).status,'completed');
  assert.equal(await count("select count(*)::int from public.notification where event_key='sb_clearance_reported' and recipient_id=$1",[ids.admin]),1);
  await rpc(db,'smart_bin_device_telemetry',device.device_id,device.device_secret,2,93,await count('select clock_timestamp()::text'));
  assert.equal(await count("select count(*)::int from public.bin_clearance where bin_code='QA-FIRST' and status='queued'"),1);
  assert.equal(await count("select count(*)::int from public.bin_clearance where bin_code='QA-FIRST' and status='completed'"),1);
  console.log('PASS completed clearance retained, a new fill cycle queues exactly one new job');
  console.log('PASS collector start, arrival, required proof, report alert and verification by authenticated telemetry');
  await migrate('smart_bin_clearance_door_20261121');
  await clearanceDoorScenarios({db,left,right,employee,client,actor,rpc,count,task,ids,a,b,spare,device,bin});
  await clearanceAnytimeScenarios({db,migrate,actor,rpc,count,task,ids,a,area,booking,bin});
  await actor(db,null);
  await migrate('smart_bin_door_boot_home_20261123');
  await doorBootHomeScenarios({db,left,right,client,actor,rpc,count,bin,task,collector:a});
}finally{for(const c of connections.reverse())await c.end();}
