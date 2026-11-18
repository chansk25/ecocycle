import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function connectedDemoScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin}) {
  const body=await readFile(new URL('supabase/smart_bin_connected_demo_20261117.sql',root),'utf8');
  const get=()=>rpc('get_smart_bin_demo',{});
  const step=(action,args={})=>rpc('smart_bin_demo_step',{p_action:action,...args});
  const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
  const beforeRules=await q('select * from public.reward_rule order by rule_id');
  const beforeWallets=await q('select * from public.reward_account order by reward_account_id');
  const beforeLedger=await q('select * from public.reward_transaction order by reward_transaction_id');
  const beforeWorkspace=await q('select * from smart_bin_demo_private.workspace order by customer_id');
  const beforeHardware=await scalar("select md5(string_agg(proname||prosrc,'|' order by proname)) from pg_proc where pronamespace='public'::regnamespace and proname in ('create_smart_bin_qr_session','verify_smart_bin_qr_session','record_smart_bin_disposal','admin_list_smart_bin_disposals')");
  await db.exec(body);
  assert.deepEqual(await q('select * from public.reward_rule order by rule_id'),beforeRules);
  assert.deepEqual(await q('select * from public.reward_account order by reward_account_id'),beforeWallets);
  assert.deepEqual(await q('select * from public.reward_transaction order by reward_transaction_id'),beforeLedger);
  assert.deepEqual(await q('select * from smart_bin_demo_private.workspace order by customer_id'),beforeWorkspace);
  assert.equal(await scalar("select md5(string_agg(proname||prosrc,'|' order by proname)) from pg_proc where pronamespace='public'::regnamespace and proname in ('create_smart_bin_qr_session','verify_smart_bin_qr_session','record_smart_bin_disposal','admin_list_smart_bin_disposals')"),beforeHardware);
  async function setup({rule=true}={}) {
    await actor();await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");
    await actor(admin);await rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:true});
    let id=null;
    if(rule) {
      id=await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:'connected-demo',source_type:'smart_bin_disposal',item_category:'usb_cable',
        base_points:10,weight_points_per_kg:2.5,campaign_bonus_points:0,max_points:100,effective_from:'2020-01-01T00:00:00Z'})});
      await rpc('admin_set_reward_rule_active',{p_rule_id:id,p_active:true});
    }
    await actor(customer);return id;
  }
  async function pending() {
    const created=await step('create',{p_bin_code:bin}),params={p_session_id:created.state.session.qr_session_id};
    await step('scan',{...params,p_qr_payload:created.qr_payload});
    const deposited=await step('deposit',params);
    return {...params,p_disposal_id:deposited.state.records[0].disposal_id,p_item_type:'usb_cable',p_weight_kg:0};
  }
  await test('connected demo uses normal QR/disposal rows, admin lists and actual reward wallet exactly once',async()=>{
    const rule=await setup();const args=await pending();
    let state=await get();assert.equal(state.storage_mode,'normal');assert.equal(state.state.records[0].is_demo,true);
    assert.equal(state.state.records[0].disposal_status,'pending');assert.equal(state.state.records[0].recorded_by_device_id,null);
    assert.equal(state.state.session.is_demo,true);assert.equal(state.state.session.verified_device_id,null);
    const accepted=await step('result',{...args,p_result:'accepted',p_rule_id:rule,p_weight_kg:1.5});
    assert.equal(accepted.state.wallet.total_points,13);assert.equal(accepted.state.transactions.length,1);
    await step('result',{...args,p_result:'accepted',p_rule_id:rule,p_weight_kg:1.5});
    assert.equal((await get()).state.wallet.total_points,13);
    const history=await rpc('get_reward_history',{p_account_id:accepted.state.wallet.reward_account_id});
    assert.equal(history.rows[0].source_id,args.p_disposal_id);assert.equal(history.rows[0].points,13);
    await actor(admin);const records=await rpc('admin_list_smart_bin_disposals',{});
    assert.equal(records[0].disposal_id,args.p_disposal_id);assert.equal(records[0].awarded_points,13);assert.equal(records[0].is_demo,true);
    assert.equal(await scalar('select count(*)::integer from public.qr_code_session where is_demo'),1);
    assert.equal(await scalar('select count(*)::integer from public.disposal_record where is_demo'),1);
  });
  await test('connected demo refuses sample/inactive or mismatched reward rules without accepting or crediting',async()=>{
    await setup({rule:false});const args=await pending();
    await rejects(()=>step('result',{...args,p_result:'accepted'}),/No active Smart Bin reward rule/);
    assert.equal((await get()).state.records[0].disposal_status,'pending');
    await actor(admin);const inactive=await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:'inactive-connected',source_type:'smart_bin_disposal',item_category:'usb_cable',base_points:99,weight_points_per_kg:0,campaign_bonus_points:0,max_points:100,effective_from:'2020-01-01T00:00:00Z'})});
    await actor(customer);await rejects(()=>step('result',{...args,p_result:'accepted',p_rule_id:inactive}),/No active/);
    const rejected=await step('result',{...args,p_result:'rejected'});assert.equal(rejected.state.records[0].disposal_status,'rejected');
    assert.equal(rejected.state.wallet.total_points,0);
  });
  await test('connected end-attempt preserves saved disposal history, wallet and credits',async()=>{
    const rule=await setup(),args=await pending();
    await step('result',{...args,p_result:'accepted',p_rule_id:rule});
    const ended=await step('reset',{p_session_id:args.p_session_id});
    assert.equal(ended.state.records.length,1);assert.equal(ended.state.wallet.total_points,10);
    assert.equal(ended.state.transactions.length,1);
  });
  await test('connected demo remains restricted to approved active customers with the global switch on',async()=>{
    await actor(customer);await rejects(()=>step('create',{p_bin_code:bin}),/approve this account/);
    await setup();await actor();await q("update private.app_setting set enabled=false where setting_key='demo_arrival'");await actor(customer);
    await rejects(()=>step('create',{p_bin_code:bin}),/shortcuts are off/);
    for(const [id,role] of [[admin,'authenticated'],[collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>step('reset'),/customer|permission denied/);
    }
  });
  await test('normal hardware rows still require device evidence and origin markers cannot be changed',async()=>{
    await setup();await actor();
    const sid=randomUUID();await q("insert into public.qr_code_session(qr_session_id,customer_id,bin_code,created_at,expired_at) values($1,$2,$3,now(),now()+interval '2 minutes')",[sid,cid,bin]);
    await rejects(()=>q("update public.qr_code_session set session_status='used',verified_at=now(),verification_request_id=$2,evidence_deadline=now()+interval '5 minutes' where qr_session_id=$1",[sid,randomUUID()]),/sb_session_verification_origin/);
    await rejects(()=>q("insert into public.disposal_record(customer_id,bin_code,qr_session_id) values($1,$2,$3)",[cid,bin,sid]),/sb_disposal_device_origin/);
    await rejects(()=>q("insert into public.disposal_record(customer_id,bin_code,qr_session_id,is_demo) values($1,$2,$3,true)",[cid,bin,sid]),/sb_disposal_session_origin_fk/);
    await rejects(()=>q('update public.qr_code_session set is_demo=true where qr_session_id=$1',[sid]),/cannot change/);
  });
  await test('connected demo expiry, replacement and creation throttle preserve the current QR on errors',async()=>{
    await setup();const created=await step('create',{p_bin_code:bin}),sid=created.state.session.qr_session_id;
    await rejects(()=>step('create',{p_bin_code:bin,p_session_id:sid}),/Wait five seconds/);
    assert.equal((await get()).state.session.session_status,'active');
    await actor();await q("update public.qr_code_session set created_at=created_at-interval '6 seconds' where qr_session_id=$1",[sid]);await actor(customer);
    const next=await step('create',{p_bin_code:bin,p_session_id:sid});assert.notEqual(next.state.session.qr_session_id,sid);
    await rejects(()=>step('scan',{p_session_id:sid,p_qr_payload:created.qr_payload}),/expired or was cancelled/);
    await actor();assert.equal(await scalar('select session_status from public.qr_code_session where qr_session_id=$1',[sid]),'failed');
    assert.equal(await scalar('select count(*)::integer from public.qr_code_session where customer_id=$1',[cid]),2);
  });
  await test('connected demo cannot change the final accepted request or award a second time',async()=>{
    const rule=await setup(),args=await pending();await step('result',{...args,p_result:'accepted',p_rule_id:rule});
    await rejects(()=>step('result',{...args,p_result:'accepted',p_rule_id:rule,p_weight_kg:9}),/already final/);
    assert.equal((await get()).state.wallet.total_points,10);
    await actor();assert.equal(await scalar("select count(*)::integer from public.reward_transaction where source_type='smart_bin_disposal'"),1);
    await rejects(()=>q('update public.disposal_record set is_demo=false where disposal_id=$1',[args.p_disposal_id]),/cannot change/);
  });
  await test('ending a pending connected demo retains the real record and marks it rejected without points',async()=>{
    await setup();const args=await pending();const ended=await step('reset',{p_session_id:args.p_session_id});
    assert.equal(ended.state.records[0].disposal_status,'rejected');assert.equal(ended.state.wallet.total_points,0);
    await actor();assert.equal(await scalar('select count(*)::integer from public.disposal_record'),1);
    assert.equal(await scalar('select count(*)::integer from public.qr_code_session'),1);
  });
  await test('customers cannot directly insert demo-marked rows or fake reward entries',async()=>{
    await setup();
    await rejects(()=>q("insert into public.qr_code_session(customer_id,bin_code,created_at,expired_at,is_demo) values($1,$2,now(),now()+interval '2 minutes',true)",[cid,bin]),/permission denied/);
    await rejects(()=>q('select * from public.reward_transaction'),/permission denied/);
    await rejects(()=>q('select * from smart_bin_demo_private.workspace'),/permission denied/);
  });
  await test('connected demo rejects foreign QR IDs and does not expose another customer workspace',async()=>{
    await setup();await actor();const other=randomUUID();
    await q('insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())',[other,`${other}@example.invalid`]);
    const otherCustomer=await scalar('select customer_id from public.customer where user_id=$1',[other]);
    const sid=randomUUID();await q("insert into public.qr_code_session(qr_session_id,customer_id,bin_code,created_at,expired_at,is_demo) values($1,$2,$3,now(),now()+interval '2 minutes',true)",[sid,otherCustomer,bin]);
    await actor(customer);await rejects(()=>step('scan',{p_session_id:sid,p_qr_payload:'not-your-QR'}),/own saved demo/);
    await rejects(()=>rpc('get_smart_bin_demo',{p_customer_id:otherCustomer}),/own active customer/);
    assert.equal(await scalar('select count(*)::integer from public.qr_code_session where qr_session_id=$1',[sid]),0);
  });
  await test('regular hardware verification/deposit still work and cannot be accepted through customer demo controls',async()=>{
    await setup();await actor(null,'service_role');
    const device=await rpc('provision_smart_bin_device',{p_bin_code:bin,p_label:'Local connected-demo regression'});
    const credentials={p_device_id:device.device_id,p_device_secret:device.device_secret};
    await rpc('smart_bin_device_telemetry',{...credentials,p_sequence:1,p_fill_level:25,p_sampled_at:new Date().toISOString()});
    await actor(customer);const qr=await rpc('create_smart_bin_qr_session',{p_bin_code:bin});
    await actor(null,'service_role');const verified=await rpc('verify_smart_bin_qr_session',{...credentials,p_qr_session_id:qr.qr_session_id,p_token:qr.qr_payload.split(':').at(-1),p_request_id:randomUUID()});
    assert.equal(verified.ok,true);
    const deposited=await rpc('record_smart_bin_disposal',{...credentials,p_qr_session_id:qr.qr_session_id,p_event_id:randomUUID()});
    assert.equal(deposited.ok,true);
    await actor(customer);await rejects(()=>step('result',{p_session_id:qr.qr_session_id,p_disposal_id:deposited.disposal_id,p_result:'accepted',p_item_type:'usb_cable',p_weight_kg:0}),/own saved demo/);
    await actor();const record=(await q('select * from public.disposal_record'))[0];
    assert.equal(record.is_demo,false);assert.equal(record.recorded_by_device_id,device.device_id);
  });
  await test('a hardware RPC cannot turn a demo QR into verified device evidence',async()=>{
    await setup();const created=await step('create',{p_bin_code:bin});await actor(null,'service_role');
    const device=await rpc('provision_smart_bin_device',{p_bin_code:bin,p_label:'Local origin isolation'});
    const credentials={p_device_id:device.device_id,p_device_secret:device.device_secret};
    await rpc('smart_bin_device_telemetry',{...credentials,p_sequence:1,p_fill_level:25,p_sampled_at:new Date().toISOString()});
    await rejects(()=>rpc('verify_smart_bin_qr_session',{...credentials,p_qr_session_id:created.state.session.qr_session_id,
      p_token:created.qr_payload.split(':').at(-1),p_request_id:randomUUID()}),/sb_demo_session_no_device/);
    await actor();assert.equal(await scalar('select verified_device_id is null from public.qr_code_session where qr_session_id=$1',[created.state.session.qr_session_id]),true);
  });
  await test('connected demo read-only deployment role checks do not create records or rewards',async()=>{
    const script=await readFile(new URL('tool/qa/smart_bin_connected_demo_roles.sql',root),'utf8');
    await db.exec(script.replace(/^begin;$/m,'').replace(/^rollback;$/m,''));
    assert.equal(await scalar("select current_setting('transaction_read_only')"),'on');
    const checks=await scalar("select current_setting('ecocycle.demo.checks')::jsonb");
    assert.ok(Object.values(checks).every(value=>value===true));
  });
  // Existing voucher implementation, installed locally only, proves the user's
  // requested normal-wallet redemption path; it is not part of the new migration.
  await db.exec(await readFile(new URL('supabase/reward_tiers_20261105.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/reward_vouchers_20261105.sql',root),'utf8'));
  await test('points earned by a connected demo can redeem a real reward voucher exactly once',async()=>{
    const rule=await setup(),args=await pending();const earned=await step('result',{...args,p_result:'accepted',p_rule_id:rule});
    assert.equal(earned.state.wallet.total_points,10);
    await actor(admin);const offer=await rpc('admin_create_reward_offer',{p_offer:JSON.stringify({offer_key:'connected-test',title:'Connected test voucher',points_cost:10,
      discount_cents:100,minimum_spend_cents:300,validity_days:30,stock_limit:1,terms:'Disposable local test only.'})});
    await rpc('admin_publish_reward_offer',{p_offer_id:offer,p_active:true});
    await actor(customer);const key=randomUUID(),id=await rpc('redeem_reward_offer',{p_offer_id:offer,p_key:key});
    assert.equal(await rpc('redeem_reward_offer',{p_offer_id:offer,p_key:key}),id);
    assert.equal((await rpc('get_reward_wallet',{})).total_points,0);
    assert.equal((await rpc('get_my_reward_vouchers',{})).length,1);
  });
}
