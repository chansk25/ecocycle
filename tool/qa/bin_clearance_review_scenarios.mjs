import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';

export async function clearanceReviewScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,collector,customer}) {
  await actor();
  await db.exec(await readFile(new URL('supabase/collector_timetable_20261102.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/collector_planning_20261110.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/bin_dispatch_20261118.sql',root),'utf8'));
  const latest=async code=>(await q('select * from public.bin_clearance where bin_code=$1 order by opened_at desc limit 1',[code]))[0];
  async function bin(fill) {
    const code=('QA-'+randomUUID().slice(0,12)).toUpperCase();
    await q("insert into public.smart_bin(bin_code,location_name,address,latitude,longitude,fill_level,status) values($1,'Review bin','Test address',2.51,102.82,$2,'full')",[code,fill]);
    return code;
  }
  async function assigned() {
    const code=await bin(95),task=await latest(code);
    await q("update public.collector set vehicle_no='QA1234',assigned_area='QA review',availability_status='available' where user_id=$1",[collector]);
    await actor(admin);const area=await scalar('select public.admin_save_collection_area($1)',[JSON.stringify({name:'Review '+randomUUID(),latitude:2.51,longitude:102.82,radius_km:1})]);
    await actor();const day=await scalar("select (private.kl_today()+29)::text");
    const shift=await scalar("insert into public.collector_schedule(collector_id,service_area_id,work_date,time_slot,schedule_status) values((select collector_id from public.collector where user_id=$1),$2,$3,'09:00-11:00','working') returning schedule_id",[collector,area,day]);
    await actor(admin);await rpc('dispatch_bin_clearance',{p_task:task.task_id,p_revision:task.revision,p_schedule:shift});
    await actor();return {code,day,task:await latest(code),shift};
  }
  await test('review: almost full 70-89 does not currently queue a clearance; 90 does',async()=>{
    const code=await bin(80);assert.equal(await latest(code),undefined);
    await q('update public.smart_bin set fill_level=90 where bin_code=$1',[code]);assert.equal((await latest(code)).status,'queued');
    await q('update public.smart_bin set fill_level=95 where bin_code=$1',[code]);
    assert.equal(await scalar('select count(*) from public.bin_clearance where bin_code=$1',[code]),1);
  });
  await test('review: queued clearance closes below 70 and history remains',async()=>{
    const code=await bin(95);await q('update public.smart_bin set fill_level=10 where bin_code=$1',[code]);
    assert.equal((await latest(code)).status,'cancelled');
  });
  await test('review: assignment reserves a shift and stale revisions cannot overwrite it',async()=>{
    const data=await assigned();assert.equal(data.task.status,'assigned');assert.equal(data.task.schedule_id,data.shift);
    await actor(admin);await rejects(()=>rpc('dispatch_bin_clearance',{p_task:data.task.task_id,p_revision:0,p_schedule:null}),/changed/);
    await actor();assert.equal((await latest(data.code)).schedule_id,data.shift);
  });
  await test('review: customers cannot access staff tasks or assign a collector',async()=>{
    const data=await assigned();await actor(customer);
    await rejects(()=>rpc('bin_clearance_list',{p_bin:null}),/Staff access/);
    await rejects(()=>rpc('dispatch_bin_clearance',{p_task:data.task.task_id,p_revision:data.task.revision,p_schedule:null}),/Admin access/);
  });
  await test('review: collector start, arrival, proof and trusted sensor completion',async()=>{
    const data=await assigned();const advance=(revision,action,photo=null)=>rpc('advance_bin_clearance',{p_task:data.task.task_id,p_revision:revision,p_action:action,p_photo:photo});
    await actor(collector);await rejects(()=>advance(1,'start'),/scheduled day/);
    await actor();await db.exec(`create or replace function private.kl_today() returns date language sql stable as $$select date '${data.day}'$$`);
    await actor(collector);await advance(1,'start');await advance(2,'arrive');
    const photo=data.task.task_id+'/review.jpg';await rejects(()=>advance(3,'report',photo),/Upload a photo/);
    await actor();await q("insert into storage.objects(bucket_id,name) values('bin-clearance-proof',$1)",[photo]);
    await actor(collector);await advance(3,'report',photo);
    await actor();assert.equal((await latest(data.code)).status,'awaiting_reading');
    await q('update public.smart_bin set fill_level=12 where bin_code=$1',[data.code]);
    assert.equal((await latest(data.code)).status,'awaiting_reading');
    const device=await rpc('provision_smart_bin_device',{p_bin_code:data.code,p_label:'Local review only'});
    const stamp=await scalar('select clock_timestamp()::text');
    const result=await scalar('select public.smart_bin_device_telemetry($1,$2,$3,$4,$5)',[device.device_id,device.device_secret,1,12,stamp]);
    assert.equal(result.ok,true);assert.equal((await latest(data.code)).status,'completed');
  });
}
