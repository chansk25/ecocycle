import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {mouseReviewScenarios} from './smart_bin_mouse_review_scenarios.mjs';

export async function mouseRewardScenarios({db,q,scalar,rpc,actor,rejects,test,root,customer,collector,session,deviceCall,jpeg,mouse}) {
  await actor();
  await db.exec(await readFile(new URL('supabase/smart_bin_mouse_rewards_20261122.sql',root),'utf8'));
  const after=Buffer.from([255,216,255,225,3,4,255,217]).toString('base64');
  const endpoint='smart_bin_mouse_drop_result';
  async function rate(n) {
    await actor();
    const admin=await scalar("select id from public.profiles where role='admin' and status='active' limit 1");
    await actor(admin);
    const rule=await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:'qa_mouse_reward',
      source_type:'smart_bin_disposal',item_category:'computer_mouse',base_points:n,max_points:n,
      effective_from:'2020-01-01T00:00:00Z'})});
    await rpc('admin_set_reward_rule_active',{p_rule_id:rule,p_active:true});
  }
  async function open({category='computer_mouse',claim=true}={}) {
    const s=await session(category); await s.verify();
    const capture=randomUUID(),tray=randomUUID();
    await s.request('capture',capture); await s.claim();
    await s.result(capture,true,jpeg,{...mouse,label:category});
    await s.request('open_tray',tray); if(claim) await s.claim();
    const args={...s.auth,...s.ref,p_command_id:tray,p_capture_id:capture,p_outcome:'empty',p_photo_base64:after};
    return {s,capture,tray,args,submit:(changes={})=>deviceCall(endpoint,{...args,...changes})};
  }
  await test('one real mouse QR credits the actual wallet 100 once, saves evidence and exposes history on identical retries',async()=>{
    await rate(100);
    const {s,submit}=await open();
    await actor(customer);
    const before=await rpc('get_reward_wallet',{});
    const award=await submit();
    assert.equal(award.replayed,false); assert.equal(award.stage,'mouse_rewarded'); assert.equal(award.points,100);
    assert.ok(award.disposal_id); assert.equal(award.pending_reason,null);
    const replay=await submit(); assert.deepEqual(replay,{...award,replayed:true});
    assert.equal((await submit({p_outcome:'occupied'})).code,'result_conflict');
    assert.equal((await submit({p_photo_base64:jpeg})).code,'result_conflict');
    const state=await s.state(false); assert.equal(state.disposal_id,award.disposal_id); assert.equal(state.points,100);
    assert.equal((await rpc('get_reward_wallet',{})).total_points,before.total_points+100);
    assert.equal(await scalar('select disposal_status from public.disposal_record where disposal_id=$1',[award.disposal_id]),'accepted');
    await actor();
    assert.deepEqual(await scalar(`select jsonb_build_array(d.item_type,r.detected_item,r.recognition_status,r.confidence_score,
      r.after_outcome,octet_length(r.after_photo),d.verified_at is not null) from public.disposal_record d
      join smart_bin_private.ai_recognition r using(disposal_id) where qr_session_id=$1`,[s.id]),
      ['computer_mouse','computer_mouse','accepted',100,'empty',8,true]);
    assert.equal(await scalar(`select count(*)::int from public.reward_transaction where source_id=$1 and points=100
      and source_type='smart_bin_disposal' and transaction_type='earn'`,[award.disposal_id]),1);
  });
  for (const [description,outcome,photo,configured,reason] of [
    ['item remains','occupied',jpeg,100,'object_present'],['camera failed','uncertain',null,100,'tray_uncertain'],
    ['camera unsure','uncertain',after,100,'tray_uncertain'],['same before and after image','empty',jpeg,100,'tray_uncertain'],
    ['rate changed','empty',after,20,'reward_unavailable'],['no approved rate','empty',after,null,'reward_unavailable']]) {
    await test(`mouse disposal is pending without a credit when ${description}`,async()=>{
      if(configured!==null) await rate(configured);
      const {s,submit}=await open();
      const fields={p_outcome:outcome,p_photo_base64:photo};
      const pending=await submit(fields);
      assert.equal(pending.stage,'mouse_pending'); assert.equal(pending.pending_reason,reason); assert.equal(pending.points,0);
      assert.equal((await submit(fields)).replayed,true);
      const state=await s.state(); assert.equal(state.disposal_id,pending.disposal_id); assert.equal(state.stage,'mouse_pending');
      assert.equal(await scalar('select disposal_status from public.disposal_record where qr_session_id=$1',[s.id]),'pending');
      await actor(); assert.equal(await scalar('select count(*)::int from public.reward_transaction where source_id=$1',[pending.disposal_id]),0);
    });
  }
  await test('only claimed, matched real mouse sessions accept final results from the provisioned station',async()=>{
    await rate(100);
    const {s,submit,args,tray}=await open({claim:false});
    assert.equal((await submit()).code,'unclaimed_command');
    await s.claim();
    assert.equal((await submit({p_capture_id:randomUUID()})).code,'invalid_result');
    assert.equal((await submit({p_device_secret:'f'.repeat(64)})).code,'unauthorized');
    assert.equal((await submit({p_qr_session_id:randomUUID()})).code,'unverified_session');
    assert.equal((await submit({p_outcome:'accepted'})).code,'invalid_result');
    assert.equal((await submit({p_photo_base64:null})).code,'invalid_result');
    assert.equal((await submit({p_photo_base64:'b29wcw=='})).code,'invalid_photo');
    for (const id of [collector,customer]) {
      await actor(id); await rejects(()=>rpc(endpoint,args),/permission denied/);
      await rejects(()=>q('select after_photo from smart_bin_private.ai_recognition'),/permission denied/);
    }
    await s.result(tray,true); assert.equal((await submit()).code,'session_closed');
    assert.equal((await s.state()).stage,'tray_opened');
    await actor(); assert.equal(await scalar('select count(*)::int from public.disposal_record where qr_session_id=$1',[s.id]),0);
  });
  await test('phone chargers keep their own tray flow and never earn the mouse reward',async()=>{
    await rate(100);
    const {s,submit,tray}=await open({category:'phone_charger'});
    assert.equal((await submit()).code,'unverified_session');
    assert.equal((await s.result(tray,true)).ok,true); assert.equal((await s.state()).stage,'tray_opened');
    await actor(); assert.equal(await scalar('select count(*)::int from public.disposal_record where qr_session_id=$1',[s.id]),0);
  });
  await test('replayed station evidence survives the QR timeout without issuing another tray command',async()=>{
    await rate(100);
    const {s,submit,tray}=await open();
    await actor();
    await q("update smart_bin_private.station_command set expires_at=now()-interval '1 second' where command_id=$1",[tray]);
    await q("update public.qr_code_session set closed_at=clock_timestamp(),failure_reason='no_disposal_event' where qr_session_id=$1",[s.id]);
    assert.equal((await submit()).stage,'mouse_rewarded'); assert.equal((await submit()).replayed,true);
    assert.equal((await s.claim()).code,'session_closed');
  });
  await test('inactive customer after tip remains pending with zero credit',async()=>{
    await rate(100);
    const {s,submit}=await open();
    await actor(); await q("update public.profiles set status='inactive' where id=$1",[customer]);
    assert.equal((await submit()).pending_reason,'account_unavailable'); assert.equal((await s.state()).ok,false);
  });
  await mouseReviewScenarios({db,q,scalar,rpc,actor,rejects,test,root,customer,collector,open,rate,deviceCall,jpeg,after});
}
