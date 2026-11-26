import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {mouseRewardScenarios} from './smart_bin_mouse_reward_scenarios.mjs';
import {intakeDoorScenarios} from './smart_bin_intake_door_scenarios.mjs';

export async function stationScenarios({db,q,scalar,rpc,actor,rejects,test,root,customer,collector,bin}) {
  await actor();
  await db.exec(await readFile(new URL('supabase/smart_bin_station_20261121.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/smart_bin_station_distance_20261121.sql',root),'utf8'));
  const jpeg=Buffer.from([255,216,255,225,1,2,255,217]).toString('base64');
  async function deviceCall(name,args) {
    await actor(null,'service_role');
    return rpc(name,args);
  }
  async function customerCall(name,args) {
    await actor(customer);
    return rpc(name,args);
  }
  await test('ultrasonic distance and fill commit as one fresh, replay-safe sample; legacy data clears distance',async()=>{
    const device=await deviceCall('provision_smart_bin_device',{p_bin_code:bin,p_label:'Distance fixture'});
    const sampledAt=new Date().toISOString();
    const sample={p_device_id:device.device_id,p_device_secret:device.device_secret,
      p_sequence:8,p_fill_level:60,p_sampled_at:sampledAt};
    const submit=(changes={})=>deviceCall('smart_bin_device_telemetry',{...sample,...changes});
    async function stored(){
      await actor();
      return scalar(`select jsonb_build_array(d.telemetry_sequence,d.telemetry_distance_cm,
        d.telemetry_fill_level,b.fill_level,b.last_updated) from smart_bin_private.device d
        join public.smart_bin b using (bin_code) where device_id=$1`,[device.device_id]);
    }
    assert.equal((await submit({p_distance_cm:34.6})).replayed,false);
    const first=await stored();
    assert.deepEqual(first.slice(0,4),[8,34.6,60,60]);
    assert.equal((await submit({p_distance_cm:34.6})).replayed,true);
    assert.equal((await submit({p_distance_cm:35})).code,'telemetry_conflict');
    assert.equal((await submit()).code,'telemetry_conflict');
    assert.equal((await submit({p_sequence:7,p_distance_cm:3})).code,'stale_telemetry');
    assert.equal((await submit({p_sequence:9,p_distance_cm:3,p_sampled_at:new Date(Date.now()-65000).toISOString()})).code,'stale_telemetry');
    assert.equal((await submit({p_sequence:9,p_distance_cm:400.1})).code,'invalid_telemetry');
    assert.equal((await submit({p_sequence:9,p_distance_cm:1.99})).code,'invalid_telemetry');
    assert.equal((await submit({p_sequence:9,p_distance_cm:2,p_device_secret:'f'.repeat(64)})).code,'unauthorized');
    assert.deepEqual(await stored(),first);
    assert.equal((await submit({p_sequence:9,p_fill_level:20})).replayed,false);
    assert.deepEqual((await stored()).slice(0,4),[9,null,20,20]);
    assert.equal((await submit({p_sequence:9,p_fill_level:20})).replayed,true);
    assert.equal((await submit({p_distance_cm:34.6})).code,'stale_telemetry');
    assert.equal((await submit({p_sequence:10,p_distance_cm:400})).replayed,false);
    assert.equal((await submit({p_sequence:11,p_distance_cm:2})).replayed,false);
    assert.deepEqual((await stored()).slice(0,4),[11,2,60,60]);
    for (const role of ['authenticated','anon']) {
      await actor(role==='authenticated'?customer:null,role);
      await rejects(()=>rpc('smart_bin_device_telemetry',{...sample,p_distance_cm:25}),/permission denied/);
      await rejects(()=>q('select telemetry_distance_cm from smart_bin_private.device'),/permission denied/);
    }
  });
  const categoryMigration=await readFile(new URL('supabase/smart_bin_qr_declared_category_20261122.sql',root),'utf8');
  async function stationDevice() {
    const d=await deviceCall('provision_smart_bin_device',{p_bin_code:bin,p_label:'Local station'});
    const auth={p_device_id:d.device_id,p_device_secret:d.device_secret};
    await deviceCall('smart_bin_device_telemetry',{...auth,p_sequence:1,p_fill_level:10,p_sampled_at:new Date().toISOString()});
    return auth;
  }
  await test('legacy unscanned hardware QR still verifies after the category migration',async()=>{
    const auth=await stationDevice();
    const legacy=await customerCall('create_smart_bin_qr_session',{p_bin_code:bin});
    await actor();
    await db.exec(categoryMigration.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,''));
    const verified=await deviceCall('verify_smart_bin_qr_session',{...auth,p_qr_session_id:legacy.qr_session_id,
      p_token:legacy.qr_payload.split(':').at(-1),p_request_id:randomUUID()});
    assert.equal(verified.ok,true);
    assert.equal(verified.declared_category,null);
    await actor();
    const newWithoutCategory=`insert into public.qr_code_session(customer_id,bin_code,expired_at,is_demo)
      select customer_id,bin_code,clock_timestamp()+interval '2 minutes',$2 from public.qr_code_session
      where qr_session_id=$1 returning declared_category`;
    await rejects(()=>q(newWithoutCategory,[legacy.qr_session_id,false]),/must declare/);
    assert.equal(await scalar(newWithoutCategory,[legacy.qr_session_id,true]),null);
  });
  await actor();
  await db.exec(categoryMigration);
  async function session(category='computer_mouse') {
    const auth=await stationDevice();
    const qr=await customerCall('create_smart_bin_qr_session',{p_bin_code:bin,p_declared_category:category});
    const ref={p_qr_session_id:qr.qr_session_id};
    const verify=()=>deviceCall('verify_smart_bin_qr_session',{...auth,...ref,p_token:qr.qr_payload.split(':').at(-1),p_request_id:randomUUID()});
    return {
      id:qr.qr_session_id,ref,auth,verify,
      state:(photo=true)=>customerCall('smart_bin_station_state',{...ref,p_include_photo:photo}),
      request:(kind,id=randomUUID())=>customerCall('smart_bin_station_request',{...ref,p_kind:kind,p_request_id:id}),
      claim:()=>deviceCall('smart_bin_station_claim',{...auth,...ref}),
      result:(id,success,photo=null,recognition)=>deviceCall('smart_bin_station_result',{...auth,...ref,p_command_id:id,p_success:success,p_photo_base64:photo,
        ...(recognition ? {p_recognition:JSON.stringify(recognition)} : {})}),
    };
  }
  await test('issue, refresh and scan preserve the declared category on each QR session',async()=>{
    const auth=await stationDevice();
    const issue=category=>customerCall('create_smart_bin_qr_session',{p_bin_code:bin,p_declared_category:category});
    const scan=(qr, requestId=randomUUID(), token=qr.qr_payload.split(':').at(-1))=>
      deviceCall('verify_smart_bin_qr_session',{...auth,p_qr_session_id:qr.qr_session_id,p_token:token,p_request_id:requestId});
    const mouse=await issue('computer_mouse');
    assert.equal(mouse.declared_category,'computer_mouse');
    assert.match(mouse.qr_payload,new RegExp(`^ecocycle:disposal:v1:${mouse.qr_session_id}:[0-9a-f]{64}$`));
    await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin}),/Update EcoCycle/);
    for(const category of [null,'','usb_cable']) await rejects(()=>issue(category),/Choose Computer mouse or Phone charger/);
    assert.equal(await scalar('select session_status from public.qr_code_session where qr_session_id=$1',[mouse.qr_session_id]),'active');
    await rejects(()=>q('update public.qr_code_session set declared_category=$1 where qr_session_id=$2',['phone_charger',mouse.qr_session_id]),/permission denied/);
    await actor();
    await rejects(()=>q('update public.qr_code_session set declared_category=$1 where qr_session_id=$2',['phone_charger',mouse.qr_session_id]),/cannot change/);
    await q("update public.qr_code_session set created_at=clock_timestamp()-interval '10 seconds' where qr_session_id=$1",[mouse.qr_session_id]);
    const charger=await issue('phone_charger');
    assert.notEqual(charger.qr_session_id,mouse.qr_session_id);
    assert.equal(charger.declared_category,'phone_charger');
    assert.deepEqual(await scalar('select jsonb_build_array(declared_category,session_status,failure_reason) from public.qr_code_session where qr_session_id=$1',[mouse.qr_session_id]),['computer_mouse','failed','replaced']);
    for(const invalid of [await scan(mouse),await scan(charger,randomUUID(),'f'.repeat(64))]) {
      assert.equal(invalid.ok,false);
      assert.equal(Object.hasOwn(invalid,'declared_category'),false);
    }
    const request=randomUUID();
    const first=await scan(charger,request);
    assert.equal(first.actuate,true);
    assert.equal(first.declared_category,'phone_charger');
    const replay=await scan(charger,request);
    assert.equal(replay.actuate,false);
    assert.equal(replay.declared_category,'phone_charger');
    for(const role of ['anon','service_role']) {
      await actor(null,role);
      await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin,p_declared_category:'computer_mouse'}),/permission denied/);
    }
    await actor(collector);
    await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin,p_declared_category:'computer_mouse'}),/Active customer/);
  });
  const aiSql=await readFile(new URL('supabase/smart_bin_tray_recognition_20261122.sql',root),'utf8');
  await test('deployment never releases an old photo-only motor request still awaiting claim',async()=>{
    const s=await session(); await s.verify();
    const cap=randomUUID(); await s.request('capture',cap); await s.claim(); await s.result(cap,true,jpeg);
    await s.request('open_tray');
    await actor(); await db.exec(aiSql.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,''));
    assert.equal((await s.claim()).command,null);
  });
  await actor(); await db.exec(aiSql);
  await db.exec(await readFile(new URL('supabase/smart_bin_recognition_threshold_20261125.sql',root),'utf8'));
  const deployedModel=JSON.parse(await readFile(new URL('tool/smart_bin_station/item_model/metadata.json',root),'utf8'));
  const {computer_mouse:mouseFloor,phone_charger:chargerFloor}=deployedModel.minimum_probability;
  const mouse={model_version:deployedModel.version,label:'computer_mouse',confidence:1};
  await test('unknowns, mismatches and unscored legacy results require another capture of this session',async()=>{
    const s=await session(); await s.verify();
    for (const [recognition,stage] of [[undefined,'item_uncertain'],[{...mouse,label:'unknown'},'item_uncertain'],
      [{...mouse,confidence:mouseFloor-0.001},'item_uncertain'],[{...mouse,label:'phone_charger'},'item_mismatch']]) {
      const id=randomUUID();
      assert.equal((await s.request('capture',id)).stage,'capture_requested');
      assert.equal((await s.claim()).command.id,id);
      for (const wrong of [{...mouse,model_version:'unregistered'}, {...mouse,label:'anything'},
        {...mouse,confidence:'1'}, {...mouse,confidence:1.1}, {...mouse,allow_tray:true}]) {
        assert.equal((await s.result(id,true,jpeg,wrong)).code,'invalid_recognition');
      }
      assert.equal((await s.result(id,true,jpeg,recognition)).ok,true);
      assert.equal((await s.result(id,true,jpeg,mouse)).code,'result_conflict');
      const state=await s.state();
      assert.equal(state.stage,stage);
      assert.equal(state.capture_id,id);
      assert.equal((await s.request('open_tray')).code,'invalid_stage');
      assert.equal((await s.claim()).command,null);
    }
    const last=randomUUID();
    await s.request('capture',last);
    const pending=await s.state(); assert.equal(pending.capture_id,last); assert.equal(pending.photo_base64,null);
    await s.claim(); await s.result(last,true,jpeg,{...mouse,confidence:mouseFloor});
    await s.request('open_tray'); assert.equal((await s.claim()).command.capture_id,last);
    await actor();
    assert.equal(await scalar('select count(*)::integer from public.disposal_record where qr_session_id=$1',[s.id]),0);
    await actor(customer);
    await rejects(()=>rpc('smart_bin_station_result',{...s.ref,...s.auth,p_command_id:last,p_success:true,
      p_photo_base64:jpeg,p_recognition:JSON.stringify(mouse)}),/permission denied/);
  });
  await test('charger requires its own validated confidence floor and an explicit positive prediction',async()=>{
    const s=await session('phone_charger'); await s.verify();
    for(const [label,confidence,stage] of [['phone_charger',chargerFloor-0.001,'item_uncertain'],
      ['unknown',1,'item_uncertain'],['computer_mouse',mouseFloor-0.001,'item_uncertain'],
      ['computer_mouse',mouseFloor,'item_mismatch'],['phone_charger',chargerFloor,'item_matched']]) {
      const id=randomUUID(); await s.request('capture',id); await s.claim();
      assert.equal((await s.result(id,true,jpeg,{...mouse,label,confidence})).ok,true);
      assert.equal((await s.state()).stage,stage);
      if(stage==='item_matched') {
        assert.equal((await s.request('open_tray')).stage,'tray_requested');
        assert.equal((await s.claim()).command.capture_id,id);
      } else {
        assert.equal((await s.request('open_tray')).code,'invalid_stage');
        assert.equal((await s.claim()).command,null);
      }
    }
  });
  await test('real QR, accepted capture followed by explicit tray command, private photo, no disposal',async()=>{
    const s=await session();
    assert.equal((await s.state()).code,'session_unavailable');
    assert.equal((await s.request('capture')).ok,false);
    assert.equal((await s.verify()).declared_category,'computer_mouse');
    assert.equal((await s.state()).stage,'ready');
    assert.equal((await s.claim()).command,null);
    assert.equal((await s.request('open_tray')).code,'invalid_stage');
    const capture=randomUUID();
    assert.equal((await s.request('capture',capture)).stage,'capture_requested');
    assert.equal((await s.request('capture',capture)).stage,'capture_requested');
    assert.equal((await s.result(capture,true,jpeg)).code,'unclaimed_command');
    const claim=await s.claim();
    assert.equal(claim.command.kind,'capture'); assert.equal(claim.command.id,capture);
    assert.ok(Date.parse(claim.command.expires_at)>Date.now());
    assert.equal((await s.claim()).command,null);
    assert.equal((await s.state()).stage,'capturing');
    assert.equal((await s.result(capture,true,'ZmFrZQ==')).code,'invalid_photo');
    assert.equal((await s.result(capture,true,jpeg,mouse)).ok,true);
    assert.equal((await s.result(capture,true,jpeg,mouse)).replayed,true);
    assert.equal((await s.result(capture,false)).code,'result_conflict');
    assert.deepEqual(await s.state(),{ok:true,stage:'item_matched',capture_id:capture,detected_item:'computer_mouse',photo_base64:jpeg});
    assert.equal((await s.state(false)).photo_base64,null);
    const tray=randomUUID();
    assert.equal((await s.request('open_tray',tray)).stage,'tray_requested');
    assert.equal((await s.request('open_tray')).code,'invalid_stage');
    const movement=(await s.claim()).command;
    assert.equal(movement.id,tray); assert.equal(movement.capture_id,capture);
    assert.equal((await s.state()).stage,'tray_opening');
    assert.equal((await s.claim()).command,null);
    assert.equal((await s.result(tray,true,jpeg)).code,'invalid_result');
    assert.equal((await s.result(tray,true)).ok,true);
    assert.equal((await s.result(tray,true)).replayed,true);
    assert.deepEqual(await s.state(),{ok:true,stage:'tray_opened',capture_id:capture,detected_item:'computer_mouse',photo_base64:jpeg});
    assert.equal((await s.request('open_tray',tray)).stage,'tray_opened');
    assert.equal((await s.claim()).code,'session_closed');
    await actor();
    assert.equal(await scalar('select count(*)::integer from public.disposal_record where qr_session_id=$1',[s.id]),0);
    assert.equal(await scalar('select closed_at is not null from public.qr_code_session where qr_session_id=$1',[s.id]),true);
  });
  await test('timeout permits fresh capture, rejects late photo and prevents duplicate physical acts',async()=>{
    const s=await session(); await s.verify();
    const first=randomUUID(); await s.request('capture',first); await s.claim();
    await actor(); await q("update smart_bin_private.station_command set expires_at=now()-interval '1 second' where command_id=$1",[first]);
    assert.equal((await s.state()).stage,'capture_failed');
    const second=randomUUID(); await s.request('capture',second); await s.claim();
    assert.equal((await s.result(first,true,jpeg)).code,'session_closed');
    assert.equal((await s.result(second,true,jpeg,mouse)).ok,true);
    const tray=randomUUID(); await s.request('open_tray',tray); await s.claim();
    await actor(); await q("update smart_bin_private.station_command set expires_at=now()-interval '1 second' where command_id=$1",[tray]);
    assert.equal((await s.state()).stage,'tray_failed');
    assert.equal((await s.request('open_tray')).code,'invalid_stage');
    assert.equal((await s.claim()).command,null);
    assert.equal((await s.result(tray,false)).ok,true);
    assert.equal((await s.state()).stage,'tray_failed');
  });
  await test('foreign account, wrong device, revoked device and inactive account cannot access a station photo or command',async()=>{
    const s=await session(); await s.verify();
    const cap=randomUUID(); await s.request('capture',cap); await s.claim(); await s.result(cap,true,jpeg);
    await actor(collector);
    assert.equal((await rpc('smart_bin_station_state',s.ref)).ok,false);
    await rejects(()=>rpc('smart_bin_station_request',{...s.ref,p_kind:'open_tray',p_request_id:randomUUID()}),/Active customer/);
    await rejects(()=>rpc('smart_bin_station_claim',{...s.ref,...s.auth}),/permission denied/);
    await rejects(()=>q('select photo from smart_bin_private.station_command'),/permission denied/);
    assert.equal((await deviceCall('smart_bin_station_claim',{...s.auth,...s.ref,p_device_secret:'c'.repeat(64)})).code,'unauthorized');
    const other=await deviceCall('provision_smart_bin_device',{p_bin_code:bin,p_label:'replacement'});
    assert.equal((await s.claim()).code,'unauthorized');
    assert.equal((await deviceCall('smart_bin_station_claim',{...s.ref,p_device_id:other.device_id,p_device_secret:other.device_secret})).code,'unverified_session');
    await actor(); await q("update public.profiles set status='inactive' where id=$1",[customer]);
    assert.equal((await s.state()).ok,false);
  });
  await mouseRewardScenarios({db,q,scalar,rpc,actor,rejects,test,root,customer,collector,session,deviceCall,jpeg,mouse});
  await intakeDoorScenarios({db,q,scalar,rpc,actor,test,root,customer,bin,stationDevice,customerCall,deviceCall,jpeg,mouse});
}
