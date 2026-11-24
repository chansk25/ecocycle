import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';
const root=new URL('../../',import.meta.url), db=new PGlite({extensions:{pgcrypto}});
const q=async(sql,args=[]) => (await db.query(sql,args)).rows;
const one=async(sql,args=[]) => (await q(sql,args))[0];
const scalar=async(sql,args=[]) => Object.values(await one(sql,args))[0];
async function actor(id=null,role=id?'authenticated':'postgres') {
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)",[id??'',role]);
  if(role!=='postgres') await db.exec(`set role ${role}`);
}
const rpc=(name,args={})=>scalar(`select public.${name}(${Object.keys(args).map((k,i)=>`${k}=>$${i+1}`).join(',')})`,Object.values(args));
const ids={admin:randomUUID(),a:randomUUID(),b:randomUUID(),customer:randomUUID()};
const slots=['09:00-11:00','11:00-13:00','14:00-16:00','16:00-18:00'];
let a,b,customer,date,today,migration,area,area2; let passed=0;
async function test(name,fn){await actor();await db.exec('begin');try{await fn();passed++;console.log('PASS',name);}finally{await db.exec('rollback');await actor();}}
async function rejects(fn,match){await db.exec('savepoint denial');let error;try{await fn();}catch(e){error=e;}await db.exec('rollback to denial;release denial');assert.ok(error,'Expected denial');assert.match(error.message,match);}
async function plan(id=a,working=slots,day=date,zone=area,fill=false) {
 await actor(ids.admin);const request={collector_id:id,from:day,to:day,mode:'batch',service_area_id:zone,weekdays:[1,2,3,4,5,6,7],slots:working,fill_only:fill,note:'QA plan'};
 const preview=await rpc('admin_plan_collector_schedule',{p_request:request});return {request,preview};
}
async function save(id=a,working=slots,day=date,zone=area,fill=false){const {request,preview}=await plan(id,working,day,zone,fill);return rpc('admin_plan_collector_schedule',{p_request:request,p_publish:true,p_preview_token:preview.preview_token});}
async function book(slot=slots[0],day=date,lat=3.15,lng=101.7){
  await actor();const item=await scalar("insert into public.e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id) values($1,'Smartphone','QA','Phone','used','128GB',(select min(reference_id) from public.appraisal_price_reference)) returning item_id",[customer]);
  await q("insert into public.price_appraisal(item_id,estimated_price,appraisal_status,grade,reference_price,rule_version,condition_answers,calculation_breakdown) values($1,500,'estimated','A',600,1,'{}','{}')",[item]);
  await actor(ids.customer);
  return rpc('create_customer_pickup_booking',{p_item_id:item,p_pickup_address:'QA only, 18 Jalan Maju Kuala Lumpur',p_pickup_date:day,p_pickup_time:slot,p_pickup_lat:lat,p_pickup_lng:lng,p_data_removal_confirmed:true,p_factory_reset_allowed:true,p_wipe_certificate_requested:false,p_payout_method:'cash'});
}
async function assign(booking,collector=a){await actor(ids.admin);await rpc('admin_decide_booking',{p_booking_id:booking,p_action:'confirm'});return rpc('admin_assign_pickup',{p_booking_id:booking,p_collector_id:collector});}
try{
  await db.exec(await readFile(new URL('bootstrap.sql',import.meta.url),'utf8'));
  const original=await readFile(new URL('database_test.mjs',import.meta.url),'utf8');
  const names=[...original.match(/const migrations = \[([\s\S]*?)\];/)[1].matchAll(/'([^']+\.sql)'/g)].map(x=>x[1]);
  for(const name of [...names,'feedback_security_20261102.sql','marketplace_feedback_20261102.sql','notification_email_20261102.sql']) await db.exec(await readFile(new URL(`supabase/${name}`,root),'utf8'));
  for(const [name,id] of Object.entries(ids)) await q("insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values($1,$2,now(),$3)",[id,`${name}@qa.invalid`,JSON.stringify({full_name:name})]);
  await q("update public.profiles set role='admin' where id=$1",[ids.admin]);
  await q("update public.profiles set role='collector' where id=any($1::uuid[])",[[ids.a,ids.b]]);
  await q("update public.collector set vehicle_no='QA1234',assigned_area='Kuala Lumpur',availability_status='unavailable'");
  a=await scalar('select collector_id from public.collector where user_id=$1',[ids.a]);
  b=await scalar('select collector_id from public.collector where user_id=$1',[ids.b]);
  customer=await scalar('select customer_id from public.customer where user_id=$1',[ids.customer]);
  today=await scalar("select to_char(private.kl_today(),'YYYY-MM-DD')");
  date=await scalar("select to_char(private.kl_today()+1,'YYYY-MM-DD')");

  await db.exec(await readFile(new URL('supabase/collector_timetable_20261102.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/shared_reward_phase3_20261105.sql',root),'utf8'));
  const guardBefore=await scalar("select pg_get_functiondef('public.prevent_profile_role_escalation()'::regprocedure)");
  migration=await readFile(new URL('supabase/collector_planning_20261110.sql',root),'utf8');
  await db.exec(migration);await db.exec(migration);
  // This isolated planning fixture predates the Smart Bin notification column.
  await db.exec('alter table public.notification add column if not exists related_code text');
  const links=await readFile(new URL('supabase/notification_schedule_links_20261118.sql',root),'utf8');
  await db.exec(links);await db.exec(links);
  assert.equal(await scalar("select pg_get_functiondef('public.prevent_profile_role_escalation()'::regprocedure)"),guardBefore);
  console.log('PASS migration rerun and shared Reward guard preserved');passed++;
  await actor(ids.admin);
  area=await rpc('admin_save_collection_area',{p_area:{name:'QA Kuala Lumpur',latitude:3.15,longitude:101.7,radius_km:10}});
  area2=await rpc('admin_save_collection_area',{p_area:{name:'QA Segamat',latitude:2.51,longitude:102.82,radius_km:10}});

 await test('preview has no writes; reviewed publish creates the full day',async()=>{
  const {request,preview}=await plan();assert.equal(preview.days_to_publish,1);assert.equal(preview.can_publish,true);
  await actor();assert.equal(await scalar('select count(*) from public.collector_schedule'),0);
  await actor(ids.admin);await rpc('admin_plan_collector_schedule',{p_request:request,p_publish:true,p_preview_token:preview.preview_token});
  await actor();assert.equal(await scalar('select count(*) from public.collector_schedule'),4);
 });
 await test('schedule alert targets the first published date and respects disabled delivery',async()=>{
   await save();
   await actor();
   assert.equal(await scalar("select related_code from public.notification where recipient_id=$1 and event_key='collector_schedule'",[ids.a]),date);
   await q("update public.notification_setting set enabled=false where event_key='collector_schedule'");
   await save(a,[]);
   await actor();
   assert.equal(await scalar("select count(*)::int from public.notification where recipient_id=$1 and event_key='collector_schedule'",[ids.a]),1);
 });
 await test('bulk schedule link skips preserved days and multiple updates to a day remain distinct',async()=>{
   await save();
   const next=await scalar("select to_char($1::date+1,'YYYY-MM-DD')",[date]);
   const {request}=await plan();request.to=next;request.fill_only=true;
   const preview=await rpc('admin_plan_collector_schedule',{p_request:request});
   await rpc('admin_plan_collector_schedule',{p_request:request,p_publish:true,p_preview_token:preview.preview_token});
   await rpc('admin_save_collector_schedule',{p_collector_id:a,p_date:next,p_working_slots:[slots[0]],p_note:'Changed time'});
   await actor();
   const dates=await q("select related_code from public.notification where recipient_id=$1 and event_key='collector_schedule' order by related_code",[ids.a]);
   assert.deepEqual(dates.map(r=>r.related_code),[date,next,next]);
   assert.equal(await scalar("select has_function_privilege('authenticated','private.notify_collector_schedule_date(uuid,date,text,text)','execute')"),false);
 });
 await test('fill-only preserves an explicit rest day',async()=>{
  await save(a,[]);const {preview}=await plan(a,slots,date,area,true);assert.equal(preview.rows[0].action,'preserved');assert.equal(preview.can_publish,false);
 });
 await test('stale preview is refused',async()=>{
  const {request,preview}=await plan();await save(a,[slots[1]]);
  await rejects(()=>rpc('admin_plan_collector_schedule',{p_request:request,p_publish:true,p_preview_token:preview.preview_token}),/Preview again/);
 });
 await test('second collector adds a customer place only after publishing that area and slot',async()=>{
  const capacity=async()=>{await actor(ids.customer);const rows=await rpc('pickup_slot_availability_at',{p_date:date,p_lat:2.51,p_lng:102.82});return rows.map(row=>row.capacity);};
  await save(a,slots,date,area2);
  assert.deepEqual(await capacity(),[1,1,1,1]);
  const {request,preview}=await plan(b,[slots[1]],date,area2);
  assert.deepEqual(await capacity(),[1,1,1,1]);
  await actor(ids.admin);
  await rpc('admin_plan_collector_schedule',{p_request:request,p_publish:true,p_preview_token:preview.preview_token});
  assert.deepEqual(await capacity(),[1,2,1,1]);
 });
 await test('capacity follows map area; wrong area capacity cannot be borrowed',async()=>{
  await save(a,slots,date,area2);await actor(ids.customer);
  const rows=await rpc('pickup_slot_availability_at',{p_date:date,p_lat:3.15,p_lng:101.7});assert.equal(rows[0].capacity,0);assert.equal(rows[0].reason,'No service scheduled');
  await rejects(()=>book(),/No collection service/);
  const outside=await rpc('pickup_slot_availability_at',{p_date:date,p_lat:0,p_lng:0});assert.ok(outside.every(x=>x.reason==='Outside service area'));
 });
 await test('booking saves matched area and rejects overbooking',async()=>{
  await save();const booking=await book();await actor();assert.equal(await scalar('select service_area_id from public.booking_appointment where booking_id=$1',[booking]),area);
  await rejects(()=>book(),/fully booked/);
 });
 await test('one collector cannot cover two areas in the same slot',async()=>{
  await save();await book();await actor(ids.admin);const {preview}=await plan(a,slots,date,area2);assert.equal(preview.can_publish,false);assert.match(preview.rows[0].message,/booked pickups/);
 });
 await test('assigned pickups cannot be removed by daily or bulk edits',async()=>{
  await save();const booking=await book();await assign(booking);const {preview}=await plan(a,[]);assert.match(preview.rows[0].message,/Reassign/);
  await rejects(()=>rpc('admin_save_collector_schedule',{p_collector_id:a,p_date:date,p_working_slots:[],p_note:'Off'}),/Reassign/);
 });
 await test('recommendation prefers fewer tasks; assignment checks slot conflicts',async()=>{
  await save(a);await save(b);const first=await book();await assign(first,a);const second=await book(slots[1]);
  await actor(ids.admin);await rpc('admin_decide_booking',{p_booking_id:second,p_action:'confirm'});
  const options=await rpc('pickup_assignment_options',{p_booking_id:second});assert.equal(options[0].collector_id,b);assert.equal(options[0].recommended,true);
  const third=await book();await actor(ids.admin);await rpc('admin_decide_booking',{p_booking_id:third,p_action:'confirm'});
  await rejects(()=>rpc('admin_assign_pickup',{p_booking_id:third,p_collector_id:a}),/Already assigned/);
 });
 await test('area boundaries cannot silently move published work',async()=>{
  await save();await rejects(()=>rpc('admin_save_collection_area',{p_area:{service_area_id:area,name:'QA Kuala Lumpur',latitude:3.2,longitude:101.7,radius_km:10}}),/published working slots/);
 });
 await test('template saving does not change published days; extension honors overrides and end date',async()=>{
  await save(a,[]);await actor();const end=await scalar("select to_char(private.kl_today()+3,'YYYY-MM-DD')");await actor(ids.admin);
  const weekly=Object.fromEntries([1,2,3,4,5,6,7].map(d=>[String(d),[slots[0]]]));
  await rpc('admin_save_schedule_template',{p_template:{collector_id:a,service_area_id:area,weekly_slots:weekly,effective_from:date,effective_to:end,is_active:true,auto_extend:true}});
  assert.equal((await rpc('collector_timetable_planned',{p_from:date,p_to:end})).entries.length,4);
  assert.equal(await rpc('admin_extend_collection_schedules'),2);assert.equal(await rpc('admin_extend_collection_schedules'),0);
  const timetable=await rpc('collector_timetable_planned',{p_from:date,p_to:end});assert.equal(timetable.entries.filter(e=>e.work_date===date && e.schedule_status==='working').length,0);
  assert.equal(timetable.entries.filter(e=>e.schedule_status==='working').length,2);assert.ok(timetable.entries.every(e=>e.area_name==='QA Kuala Lumpur'));
 });
 await test('customers and collectors cannot edit or read other private plans',async()=>{
  await actor(ids.customer);await rejects(()=>rpc('admin_collection_planning'),/administrator/);
  await actor(ids.a);await rejects(()=>rpc('admin_save_collection_area',{p_area:{}}),/administrator/);
  await rejects(()=>rpc('collector_timetable_planned',{p_from:date,p_to:date,p_collector_id:b}),/Only your own/);
  await rejects(()=>q('select * from public.collector_schedule_template'),/permission denied/);
 });
 await test('reschedule rechecks the same pickup point area',async()=>{
  await save(a,[slots[0]]);await save(b,[slots[1]],date,area2);const booking=await book();await actor(ids.customer);
  await rejects(()=>rpc('change_customer_booking',{p_booking_id:booking,p_action:'reschedule',p_pickup_date:date,p_pickup_time:slots[1]}),/No collection service/);
  await rpc('change_customer_booking',{p_booking_id:booking,p_action:'cancel'});
  assert.equal((await rpc('pickup_slot_availability_at',{p_date:date,p_lat:3.15,p_lng:101.7}))[0].available,1);
 });
 await test('deactivation protects area capacity and shared reward wallet remains readable',async()=>{
  await save(a);await save(b,slots,date,area2);await book();await actor(ids.admin);
  await rejects(()=>rpc('admin_set_user_status',{p_user_id:ids.a,p_active:false}),/capacity for booked/);
  await actor(ids.customer);assert.equal((await rpc('get_reward_wallet')).total_points,0);
 });

 await test('daily job runs without an app login and pauses when disabled',async()=>{
   await actor(ids.admin);const weekly=Object.fromEntries([1,2,3,4,5,6,7].map(d=>[String(d),[slots[0]]]));
   const template={collector_id:a,service_area_id:area,weekly_slots:weekly,effective_from:date,effective_to:date,is_active:true,auto_extend:true};
   await rpc('admin_save_schedule_template',{p_template:template});await actor();
   assert.equal(await scalar('select private.extend_collection_schedules()'),1);
   await actor(ids.admin);await rpc('admin_save_schedule_template',{p_template:{...template,auto_extend:false}});
   await actor();assert.equal(await scalar('select private.extend_collection_schedules()'),0);
 });
 await test('copy previous week preserves existing destination days and copies area',async()=>{
   await actor();const next=await scalar("select to_char(private.kl_today()+8,'YYYY-MM-DD')");
   await save(a,[slots[0]]);await actor(ids.admin);
   const request={collector_id:a,from:next,to:next,mode:'copy',fill_only:true};
   const preview=await rpc('admin_plan_collector_schedule',{p_request:request});assert.equal(preview.days_to_publish,1);
   await rpc('admin_plan_collector_schedule',{p_request:request,p_publish:true,p_preview_token:preview.preview_token});
   const rows=(await rpc('collector_timetable_planned',{p_from:next,p_to:next})).entries;assert.equal(rows[0].service_area_id,area);
   assert.equal((await rpc('admin_plan_collector_schedule',{p_request:request})).rows[0].action,'preserved');
 });

 await test('legacy bookings consume matching area capacity and existing assigned slots can be tagged safely',async()=>{
   await save(a);await save(b,slots,date,area2);const booking=await book();await assign(booking,a);
   await actor();await db.exec('alter table public.booking_appointment disable trigger enforce_slot_capacity');
   await q('update public.booking_appointment set service_area_id=null where booking_id=$1',[booking]);
   await db.exec('alter table public.booking_appointment enable trigger enforce_slot_capacity');
   await q("update public.collector_schedule set service_area_id=null,schedule_source='legacy' where collector_id=$1",[a]);
   assert.equal(await scalar('select private.area_booked($1,$2,$3)',[area,date,slots[0]]),1);
   const wrong=await plan(a,slots,date,area2);assert.equal(wrong.preview.can_publish,false);
   await save(a,slots,date,area);
   await actor(ids.customer);
   const availability=await rpc('pickup_slot_availability_at',{p_date:date,p_lat:3.15,p_lng:101.7});
   assert.equal(availability[0].available,0);
   await rejects(()=>book(),/fully booked/);
 });
 await test('a conflict on one date blocks the entire multi-day publication',async()=>{
   await save();const booking=await book();await assign(booking);
   await actor();const end=await scalar("select to_char(private.kl_today()+2,'YYYY-MM-DD')");await actor(ids.admin);
   const request={collector_id:a,from:date,to:end,mode:'batch',service_area_id:area,weekdays:[1,2,3,4,5,6,7],slots:[],fill_only:false};
   const preview=await rpc('admin_plan_collector_schedule',{p_request:request});
   assert.equal(preview.can_publish,false);assert.equal(preview.rows[1].action,'publish');
   await rejects(()=>rpc('admin_plan_collector_schedule',{p_request:request,p_publish:true,p_preview_token:preview.preview_token}),/Resolve the conflicts/);
   await actor();assert.equal(await scalar('select count(*) from public.collector_schedule where work_date=$1',[end]),0);
 });
 console.log(`RESULT ${passed} passed; isolated PostgreSQL only, no cloud changes.`);
}finally{await db.close();}
