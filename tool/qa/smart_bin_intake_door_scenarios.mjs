import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';

export async function intakeDoorScenarios({db,q,scalar,rpc,actor,test,root,customer,bin,stationDevice,customerCall,deviceCall,jpeg,mouse}) {
  await actor();
  await db.exec(await readFile(new URL('supabase/smart_bin_intake_door_20261123.sql',root),'utf8'));
  async function session(intake=true,category='computer_mouse') {
    if(intake) {
      await actor();
      await q('insert into smart_bin_private.intake_bin values($1)',[bin]);
    }
    const auth=await stationDevice();
    const qr=await customerCall('create_smart_bin_qr_session',{p_bin_code:bin,p_declared_category:category});
    const ref={p_qr_session_id:qr.qr_session_id};
    const verifyArgs={...auth,...ref,p_token:qr.qr_payload.split(':').at(-1),p_request_id:randomUUID()};
    return {
      qr,auth,ref, verify:(newProtocol=true,extra={})=>deviceCall(newProtocol?'verify_smart_bin_intake_qr':'verify_smart_bin_qr_session',{...verifyArgs,...extra}),
      state:()=>customerCall('smart_bin_station_state',ref),
      request:(kind,id=randomUUID(),cap=null)=>customerCall('smart_bin_station_request',{...ref,p_kind:kind,p_request_id:id,...(cap?{p_capture_id:cap}:{})}),
      claim:async()=>(await deviceCall('smart_bin_station_claim',{...auth,...ref})).command,
      result:(id,success,photo=null,recognition=null)=>deviceCall('smart_bin_station_result',{...auth,...ref,
        p_command_id:id,p_success:success,p_photo_base64:photo,p_recognition:recognition?JSON.stringify(recognition):null}),
    };
  }
  async function capture(s,label='computer_mouse'){
    const id=randomUUID();assert.equal((await s.request('capture',id)).stage,'capture_requested');
    assert.equal((await s.claim()).id,id);
    assert.equal((await s.result(id,true,jpeg,{...mouse,label})).ok,true);return id;
  }
  async function expire(id) {
    await actor();await q("update smart_bin_private.station_command set expires_at=clock_timestamp()-interval '1 second' where command_id=$1",[id]);
  }
  await test('intake verification atomically queues one open; legacy firmware or an incorrect token cannot open it',async()=>{
    const s=await session();assert.equal((await s.verify(false)).code,'station_protocol_mismatch');
    assert.equal((await s.verify(true,{p_token:'d'.repeat(64)})).code,'invalid_qr');
    assert.equal((await s.state()).ok,false);
    assert.equal((await s.verify()).code,'verified');assert.equal((await s.verify()).code,'already_verified');
    assert.equal((await s.state()).stage,'intake_opening');assert.equal((await s.request('capture')).code,'invalid_stage');
    const opened=await s.claim();assert.equal(opened.kind,'open_intake');assert.equal(await s.claim(),null);
    assert.equal((await s.result(opened.id,true)).ok,true);assert.equal((await s.state()).stage,'intake_open');
    assert.equal((await s.result(opened.id,false)).code,'result_conflict');
    await actor();assert.equal(await scalar("select count(*)::int from smart_bin_private.station_command where qr_session_id=$1",[s.qr.qr_session_id]),1);
  });
  await test('reopening invalidates the matched photo immediately, including after a new capture matches',async()=>{
    const s=await session();await s.verify();await s.result((await s.claim()).id,true);
    const first=await capture(s); const redo=randomUUID();assert.equal((await s.state()).photo_base64,jpeg);
    assert.equal((await s.request('open_tray')).code,'invalid_stage');
    const opening=await s.request('open_intake',redo);assert.equal(opening.stage,'intake_opening');assert.equal(opening.capture_id,null);assert.equal(opening.photo_base64,null);
    assert.equal((await s.request('open_tray',randomUUID(),first)).code,'invalid_stage');
    assert.equal((await s.claim()).id,redo);await s.result(redo,true);
    const second=await capture(s);assert.notEqual(second,first);
    assert.equal((await s.request('open_tray',randomUUID(),first)).code,'invalid_stage');
    const tray=randomUUID();assert.equal((await s.request('open_tray',tray,second)).stage,'tray_requested');
    assert.equal((await s.request('open_intake')).code,'invalid_stage');
    const claim=await s.claim();assert.equal(claim.id,tray);assert.equal(claim.capture_id,second);
    assert.equal((await s.request('end_intake')).code,'invalid_stage');
    await expire(tray);assert.equal((await s.state()).stage,'tray_result_missing');
    assert.equal((await s.request('open_intake')).code,'invalid_stage');
  });
  await test('mismatch permits closed-door retake or adjustment; closure after removal emits no record or points',async()=>{
    const s=await session();await s.verify();await s.result((await s.claim()).id,true);
    await capture(s,'phone_charger');assert.equal((await s.state()).stage,'item_mismatch');
    await capture(s,'unknown');assert.equal((await s.state()).stage,'item_uncertain');
    await s.request('open_intake');await s.result((await s.claim()).id,true);
    const end=randomUUID();assert.equal((await s.request('end_intake',end)).stage,'intake_ending');
    assert.equal((await s.request('capture')).code,'invalid_stage');
    await s.claim();await s.result(end,true);assert.equal((await s.state()).stage,'intake_ended');
    assert.equal((await s.result(end,true)).replayed,true);
    assert.equal((await s.request('end_intake',end)).stage,'intake_ended');
    await actor();assert.equal(await scalar("select count(*)::int from public.disposal_record where qr_session_id=$1",[s.qr.qr_session_id]),0);
    assert.equal(await scalar("select failure_reason from public.qr_code_session where qr_session_id=$1",[s.qr.qr_session_id]),'intake_ended');
  });
  await test('expired door ACK cannot resurrect its capture or close a newer session action',async()=>{
    const s=await session();await s.verify();const lost=await s.claim();await expire(lost.id);
    assert.equal((await s.state()).stage,'intake_open_failed');assert.equal((await s.request('capture')).code,'invalid_stage');
    await s.request('open_intake');await s.result((await s.claim()).id,true);
    assert.equal((await s.result(lost.id,true)).code,'session_closed');
    await s.request('end_intake');const end=await s.claim();await expire(end.id);
    assert.equal((await s.state()).stage,'intake_end_failed');
    await s.request('open_intake');await s.result((await s.claim()).id,true);
    assert.equal((await s.result(end.id,true)).code,'session_closed');assert.equal((await s.state()).stage,'intake_open');
  });
  await test('unclaimed tray retrieval cannot take a second picture, move the tray, or create a reward',async()=>{
    const s=await session();await s.verify();await s.result((await s.claim()).id,true);
    const cap=await capture(s),tray=randomUUID();await s.request('open_tray',tray,cap);await expire(tray);
    assert.equal((await s.state()).can_retrieve,true);await s.request('open_intake');await s.result((await s.claim()).id,true);
    const state=await s.state();assert.equal(state.stage,'intake_open');assert.equal(state.retrieval_only,true);
    assert.equal((await s.request('capture')).code,'invalid_stage');assert.equal((await s.request('open_tray',randomUUID(),cap)).code,'invalid_stage');
    await s.request('end_intake');await s.result((await s.claim()).id,true);assert.equal((await s.state()).stage,'intake_ended');
  });
  await test('a bin without an intake door continues its existing capture/tray protocol',async()=>{
    const s=await session(false);assert.equal((await s.verify()).code,'station_protocol_mismatch');
    assert.equal((await s.verify(false)).code,'verified');assert.equal((await s.state()).stage,'ready');
    await capture(s);assert.equal((await s.request('open_tray')).stage,'tray_requested');
  });
  await test('the confirmed intake and tray cycle credits the current mouse capture exactly once',async()=>{
    await actor();
    await q("insert into smart_bin_private.mouse_cycle_reward_bin(bin_code,enabled,enabled_since) values($1,true,'2020-01-01')",[bin]);
    const admin=await scalar("select id from public.profiles where role='admin' and status='active' limit 1");
    await actor(admin);
    const rule=await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:'qa_intake_mouse',
      source_type:'smart_bin_disposal',item_category:'computer_mouse',base_points:100,max_points:100,
      effective_from:'2020-01-01T00:00:00Z'})});
    await rpc('admin_set_reward_rule_active',{p_rule_id:rule,p_active:true});
    const s=await session();await s.verify();await s.result((await s.claim()).id,true);
    const original=await capture(s);
    await s.request('open_intake');await s.result((await s.claim()).id,true);
    const latest=await capture(s),tray=randomUUID();await s.request('open_tray',tray,latest);await s.claim();
    const post=id=>deviceCall('smart_bin_mouse_drop_result',{...s.auth,...s.ref,p_command_id:tray,p_capture_id:id,
      p_outcome:'uncertain',p_photo_base64:null,p_cycle_confirmed:true});
    assert.equal((await post(original)).code,'invalid_result');
    assert.equal((await post(latest)).points,100);assert.equal((await post(latest)).replayed,true);
    const receipt=await s.state();
    assert.equal(receipt.stage,'mouse_rewarded');assert.equal(receipt.intake_enabled,true);
    assert.equal((await s.request('open_intake')).code,'invalid_stage');
    await actor();assert.equal(await scalar('select count(*)::int from public.reward_transaction where source_id=$1',[receipt.disposal_id]),1);
  });
  const chargerMigration=await readFile(new URL('supabase/smart_bin_charger_history_20261124.sql',root),'utf8');
  async function chargerTray(s) {
    await s.verify();await s.result((await s.claim()).id,true);
    const cap=await capture(s,'phone_charger');
    const tray=randomUUID();await s.request('open_tray',tray,cap);assert.equal((await s.claim()).capture_id,cap);
    return {tray,cap};
  }
  await test('a pre-fix successful charger cycle is repairable once from its original camera and device evidence',async()=>{
    const s=await session(true,'phone_charger'),{tray}=await chargerTray(s);
    await s.result(tray,true);assert.equal((await s.state()).disposal_id,undefined);
    await actor();await db.exec(chargerMigration.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,''));
    const repair=()=>scalar('select smart_bin_private.record_confirmed_charger($1)',[tray]);
    const receipt=await repair();assert.ok(receipt);assert.equal(await repair(),receipt);
    assert.equal((await s.state()).disposal_id,receipt);
    assert.equal((await s.result(tray,true)).disposal_id,receipt);
  });
  await actor();await db.exec(chargerMigration);
  await db.exec(await readFile(new URL('supabase/smart_bin_charger_rewards_20261125.sql',root),'utf8'));
  await test('a matched charger success writes one customer history item tied to the tray and earns no points',async()=>{
    const s=await session(true,'phone_charger'),{tray,cap}=await chargerTray(s);
    const refused=await deviceCall('smart_bin_station_result',{...s.auth,...s.ref,p_device_secret:'f'.repeat(64),p_command_id:tray,p_success:true});
    assert.equal(refused.code,'unauthorized');
    assert.equal((await s.state()).disposal_id,undefined);
    const first=await s.result(tray,true);assert.ok(first.disposal_id);assert.equal(first.points,0);
    const again=await s.result(tray,true);assert.equal(again.disposal_id,first.disposal_id);assert.equal(again.replayed,true);
    const state=await s.state();assert.equal(state.stage,'tray_opened');assert.equal(state.disposal_id,first.disposal_id);assert.equal(state.points,0);
    await actor(customer);
    assert.equal(await scalar('select disposal_status from public.disposal_record where qr_session_id=$1',[s.qr.qr_session_id]),'accepted');
    await actor();
    const audit=(await q(`select d.disposed_at=t.claimed_at as original_time,d.verified_at=t.finished_at as verified,
      d.recorded_by_device_id as device,r.capture_command_id as cap,r.cycle_confirmed,r.after_photo,r.credited_basis
      from public.disposal_record d join smart_bin_private.ai_recognition r using(disposal_id)
      join smart_bin_private.station_command t on t.command_id=d.device_event_id where d.disposal_id=$1`,[first.disposal_id]))[0];
    assert.deepEqual(audit,{original_time:true,verified:true,device:s.auth.p_device_id,cap,cycle_confirmed:true,after_photo:null,credited_basis:null});
    assert.equal(await scalar('select count(*)::int from public.reward_transaction where source_id=$1',[first.disposal_id]),0);
    for(const role of ['anon','authenticated','service_role'])
      assert.equal(await scalar("select has_function_privilege($1,'smart_bin_private.record_confirmed_charger(uuid)','execute')",[role]),false);
  });
  const activateChargerRule=()=>scalar(`insert into public.reward_rule
    (rule_key,version,source_type,item_category,base_points,max_points,effective_from,is_active,created_by)
    values('test-physical-charger',1,'smart_bin_disposal','phone_charger',37,37,now(),true,$1) returning rule_id`,[customer]);
  await test('activating a charger rule does not award points on a replay of an older receipt',async()=>{
    const older=await session(true,'phone_charger'),{tray:oldTray}=await chargerTray(older);
    const oldResult=await older.result(oldTray,true);
    assert.equal(oldResult.points,0);
    await actor();
    await activateChargerRule();
    assert.equal((await older.result(oldTray,true)).points,0);
  });
  await test('a new charger disposal earns its active rate once',async()=>{
    const rule=await activateChargerRule();
    const s=await session(true,'phone_charger'),{tray}=await chargerTray(s);
    const first=await s.result(tray,true);
    assert.equal(first.points,37);
    assert.equal((await s.result(tray,true)).points,37);
    assert.equal((await s.state()).points,37);
    await actor();
    assert.deepEqual(await q('select points,rule_id from public.reward_transaction where source_id=$1',[first.disposal_id]),[{points:37,rule_id:rule}]);
  });
  await test('missing/failed charger motion has no automatic disposal; late ACK preserves a submitted review',async()=>{
    const s=await session(true,'phone_charger'),{tray}=await chargerTray(s);
    await expire(tray);assert.equal((await s.state()).stage,'tray_result_missing');
    await actor();assert.equal(await scalar('select smart_bin_private.record_confirmed_charger($1)',[tray]),null);
    const submitted=await customerCall('submit_tray_result_review',s.ref);
    assert.equal(submitted.stage,'review_pending');
    assert.equal((await s.result(tray,true)).ok,true);
    const after=await s.state();assert.equal(after.stage,'review_pending');assert.equal(after.disposal_id,submitted.disposal_id);
    await actor();assert.equal(await scalar('select smart_bin_private.record_confirmed_charger($1)',[tray]),null);
    assert.equal(await scalar('select disposal_status from public.disposal_record where qr_session_id=$1',[s.qr.qr_session_id]),'pending');
  });
  await test('an explicit charger failure closes the visit without recording an accepted item',async()=>{
    const s=await session(true,'phone_charger'),{tray}=await chargerTray(s);
    assert.equal((await s.result(tray,false)).ok,true);assert.equal((await s.result(tray,true)).code,'result_conflict');
    await actor();assert.equal(await scalar('select smart_bin_private.record_confirmed_charger($1)',[tray]),null);
    assert.equal(await scalar('select count(*)::int from public.disposal_record where qr_session_id=$1',[s.qr.qr_session_id]),0);
  });
  await actor();
  await db.exec(await readFile(new URL('supabase/smart_bin_auto_item_detection_20261125.sql',root),'utf8'));
  await test('automatic QR stays unbound through unknown and replaced captures, then credits only the latest detected charger',async()=>{
    const rate=await activateChargerRule();
    const s=await session(true,null);
    assert.equal(s.qr.declared_category,null);
    await s.verify();await s.result((await s.claim()).id,true);
    const unknown=await capture(s,'unknown');
    assert.equal((await s.state()).stage,'item_uncertain');
    assert.equal((await s.request('open_tray',randomUUID(),unknown)).code,'invalid_stage');
    const first=await capture(s,'computer_mouse');
    assert.equal((await s.state()).stage,'item_matched');
    await s.request('open_intake');await s.result((await s.claim()).id,true);
    const latest=await capture(s,'phone_charger');
    assert.equal((await s.state()).detected_item,'phone_charger');
    assert.equal((await s.request('open_tray',randomUUID(),first)).code,'invalid_stage');
    await actor();
    assert.equal(await scalar('select declared_category from public.qr_code_session where qr_session_id=$1',[s.qr.qr_session_id]),null);
    const tray=randomUUID();
    assert.equal((await s.request('open_tray',tray,latest)).stage,'tray_requested');
    const claim=await s.claim();
    assert.equal(claim.capture_id,latest);
    assert.equal(claim.detected_category,'phone_charger');
    const receipt=await s.result(tray,true);
    assert.equal(receipt.points,37);
    assert.equal((await s.result(tray,true)).points,37);
    await actor();
    assert.deepEqual(await q('select points,rule_id from public.reward_transaction where source_id=$1',[receipt.disposal_id]),[{points:37,rule_id:rate}]);
  });
  await test('an automatic mouse deposit reaches the existing mouse verification flow',async()=>{
    const s=await session(false,null);
    await s.verify(false);
    const cap=await capture(s);
    const tray=randomUUID();
    assert.equal((await s.request('open_tray',tray,cap)).stage,'tray_requested');
    assert.equal((await s.claim()).detected_category,'computer_mouse');
    const result=await deviceCall('smart_bin_mouse_drop_result',{...s.auth,...s.ref,p_command_id:tray,p_capture_id:cap,
      p_outcome:'uncertain',p_photo_base64:null,p_cycle_confirmed:true});
    assert.equal(result.stage,'mouse_pending');
    await actor();
    assert.equal(await scalar('select item_type from public.disposal_record where disposal_id=$1',[result.disposal_id]),'computer_mouse');
  });
}
