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
let a,b,customer,date,today,migration; let passed=0;
async function test(name,fn){await actor();await db.exec('begin');try{await fn();passed++;console.log('PASS',name);}finally{await db.exec('rollback');await actor();}}
async function rejects(fn,match){await db.exec('savepoint denial');let error;try{await fn();}catch(e){error=e;}await db.exec('rollback to denial;release denial');assert.ok(error,'Expected denial');assert.match(error.message,match);}
async function save(id,working=slots,day=date){await actor(ids.admin);return rpc('admin_save_collector_schedule',{p_collector_id:id,p_date:day,p_working_slots:working,p_note:'QA working hours'});}
async function book(slot=slots[0],day=date){
  await actor();const item=await scalar("insert into public.e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id) values($1,'Smartphone','QA','Phone','used','128GB',(select min(reference_id) from public.appraisal_price_reference)) returning item_id",[customer]);
  await q("insert into public.price_appraisal(item_id,estimated_price,appraisal_status,grade,reference_price,rule_version,condition_answers,calculation_breakdown) values($1,500,'estimated','A',600,1,'{}','{}')",[item]);
  await actor(ids.customer);
  return rpc('create_customer_pickup_booking',{p_item_id:item,p_pickup_address:'QA only, 18 Jalan Maju Kuala Lumpur',p_pickup_date:day,p_pickup_time:slot,p_pickup_lat:3.15,p_pickup_lng:101.7,p_data_removal_confirmed:true,p_factory_reset_allowed:true,p_wipe_certificate_requested:false,p_payout_method:'cash'});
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
  migration=await readFile(new URL('supabase/collector_timetable_20261102.sql',root),'utf8');
  await db.exec(migration);await db.exec(migration);console.log('PASS migration compiles and reruns');passed++;
  await test('no schedule means zero capacity, not one fake place',async()=>{await actor(ids.customer);const rows=await rpc('pickup_slot_availability',{p_date:date});assert.equal(rows.length,4);assert.ok(rows.every(r=>r.capacity===0&&r.available===0));await rejects(()=>book(),/No collection service/);});
  await test('future schedule ignores current Available; pending bookings consume capacity',async()=>{await save(a,[slots[0]]);const booking=await book();await actor(ids.customer);const rows=await rpc('pickup_slot_availability',{p_date:date});assert.equal(rows[0].available,0);await rejects(()=>book(),/fully booked/);await assign(booking);await actor();assert.ok((await one('select schedule_id from public.pickup_task where booking_id=$1',[booking])).schedule_id);});
  await test('unassigned bookings prevent removing last scheduled collector',async()=>{await save(a);await book();await actor(ids.admin);await rejects(()=>save(a,[]),/pending or confirmed/);assert.equal((await rpc('collector_timetable',{p_from:date,p_to:date})).entries.filter(e=>e.schedule_status==='working').length,4);});
  await test('assigned slot protected even when spare collector exists; reassign then edit',async()=>{await save(a);await save(b);const booking=await book();await assign(booking);await rejects(()=>save(a,[]),/Reassign/);await rpc('admin_assign_pickup',{p_booking_id:booking,p_collector_id:b});await save(a,[]);await actor();const task=await one('select t.collector_id,s.collector_id schedule_collector from public.pickup_task t join public.collector_schedule s using(schedule_id) where booking_id=$1',[booking]);assert.equal(task.collector_id,b);assert.equal(task.schedule_collector,b);});
  await test('same collector cannot get two bookings; option explains conflict',async()=>{await save(a);await save(b);const first=await book(),second=await book();await assign(first);await actor(ids.admin);await rpc('admin_decide_booking',{p_booking_id:second,p_action:'confirm'});const options=await rpc('pickup_assignment_options',{p_booking_id:second});assert.equal(options.find(o=>o.collector_id===a).reason,'Already assigned in this slot');await rejects(()=>rpc('admin_assign_pickup',{p_booking_id:second,p_collector_id:a}),/Already assigned/);await rpc('admin_assign_pickup',{p_booking_id:second,p_collector_id:b});});
  await test('start requires Available, respects real date and keeps demo bounded',async()=>{await save(a);const booking=await book();await assign(booking);await actor();const task=await scalar('select pickup_task_id from public.pickup_task where booking_id=$1',[booking]);await actor(ids.a);await rejects(()=>rpc('collector_advance_pickup',{p_pickup_task_id:task,p_next_status:'en_route',p_demo:true}),/Available/);await rpc('update_collector_profile',{p_vehicle_no:'QA1234',p_assigned_area:'KL',p_availability_status:'available'});await rejects(()=>rpc('collector_advance_pickup',{p_pickup_task_id:task,p_next_status:'en_route'}),/Start the journey/);await rpc('collector_advance_pickup',{p_pickup_task_id:task,p_next_status:'en_route',p_demo:true});await actor(ids.admin);await rejects(()=>rpc('admin_assign_pickup',{p_booking_id:booking,p_collector_id:b}),/Confirm|progress/);});
  await test('collector reads only own timetable; customer has no staff access or direct writes',async()=>{await save(a);await save(b);await actor(ids.a);const data=await rpc('collector_timetable',{p_from:date,p_to:date});assert.deepEqual(data.collectors.map(c=>c.collector_id),[a]);assert.ok(data.entries.every(e=>e.collector_id===a));assert.equal(data.capacity.length,0);await rejects(()=>rpc('collector_timetable',{p_from:date,p_to:date,p_collector_id:b}),/own schedule/);await rejects(()=>rpc('admin_save_collector_schedule',{p_collector_id:a,p_date:date,p_working_slots:[],p_note:null}),/administrator/);await actor(ids.customer);assert.equal((await q('select * from public.collector_schedule')).length,0);await rejects(()=>rpc('collector_timetable',{p_from:date,p_to:date}),/Staff/);await rejects(()=>q("update public.collector_schedule set schedule_status='working'"),/permission/);});
  await test('past dates and invalid slots rejected; note and audit saved',async()=>{await actor(ids.admin);await rejects(()=>save(a,['03:00-05:00']),/valid working slots/);await rejects(()=>save(a,[], '2000-01-01'),/next 30 days/);await save(a);await actor();assert.equal(await scalar("select count(*)::int from public.audit_log where action='collector.schedule_changed'"),1);assert.equal(await scalar("select count(*)::int from public.notification where event_key='collector_schedule' and recipient_id=$1",[ids.a]),1);await save(a);await actor();assert.equal(await scalar("select count(*)::int from public.notification where event_key='collector_schedule' and recipient_id=$1",[ids.a]),1);});
  await test('weekly copy changes hours only and transaction rolls back on booked conflict',async()=>{
    await actor();const week=await scalar("select to_char(date_trunc('week',private.kl_today()::timestamp)::date+7,'YYYY-MM-DD')");
    await q("insert into public.collector_schedule(collector_id,work_date,time_slot,schedule_status) select $1,$2::date-7+i,slot,'working' from generate_series(0,6) i,unnest($3::text[]) slot",[a,week,[slots[0]]]);
    await actor(ids.admin);assert.equal(await rpc('admin_copy_collector_week',{p_collector_id:a,p_week_start:week}),7);
    const data=await rpc('collector_timetable',{p_from:week,p_to:week});assert.equal(data.entries.filter(e=>e.schedule_status==='working').length,1);assert.ok(data.entries.every(e=>e.tasks.length===0));
    await save(a,slots,week);const booking=await book(slots[1],week);await assign(booking);await rejects(()=>rpc('admin_copy_collector_week',{p_collector_id:a,p_week_start:week}),/Reassign/);const after=await rpc('collector_timetable',{p_from:week,p_to:week});assert.equal(after.entries.filter(e=>e.schedule_status==='working').length,4);
  });
  await test('reschedule checks target capacity and cancellation releases a place',async()=>{await save(a,[slots[0]]);const booking=await book();await actor(ids.customer);await rejects(()=>rpc('change_customer_booking',{p_booking_id:booking,p_action:'reschedule',p_pickup_date:date,p_pickup_time:slots[1]}),/No collection service/);await rpc('change_customer_booking',{p_booking_id:booking,p_action:'cancel'});assert.equal((await rpc('pickup_slot_availability',{p_date:date}))[0].available,1);});
  await test('deactivation cannot remove promised capacity even before assignment',async()=>{await save(a);await book();await actor(ids.admin);await rejects(()=>rpc('admin_set_user_status',{p_user_id:ids.a,p_active:false}),/capacity for booked/);await save(b);await actor(ids.admin);await rpc('admin_set_user_status',{p_user_id:ids.a,p_active:false});await actor();assert.equal(await scalar('select status from public.profiles where id=$1',[ids.a]),'inactive');});
  console.log(`RESULT ${passed} passed; local PostgreSQL only; no cloud test data.`);
}finally{await db.close();}
