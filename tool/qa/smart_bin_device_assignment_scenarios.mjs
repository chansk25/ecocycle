import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';

export async function deviceAssignmentScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin,newBin}) {
  await actor();
  // Earlier station tests use a four-column read fixture for clearance commands.
  // Replace it with the collector migration's exact table definition now that
  // those tests have completed. Boot guards use their exact existing definition.
  const door=await readFile(new URL('supabase/smart_bin_clearance_door_20261121.sql',root),'utf8');
  await db.exec('drop table smart_bin_private.clearance_door_command');
  await db.exec(door.match(/create table smart_bin_private\.clearance_door_command \([\s\S]*?\n\);/)[0]);
  const boot=await readFile(new URL('supabase/smart_bin_door_boot_home_20261123.sql',root),'utf8');
  await db.exec(boot.match(/create table smart_bin_private\.door_boot_check \([\s\S]*?\n\);/)[0]);
  const migration=await readFile(new URL('supabase/smart_bin_device_assignment_20261125.sql',root),'utf8');
  const tables=['public.smart_bin','public.qr_code_session','public.disposal_record','smart_bin_private.device',
    'smart_bin_private.intake_bin','smart_bin_private.mouse_cycle_reward_bin','smart_bin_private.clearance_anytime_bin',
    'public.audit_log','public.profiles','smart_bin_private.station_command','smart_bin_private.door_boot_check'];
  const snapshot=async()=>Object.fromEntries(await Promise.all(tables.map(async t=>[t,
    await scalar(`select coalesce(jsonb_agg(to_jsonb(r) order by to_jsonb(r)::text),'[]') from ${t} r`)])));
  const before=await snapshot();
  await db.exec(migration);
  const stopConfirmationMigration=await readFile(new URL('supabase/smart_bin_device_stop_confirmation_20261125.sql',root),'utf8');
  await db.exec(stopConfirmationMigration);
  assert.deepEqual(await snapshot(),before,'installation must change no records');
  async function setup(intake=true) {
    await actor(admin);await rpc('admin_save_smart_bin',newBin('MOVE-TARGET'));
    await actor(null,'service_role');
    const d=await rpc('provision_smart_bin_device',{p_bin_code:bin,p_label:'USB station / COM7'});
    await actor();
    if(intake) await q('insert into smart_bin_private.intake_bin values($1)',[bin]);
    await q('update smart_bin_private.device set telemetry_sequence=8,last_seen_at=now()-interval \'5 minutes\',telemetry_fill_level=40,telemetry_sampled_at=now()-interval \'5 minutes\' where device_id=$1',[d.device_id]);
    await actor(admin);
    return {...d,args:{p_device_id:d.device_id,p_from_bin:bin,p_to_bin:'MOVE-TARGET',p_station_stopped:true}};
  }
  const move=d=>rpc('admin_assign_smart_bin_device',d.args);
  await test('recent contact allows immediate reassignment only with an explicit stop confirmation',async()=>{
    const d=await setup();await actor();
    await q("update smart_bin_private.device set last_seen_at=clock_timestamp() where device_id=$1",[d.device_id]);
    await actor(admin);
    for (const value of [false,null]) {
      await rejects(()=>move({...d,args:{...d.args,p_station_stopped:value}}),/Confirm that the station has stopped/);
    }
    const {p_station_stopped,...oldArgs}=d.args;
    await rejects(()=>rpc('admin_assign_smart_bin_device',oldArgs),/does not exist/);
    assert.equal((await move(d)).to_bin,'MOVE-TARGET');
  });
  async function session(d,{closed=true,active=false,deadlineAhead=false}={}) {
    await actor();
    const customerId=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
    const id=randomUUID();
    await q(`insert into public.qr_code_session(qr_session_id,customer_id,bin_code,session_status,declared_category,created_at,expired_at,
      verified_at,verified_device_id,verification_request_id,evidence_deadline,closed_at)
      values($1,$2,$3,$4::text,'computer_mouse',now()-interval '10 minutes',now()+interval '1 minute',
        case when $4::text='used' then now()-interval '9 minutes' end,case when $4::text='used' then $5::uuid end,
        case when $4::text='used' then $6::uuid end,
        case when $4::text='used' then now()+case when $8::boolean then interval '4 minutes' else interval '-4 minutes' end end,
        case when $7 then now()-interval '3 minutes' end)`,[id,customerId,bin,active?'active':'used',d.device_id,randomUUID(),closed,deadlineAhead]);
    await actor(admin);return {id,customerId};
  }
  await test('admin device projection hides credentials and includes only unassigned current targets',async()=>{
    const d=await setup();
    const v=await rpc('admin_smart_bin_device',{p_bin_code:bin});
    assert.equal(v.device.device_id,d.device_id);assert.equal(v.device.label,'USB station / COM7');
    assert.equal(v.device.intake_enabled,true);
    assert.ok(v.targets.some(t=>t.bin_code==='MOVE-TARGET'));assert.ok(!v.targets.some(t=>t.bin_code===bin));
    assert.ok(!JSON.stringify(v).includes('secret'));assert.ok(!JSON.stringify(v).includes(d.device_secret));
    assert.equal((await rpc('admin_smart_bin_device',{p_bin_code:bin,p_search:'%_'})).targets.length,0);
    assert.equal((await rpc('admin_smart_bin_device',{p_bin_code:'MOVE-TARGET'})).device,null);
  });
  await test('reassignment keeps credential and all factual history, moves intake only, requires fresh telemetry',async()=>{
    const d=await setup(),s=await session(d);await actor();
    await q(`insert into public.disposal_record(customer_id,bin_code,qr_session_id,recorded_by_device_id,device_event_id)
      values($1,$2,$3,$4,$5)`,[s.customerId,bin,s.id,d.device_id,randomUUID()]);
    await q('insert into smart_bin_private.mouse_cycle_reward_bin(bin_code,enabled) values($1,true)',[bin]);
    await q('insert into smart_bin_private.clearance_anytime_bin(bin_code) values($1)',[bin]);
    const old=await snapshot();await actor(admin);
    assert.deepEqual(await move(d),{device_id:d.device_id,from_bin:bin,to_bin:'MOVE-TARGET'});
    await actor();const next=await snapshot();
    for(const t of ['public.qr_code_session','public.disposal_record','public.profiles','smart_bin_private.mouse_cycle_reward_bin','smart_bin_private.clearance_anytime_bin']) assert.deepEqual(next[t],old[t],t);
    const dev=await scalar('select to_jsonb(d) from smart_bin_private.device d where device_id=$1',[d.device_id]);
    const prior=old['smart_bin_private.device'].find(r=>r.device_id===d.device_id);
    assert.deepEqual(dev,{...prior,bin_code:'MOVE-TARGET',last_seen_at:null,telemetry_fill_level:null,telemetry_sampled_at:null,telemetry_distance_cm:null});
    assert.equal(await scalar('select count(*) from smart_bin_private.intake_bin where bin_code=$1',[bin]),0);
    assert.equal(await scalar("select count(*) from smart_bin_private.intake_bin where bin_code='MOVE-TARGET'"),1);
    assert.equal(await scalar("select count(*) from public.smart_bin where bin_code in('MOVE-TARGET',$1) and status='unavailable'",[bin]),2);
    const history=await scalar("select details from public.audit_log where action='smart_bin.device_assigned' and target_id='MOVE-TARGET'");
    assert.equal(history.before.bin_code,bin);assert.equal(history.after.bin_code,'MOVE-TARGET');
    assert.ok(!JSON.stringify(history).includes(d.device_secret));
    await actor(null,'service_role');
    assert.equal((await rpc('smart_bin_station_claim',{p_device_id:d.device_id,p_device_secret:d.device_secret,p_qr_session_id:s.id})).code,'unverified_session');
    assert.equal((await rpc('smart_bin_device_telemetry',{p_device_id:d.device_id,p_device_secret:d.device_secret,
      p_sequence:9,p_fill_level:12,p_sampled_at:new Date().toISOString()})).ok,true);
    await actor();assert.equal(Number(await scalar("select fill_level from public.smart_bin where bin_code='MOVE-TARGET'")),12);
    assert.equal(Number(await scalar('select fill_level from public.smart_bin where bin_code=$1',[bin])),40);
  });
  for(const role of ['customer','collector','anon','service_role','inactive_admin']) await test(`${role} cannot read assignments or move a device`,async()=>{
    const d=await setup();await actor();
    if(role==='inactive_admin') await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(role==='customer'?customer:role==='collector'?collector:role==='inactive_admin'?admin:null,
      role==='anon'||role==='service_role'?role:'authenticated');
    await rejects(()=>rpc('admin_smart_bin_device',{p_bin_code:bin}),/administrator|permission denied/);
    await rejects(()=>move(d),/administrator|permission denied/);
  });
  for(const kind of ['occupied','stale','revoked','archived','active QR','unfinished disposal','collection','tray','collection door','boot','audit failure']) await test(`assignment blocks ${kind} and rolls back all changes`,async()=>{
    const d=await setup();await actor();
    let pattern=/./;
    if(kind==='occupied') {await actor(null,'service_role');await rpc('provision_smart_bin_device',{p_bin_code:'MOVE-TARGET',p_label:'Other device'});await actor();pattern=/already has a device/;}
    if(kind==='stale') {d.args.p_from_bin='OLD';pattern=/assignment changed/;}
    if(kind==='revoked') {await q('update smart_bin_private.device set revoked_at=now() where device_id=$1',[d.device_id]);pattern=/assignment changed/;}
    if(kind==='archived') {await q("update public.smart_bin set archived_at=now(),status='unavailable' where bin_code='MOVE-TARGET'");pattern=/current bins/;}
    if(kind==='active QR') {await session(d,{closed:false,active:true});pattern=/active disposal/;}
    if(kind==='unfinished disposal') {await session(d,{closed:false});pattern=/active disposal/;}
    if(kind==='collection') {await q('insert into public.bin_clearance(task_id,bin_code,status) values($1,$2,\'queued\')',[randomUUID(),bin]);pattern=/outstanding collections/;}
    if(kind==='tray') {
      const s=await session(d);await actor();
      await q(`insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at,claimed_at)
        values($1,$2,'capture',now()-interval '2 minutes',now()-interval '1 minute',now()-interval '2 minutes')`,[randomUUID(),s.id]);pattern=/door or tray/;
    }
    if(kind==='collection door') {
      const task=randomUUID();
      await q("insert into public.bin_clearance(task_id,bin_code,status) values($1,$2,'completed')",[task,bin]);
      const collectorId=await scalar('select collector_id from public.collector where user_id=$1',[collector]);
      await q(`insert into smart_bin_private.clearance_door_command(task_id,device_id,collector_id,request_id,kind,expires_at,claimed_at)
        values($1,$2,$3,$4,'close_door',now()-interval '1 minute',now()-interval '2 minutes')`,[task,d.device_id,collectorId,randomUUID()]);pattern=/door or tray/;
    }
    if(kind==='boot') {await q("insert into smart_bin_private.door_boot_check(device_id,boot_id,bin_code,guard_until) values($1,'ABCDEFGHIJKLMNOP',$2,now()+interval '10 seconds')",[d.device_id,bin]);pattern=/door or tray/;}
    if(kind==='audit failure') {
      await db.exec(`create function public.qa_deny_assignment_audit() returns trigger language plpgsql as $$ begin raise exception 'audit unavailable'; end $$;
        create trigger qa_deny_assignment_audit before insert on public.audit_log for each row execute function public.qa_deny_assignment_audit()`);pattern=/audit unavailable/;
    }
    await actor();const old=await snapshot();await actor(admin);
    await rejects(()=>move(d),pattern);await actor();assert.deepEqual(await snapshot(),old);
  });
  await test('stale replay cannot reassign an already moved station',async()=>{
    const d=await setup(false);await actor();await q("insert into smart_bin_private.intake_bin values('MOVE-TARGET')");await actor(admin);
    await move(d);await rejects(()=>move(d),/assignment changed/);
    await actor();assert.equal(await scalar('select count(*) from smart_bin_private.intake_bin where bin_code in($1,\'MOVE-TARGET\')',[bin]),0);
  });
  await test('target search pagination includes every eligible bin without duplicates',async()=>{
    await setup();await actor();
    for(let i=0;i<31;i++) await q(`insert into public.smart_bin(bin_code,location_name,address,latitude,longitude,status)
      values($1,$2,$3,$4,$5,'unavailable')`,[`PAGING-${i}`,`Paging ${String(i).padStart(2,'0')}`,`Paging address ${i}`,10+i/100,110+i/100]);
    await actor(admin);
    const first=await rpc('admin_smart_bin_device',{p_bin_code:bin,p_search:'Paging'});
    const second=await rpc('admin_smart_bin_device',{p_bin_code:bin,p_search:'Paging',p_offset:25});
    assert.equal(first.targets.length,26);assert.equal(second.targets.length,6);
    assert.equal(new Set([...first.targets.slice(0,25),...second.targets].map(t=>t.bin_code)).size,31);
  });
  await test('target search is bounded and validates page settings',async()=>{
    await setup();
    await rejects(()=>rpc('admin_smart_bin_device',{p_bin_code:bin,p_offset:1}),/Refresh the directory/);
    await rejects(()=>rpc('admin_smart_bin_device',{p_bin_code:bin,p_search:'x'.repeat(81)}),/Refresh the directory/);
    await rejects(()=>rpc('admin_assign_smart_bin_device',{p_device_id:randomUUID(),p_from_bin:bin,p_to_bin:bin,p_station_stopped:true}),/different destination/);
  });
  const beforeDeadlines=await snapshot();
  await db.exec(await readFile(new URL('supabase/smart_bin_disposal_deadlines_20261125.sql',root),'utf8'));
  assert.deepEqual(await snapshot(),beforeDeadlines,'deadline installation must change no records');

  for (const kind of ['open_intake','capture','end_intake','open_tray']) {
    await test(`late ${kind} result cannot complete an expired visit`,async()=>{
      const d=await setup(), s=await session(d,{closed:false});await actor();
      const command=randomUUID();
      await q(`insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at,claimed_at)
        values($1,$2,$3,now()-interval '6 minutes',now()-interval '5 minutes',now()-interval '6 minutes')`,[command,s.id,kind]);
      await actor(null,'service_role');
      const reply=await rpc('smart_bin_station_result',{p_device_id:d.device_id,p_device_secret:d.device_secret,
        p_qr_session_id:s.id,p_command_id:command,p_success:true,
        p_photo_base64:kind==='capture'?'/9j/4QEC/9k=':null,p_recognition:null});
      assert.equal(reply.code,'session_closed');
      await rpc('expire_smart_bin_sessions',{});await actor();
      assert.equal(await scalar('select failure_reason from public.qr_code_session where qr_session_id=$1',[s.id]),'no_disposal_event');
      assert.equal(await scalar('select succeeded from smart_bin_private.station_command where command_id=$1',[command]),null);
      assert.equal(await scalar('select count(*) from public.disposal_record where qr_session_id=$1',[s.id]),0);
    });
  }
  await test('active disposal still blocks transfer and late capture can be retaken',async()=>{
    const d=await setup(),s=await session(d,{closed:false,deadlineAhead:true});await actor();
    const command=randomUUID();
    await q(`insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at,claimed_at)
      values($1,$2,'capture',now()-interval '2 minutes',now()-interval '1 minute',now()-interval '2 minutes')`,[command,s.id]);
    await actor(admin);await rejects(()=>move({...d,args:{...d.args,p_hardware_checked:true}}),/Finish the active disposal/);
    await actor(null,'service_role');
    const reply=await rpc('smart_bin_station_result',{p_device_id:d.device_id,p_device_secret:d.device_secret,
      p_qr_session_id:s.id,p_command_id:command,p_success:true,p_photo_base64:'/9j/4QEC/9k=',p_recognition:null});
    assert.equal(reply.code,'session_closed');
    await rpc('expire_smart_bin_sessions',{});await actor();
    assert.equal(await scalar('select closed_at from public.qr_code_session where qr_session_id=$1',[s.id]),null);
    const state=await scalar('select smart_bin_private.station_snapshot(s,false) from public.qr_code_session s where qr_session_id=$1',[s.id]);
    assert.equal(state.stage,'capture_failed');
  });
  await test('expired claimed action permits transfer only after explicit hardware inspection',async()=>{
    const d=await setup(),s=await session(d,{closed:false});await actor();
    const command=randomUUID();
    await q(`insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at,claimed_at)
      values($1,$2,'open_intake',now()-interval '6 minutes',now()-interval '5 minutes',now()-interval '6 minutes')`,[command,s.id]);
    await actor(admin);
    await rejects(()=>move(d),/A disposal action timed out/);
    assert.equal((await move({...d,args:{...d.args,p_hardware_checked:true}})).to_bin,'MOVE-TARGET');
    await actor();
    assert.equal(await scalar('select finished_at from smart_bin_private.station_command where command_id=$1',[command]),null);
    const audit=await scalar("select details->'after'->'inspected_timeout_commands' from public.audit_log where action='smart_bin.device_assigned' and target_id='MOVE-TARGET'");
    assert.deepEqual(audit,[command]);
  });
  await test('late mouse result cannot record a disposal or award points',async()=>{
    const d=await setup(),s=await session(d,{closed:false});await actor();
    const capture=randomUUID(),tray=randomUUID();
    await q(`insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at,claimed_at,finished_at,succeeded,photo,recognition)
      values($1,$2,'capture',now()-interval '8 minutes',now()-interval '7 minutes',now()-interval '8 minutes',now()-interval '8 minutes',true,
        decode('ffd8ffe10102ffd9','hex'),'{"model_version":"bin_item_v2","label":"computer_mouse","confidence":0.98}')`,[capture,s.id]);
    await q(`insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at,claimed_at)
      values($1,$2,'open_tray',now()-interval '6 minutes',now()-interval '5 minutes',now()-interval '6 minutes')`,[tray,s.id]);
    await actor(null,'service_role');
    const reply=await rpc('smart_bin_mouse_drop_result',{p_device_id:d.device_id,p_device_secret:d.device_secret,
      p_qr_session_id:s.id,p_command_id:tray,p_capture_id:capture,p_outcome:'uncertain',p_cycle_confirmed:true});
    assert.equal(reply.code,'session_closed');
    await actor();assert.equal(await scalar('select count(*) from public.disposal_record where qr_session_id=$1',[s.id]),0);
  });
}
