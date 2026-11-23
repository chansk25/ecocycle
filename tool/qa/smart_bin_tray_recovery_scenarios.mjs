import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

export async function trayRecoveryScenarios({db,q,scalar,rpc,actor,rejects,test,root,customer,collector,open,rate,jpeg,after}) {
  await actor();
  await db.exec(await readFile(new URL('supabase/smart_bin_tray_recovery_20261123.sql',root),'utf8'));
  const admin=await scalar("select id from public.profiles where role='admin' and status='active' limit 1");
  const list=()=>rpc('my_smart_bin_tray_recoveries',{});
  const end=s=>rpc('end_unreceived_tray_attempt',s.ref);
  const submit=s=>rpc('submit_tray_result_review',s.ref);
  const decide=(id,decision,reason=null)=>rpc('admin_decide_mouse_review',{p_disposal_id:id,p_decision:decision,p_reason:reason});
  const detail=id=>rpc('admin_mouse_review_detail',{p_disposal_id:id});
  async function expire(tray) {
    await actor();
    await q("update smart_bin_private.station_command set expires_at=clock_timestamp()-interval '1 second' where command_id=$1",[tray]);
  }
  await test('unclaimed tray records actual full cause, survives recovery and expires without an award or dispatch',async()=>{
    const {s,tray}=await open({claim:false}); await actor(customer);
    assert.equal((await end(s)).code,'invalid_stage');
    assert.equal((await submit(s)).code,'invalid_stage');
    await actor();await q("update public.smart_bin set fill_level=100,status='full' where bin_code='BASE-BIN'");
    assert.equal((await s.claim()).code,'bin_unavailable'); await expire(tray);
    await q("update public.smart_bin set fill_level=0,status='normal' where bin_code='BASE-BIN'");
    assert.equal((await s.state()).tray_block_reason,'bin_full');
    await actor(customer);
    assert.equal((await list()).find(x=>x.qr_session_id===s.id).stage,'tray_not_received');
    assert.equal((await submit(s)).code,'invalid_stage');
    await actor(collector);assert.equal((await end(s)).code,'session_unavailable');assert.deepEqual(await list(),[]);
    await actor(customer);assert.equal((await end(s)).stage,'tray_attempt_ended');assert.equal((await end(s)).stage,'tray_attempt_ended');
    assert.deepEqual(await list(),[]);assert.equal((await s.claim()).code,'session_closed');
    await actor();assert.equal(await scalar('select count(*)::int from public.disposal_record where qr_session_id=$1',[s.id]),0);
  });
  await test('unclaimed timeout distinguishes unknown cause from a stale offline station',async()=>{
    const {s,tray}=await open({claim:false});await expire(tray);assert.equal((await s.state()).tray_block_reason,'command_not_received');
    await actor();await q("update smart_bin_private.device set last_seen_at=clock_timestamp()-interval '10 minutes' where device_id=$1",[s.auth.p_device_id]);
    assert.equal((await s.state()).tray_block_reason,'bin_offline');
  });
  for(const order of ['device first','submission first','decision first']) await test('claimed mouse has one final receipt and one earn: '+order,async()=>{
    await rate(100);const {s,tray,submit:device}=await open();await expire(tray);
    await q("update public.qr_code_session set closed_at=clock_timestamp(),failure_reason='no_disposal_event' where qr_session_id=$1",[s.id]);
    assert.equal((await s.state()).stage,'tray_result_missing');assert.equal((await end(s)).code,'invalid_stage');
    await actor(collector);assert.equal((await submit(s)).code,'session_unavailable');assert.deepEqual(await list(),[]);
    await actor(customer);assert.equal((await list())[0].qr_session_id,s.id);
    const fields={p_cycle_confirmed:true};
    if(order==='device first'){
      assert.equal((await device(fields)).stage,'mouse_rewarded');await actor(customer);
      assert.equal((await submit(s)).stage,'mouse_rewarded');
    }else{
      const pending=await submit(s), id=pending.disposal_id;
      assert.equal(pending.stage,'mouse_pending');assert.equal(pending.points,0);assert.equal(pending.pending_reason,'tray_result_missing');
      assert.equal((await submit(s)).disposal_id,id);assert.deepEqual(await list(),[]);
      await actor(admin);assert.equal((await detail(id)).before_photo_base64,jpeg);assert.equal((await detail(id)).after_photo_base64,null);
      if(order==='decision first') assert.equal((await decide(id,'approve')).points,100);
      assert.equal((await device({...fields,p_device_secret:'f'.repeat(64)})).code,'unauthorized');
      assert.equal((await device(fields)).replayed,false);assert.equal((await device(fields)).replayed,true);
      assert.equal((await device({...fields,p_outcome:'occupied'})).code,'result_conflict');
      await actor(admin);assert.equal((await detail(id)).after_photo_base64,after);
      if(order==='submission first')assert.equal((await detail(id)).points,0);
      assert.equal((await decide(id,'approve')).points,100);assert.equal((await decide(id,'approve')).points,100);
      await rejects(()=>decide(id,'reject','conflict'),/already been recorded/);
    }
    const saved=await s.state();assert.equal(saved.stage,'mouse_rewarded');
    await actor();assert.equal(await scalar('select count(*)::int from public.reward_transaction where source_id=$1',[saved.disposal_id]),1);
    assert.equal(await scalar('select count(*)::int from public.disposal_record where qr_session_id=$1',[s.id]),1);
  });
  for(const decision of ['approve','reject']) await test('charger review preserves hardware policy, reason and late ACK: '+decision,async()=>{
    const {s,tray}=await open({category:'phone_charger'});await expire(tray);await actor(customer);
    const pending=await submit(s);assert.equal(pending.stage,'review_pending');assert.equal(pending.points,0);
    assert.equal((await s.result(tray,true)).ok,true);assert.equal((await s.result(tray,true)).replayed,true);
    await actor(admin);assert.equal((await detail(pending.disposal_id)).cycle_confirmed,true);
    await rejects(()=>decide(pending.disposal_id,'reject'),/reason/);
    const result=await decide(pending.disposal_id,decision,decision==='approve'?null:'Unable to confirm deposit');
    assert.equal(result.points,0);assert.equal(result.item_type,'phone_charger');
    assert.equal((await s.state()).stage,decision==='approve'?'review_approved':'review_rejected');
    await actor();assert.equal(await scalar('select count(*)::int from public.reward_transaction where source_id=$1',[pending.disposal_id]),0);
  });
}
