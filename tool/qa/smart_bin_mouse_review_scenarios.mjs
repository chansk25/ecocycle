import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {trayRecoveryScenarios} from './smart_bin_tray_recovery_scenarios.mjs';

export async function mouseReviewScenarios({db,q,scalar,rpc,actor,rejects,test,root,customer,collector,open,rate,deviceCall,jpeg,after}) {
  await actor();
  // The directory test harness omits the collector module. These are its two read-only
  // inputs, allowing the tests below to stage an intervening collector visit.
  await db.exec(`create table if not exists public.bin_clearance(task_id uuid primary key,bin_code text,status text);
    create table if not exists smart_bin_private.clearance_door_command(task_id uuid, created_at timestamptz,
      claimed_at timestamptz,finished_at timestamptz);`);
  await db.exec(await readFile(new URL('supabase/smart_bin_mouse_review_20261122.sql',root),'utf8'));
  const admin=await scalar("select id from public.profiles where role='admin' and status='active' limit 1");
  const pendingFields={p_cycle_confirmed:false,p_outcome:'uncertain',p_photo_base64:null};
  const detail=id=>rpc('admin_mouse_review_detail',{p_disposal_id:id});
  const decide=(id,decision,reason=null)=>rpc('admin_decide_mouse_review',{p_disposal_id:id,p_decision:decision,p_reason:reason});
  const recheck=id=>rpc('request_mouse_recheck',{p_disposal_id:id});
  const policy=async enabled=>{await actor();await q(`insert into smart_bin_private.mouse_cycle_reward_bin
    (bin_code,enabled,enabled_since) values('BASE-BIN',$1,'2020-01-01') on conflict(bin_code) do update set enabled=$1`,[enabled]);};
  const claim=(s,extra={})=>deviceCall('smart_bin_mouse_rephoto_claim',{...s.auth,...s.ref,...extra});
  const submitPhoto=(s,id,photo)=>deviceCall('smart_bin_mouse_rephoto_result',
    {...s.auth,...s.ref,p_command_id:id,p_photo_base64:photo});
  for (const [description,fields,expected] of [
    ['confirmed cycle without camera',{p_cycle_confirmed:true,p_outcome:'uncertain',p_photo_base64:null},'demo_cycle'],
    ['confirmed cycle with occupied photo',{p_cycle_confirmed:true,p_outcome:'occupied',p_photo_base64:jpeg},'demo_cycle'],
    ['unconfirmed motion',pendingFields,null],['legacy missing ACK',{p_outcome:'occupied',p_photo_base64:jpeg},null],
  ]) await test('mouse cycle-only configuration: '+description,async()=>{
    await rate(100);await policy(true);
    const {s,submit}=await open();const result=await submit(fields);
    assert.equal(result.credited_basis,expected);assert.equal(result.points,expected?100:0);
    assert.equal((await submit(fields)).replayed,true);
    assert.equal((await s.state()).points,result.points);
    if(fields.p_cycle_confirmed===false) assert.equal((await submit({p_cycle_confirmed:false})).code,'invalid_result');
    if(expected) assert.equal(result.can_recheck,false);
    await actor();assert.equal(await scalar("select count(*)::int from public.reward_transaction where source_id=$1",[result.disposal_id]),expected?1:0);
  });
  await test('disabled or late-enabled policy preserves actual empty evidence rule',async()=>{
    await rate(100); await policy(false);
    const {s,submit}=await open();
    await actor();await q("update smart_bin_private.mouse_cycle_reward_bin set enabled=true,enabled_since=clock_timestamp()+interval '1 hour'");
    const result=await submit({p_cycle_confirmed:true,p_outcome:'occupied',p_photo_base64:jpeg});
    assert.equal(result.stage,'mouse_pending');assert.equal((await s.state()).can_recheck,true);
  });
  await test('admin sees owned before/after images on detail; pending approve credits once and exposes wallet/history',async()=>{
    await rate(100);const {s,submit}=await open();
    const raw={p_cycle_confirmed:true,p_outcome:'occupied',p_photo_base64:after};
    const id=(await submit(raw)).disposal_id;
    for(const actorId of [customer,collector]) {await actor(actorId);await rejects(()=>detail(id),/administrator/);
      await rejects(()=>decide(id,'approve'),/administrator/);}
    await actor(admin);const list=await rpc('admin_list_smart_bin_disposals',{p_status:'pending'});
    assert.equal(list.find(x=>x.disposal_id===id).mouse_review,true);
    const pictures=await detail(id);assert.equal(pictures.before_photo_base64,jpeg);assert.equal(pictures.after_photo_base64,after);
    assert.equal(pictures.recheck_photo_base64,null);
    const approval=await decide(id,'approve');assert.equal(approval.points,100);assert.equal(approval.reviewed_by,admin);
    assert.ok(approval.reviewed_at);assert.equal(approval.credited_basis,'admin_review');
    assert.deepEqual(await decide(id,'approve'),approval);
    await rejects(()=>decide(id,'reject','Conflicting decision'),/already been recorded/);
    await actor();assert.equal(await scalar("select count(*)::int from public.audit_log where action='smart_bin.mouse_review' and target_id=$1",[id]),1);
    assert.equal(await scalar('select count(*)::int from public.reward_transaction where source_id=$1',[id]),1);
    assert.equal((await submit(raw)).points,100);
    const receipt=await s.state();assert.equal(receipt.stage,'mouse_rewarded');assert.equal(receipt.credited_basis,'admin_review');
  });
  await test('admin rejection requires a reason, is stable on replay and customer can read it',async()=>{
    await rate(100);const {s,submit}=await open();const id=(await submit(pendingFields)).disposal_id;
    await actor(admin);
    for(const why of [null,'  ','\t\r\n','x'.repeat(501)]) await rejects(()=>decide(id,'reject',why),/reason/);
    const rejected=await decide(id,'reject','  Tray blocked  ');
    assert.equal(rejected.review_note,'Tray blocked');assert.equal(rejected.disposal_status,'rejected');assert.equal(rejected.points,0);
    assert.deepEqual(rejected,await decide(id,'reject','Tray blocked'));await rejects(()=>decide(id,'approve'),/already been recorded/);
    const state=await s.state();assert.equal(state.stage,'mouse_rejected');assert.equal(state.review_note,'Tray blocked');
    assert.equal((await recheck(id)).code,'recheck_unavailable');
  });
  await test('only owning customer requests one rephoto; only original bin saves it; photo does not move tray or issue points',async()=>{
    await rate(100);const {s,submit}=await open();const id=(await submit(pendingFields)).disposal_id;
    await actor(collector);assert.equal((await recheck(id)).ok,false);
    assert.equal((await claim(s)).command,null);
    await actor(customer);const initial=await recheck(id);assert.equal(initial.recheck_status,'requested');
    assert.equal(initial.can_recheck,false);assert.equal((await recheck(id)).recheck_status,'requested');
    const cmd=(await claim(s)).command;assert.ok(cmd.id);assert.equal((await claim(s)).command.id,cmd.id);
    assert.equal((await claim(s,{p_device_secret:'e'.repeat(64)})).code,'unauthorized');
    assert.equal((await submitPhoto(s,randomUUID(),after)).code,'unclaimed_command');
    assert.equal((await submitPhoto(s,cmd.id,'aWRsZQ==')).code,'invalid_photo');
    assert.equal((await submitPhoto(s,cmd.id,after)).ok,true);assert.equal((await submitPhoto(s,cmd.id,after)).replayed,true);
    assert.equal((await submitPhoto(s,cmd.id,jpeg)).code,'result_conflict');
    const state=await s.state();assert.equal(state.stage,'mouse_pending');assert.equal(state.recheck_status,'available');assert.equal(state.points,0);
    await actor(admin);assert.equal((await detail(id)).recheck_photo_base64,after);
  });
  for(const block of ['time','other QR','collector','decision']) await test('in-flight rephoto discarded after '+block,async()=>{
    await rate(100);const {s,submit}=await open();const id=(await submit(pendingFields)).disposal_id;
    await actor(customer);await recheck(id);const cmd=(await claim(s)).command;
    await actor();
    if(block==='time') await q("update public.disposal_record set disposed_at=clock_timestamp()-interval '2 minutes' where disposal_id=$1",[id]);
    if(block==='other QR') await q(`insert into public.qr_code_session(qr_session_id,customer_id,bin_code,session_status,
      expired_at,created_at,verified_at,verified_device_id,verification_request_id,evidence_deadline,declared_category)
      select $1,customer_id,bin_code,'used',clock_timestamp()+interval '1 minute',clock_timestamp(),clock_timestamp(),
      verified_device_id,$2,clock_timestamp()+interval '5 minutes','computer_mouse' from public.qr_code_session where qr_session_id=$3`,[randomUUID(),randomUUID(),s.id]);
    if(block==='collector') await q("insert into public.bin_clearance(task_id,bin_code,status) values($1,'BASE-BIN','arrived')",[randomUUID()]);
    if(block==='decision'){await actor(admin);await decide(id,'reject','Unverifiable');}
    assert.equal((await submitPhoto(s,cmd.id,after)).code,'recheck_unavailable');
    await actor(admin);assert.equal((await detail(id)).recheck_photo_base64,null);
  });
  await trayRecoveryScenarios({db,q,scalar,rpc,actor,rejects,test,root,customer,collector,open,rate,jpeg,after});
}
