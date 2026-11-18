import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function demoScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin}) {
  const fingerprint=()=>scalar(`select md5(jsonb_build_object(
    'bins',(select jsonb_agg(to_jsonb(x) order by bin_code) from public.smart_bin x),
    'devices',(select jsonb_agg(to_jsonb(x) order by device_id) from smart_bin_private.device x),
    'sessions',(select jsonb_agg(to_jsonb(x) order by qr_session_id) from public.qr_code_session x),
    'disposals',(select jsonb_agg(to_jsonb(x) order by disposal_id) from public.disposal_record x),
    'wallets',(select jsonb_agg(to_jsonb(x) order by reward_account_id) from public.reward_account x),
    'ledger',(select jsonb_agg(to_jsonb(x) order by reward_transaction_id) from public.reward_transaction x),
    'profiles',(select jsonb_agg(to_jsonb(x) order by id) from public.profiles x)
  )::text)`);
  const funcs=()=>scalar(`select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,'')||coalesce(p.proconfig::text,''),'|' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private')
    and p.proname not in ('get_smart_bin_demo','admin_set_smart_bin_demo_access','smart_bin_demo_step')`);
  const before=await fingerprint(),beforeFuncs=await funcs();
  await db.exec(await readFile(new URL('supabase/smart_bin_demo_20261117.sql',root),'utf8'));
  assert.equal(await fingerprint(),before);assert.equal(await funcs(),beforeFuncs);
  assert.equal(await scalar('select count(*)::integer from smart_bin_demo_private.access'),0);
  const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
  const get=()=>rpc('get_smart_bin_demo',{});
  const step=(action,args={})=>rpc('smart_bin_demo_step',{p_action:action,...args});
  async function setup() {
    await actor();await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");
    await actor(admin);await rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:true});
    await actor(customer);
  }
  async function pending() {
    const created=await step('create',{p_bin_code:bin});
    const params={p_session_id:created.state.session.qr_session_id};
    await step('scan',{...params,p_qr_payload:created.qr_payload});
    const deposited=await step('deposit',params);
    return {...params,p_disposal_id:deposited.state.records[0].disposal_id,p_item_type:'usb_cable',p_weight_kg:0};
  }
  await test('demo installation retains existing functions/data and grants no direct private access',async()=>{
    for(const [uid,role] of [[admin,'authenticated'],[customer,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(uid,role);
      for(const table of ['access','workspace']) await rejects(()=>q(`select * from smart_bin_demo_private.${table}`),/permission denied/);
    }
  });
  await test('demo actions require both server switch and explicit test-account approval',async()=>{
    await actor();await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");await actor(customer);
    assert.equal((await get()).allowed,false);
    await rejects(()=>step('create',{p_bin_code:bin}),/approve this account/);
    await setup();await actor();await q("update private.app_setting set enabled=false where setting_key='demo_arrival'");await actor(customer);
    await rejects(()=>step('create',{p_bin_code:bin}),/shortcuts are off/);
    const state=await get();assert.equal(state.enabled,false);assert.equal(state.state,null);
  });
  await test('complete demo QR, scan, deposit, acceptance and points leave all real data unchanged',async()=>{
    await setup();await actor();const initial=await fingerprint();await actor(customer);
    const created=await step('create',{p_bin_code:bin});
    assert.match(created.qr_payload,/^ecocycle:demo-disposal:v1:/);
    assert.equal(created.state.session.session_status,'active');assert.equal(created.state.wallet.total_points,0);
    const params={p_session_id:created.state.session.qr_session_id};
    assert.equal(created.state.records.length,0);
    assert.ok(!('qr_hash' in created.state));assert.ok(!('qr_payload' in await get()));
    const scanned=await step('scan',{...params,p_qr_payload:created.qr_payload});
    assert.equal(scanned.state.session.session_status,'used');assert.equal(scanned.state.records.length,0);
    const deposit=await step('deposit',params);assert.equal(deposit.state.records[0].disposal_status,'pending');
    assert.equal(deposit.state.wallet.total_points,0);
    const args={...params,p_disposal_id:deposit.state.records[0].disposal_id,p_item_type:'usb_cable',p_result:'accepted',p_weight_kg:0};
    const accepted=await step('result',args);assert.equal(accepted.state.records[0].disposal_status,'accepted');
    assert.equal(accepted.state.wallet.total_points,10);assert.equal(accepted.state.transactions.length,1);
    assert.equal(accepted.state.transactions[0].source_id,args.p_disposal_id);
    assert.equal((await step('result',args)).state.transactions.length,1);
    await actor();assert.equal(await fingerprint(),initial);
  });
  await test('demo rejection finalizes the record without awarding points',async()=>{
    await setup();const params=await pending();
    const rejected=await step('result',{...params,p_result:'rejected'});
    assert.equal(rejected.state.records[0].disposal_status,'rejected');
    assert.equal(rejected.state.records[0].verified_at,null);
    assert.equal(rejected.state.wallet.total_points,0);assert.equal(rejected.state.transactions.length,0);
    await rejects(()=>step('result',{...params,p_result:'accepted'}),/already final/);
  });
  await test('demo duplicates cannot scan, deposit or award twice',async()=>{
    await setup();const created=await step('create',{p_bin_code:bin}),args={p_session_id:created.state.session.qr_session_id};
    await step('scan',{...args,p_qr_payload:created.qr_payload});await step('scan',{...args,p_qr_payload:created.qr_payload});
    const first=await step('deposit',args),second=await step('deposit',args);
    assert.equal(first.state.records[0].disposal_id,second.state.records[0].disposal_id);
    assert.equal(second.state.records.length,1);
    await rejects(()=>step('create',{p_bin_code:bin}),/pending demo recognition/);
  });
  await test('demo rejects skipped steps, wrong QR tokens and real QR payloads',async()=>{
    await setup();const created=await step('create',{p_bin_code:bin}),args={p_session_id:created.state.session.qr_session_id};
    await rejects(()=>step('deposit',args),/Scan the demo QR/);
    await rejects(()=>step('scan',{...args,p_qr_payload:created.qr_payload+'bad'}),/does not match/);
    await rejects(()=>step('scan',{...args,p_qr_payload:created.qr_payload.replace('demo-disposal','disposal')}),/does not match/);
    await rejects(()=>step('create',{p_bin_code:bin}),/already exists/);
    await rejects(()=>step('create',{p_bin_code:bin,p_session_id:randomUUID()}),/already exists/);
  });
  await test('demo QR expiry, replacement and cancellation are enforced server-side',async()=>{
    await setup();const first=await step('create',{p_bin_code:bin});
    const old={p_session_id:first.state.session.qr_session_id,p_qr_payload:first.qr_payload};
    const newer=await step('create',{p_bin_code:bin,p_session_id:old.p_session_id});
    await rejects(()=>step('scan',old),/session changed/);
    await step('cancel',{p_session_id:newer.state.session.qr_session_id});
    await rejects(()=>step('scan',{p_session_id:newer.state.session.qr_session_id,p_qr_payload:newer.qr_payload}),/expired or was cancelled/);
    const fresh=await step('create',{p_bin_code:bin});
    await actor();await q("update smart_bin_demo_private.workspace set state=jsonb_set(state,'{session,expired_at}',to_jsonb((now()-interval '1 second')::text)) where customer_id=$1",[cid]);await actor(customer);
    await rejects(()=>step('scan',{p_session_id:fresh.state.session.qr_session_id,p_qr_payload:fresh.qr_payload}),/expired/);
  });
  await test('demo five-minute deposit deadline is enforced without losing exact recorded retries',async()=>{
    await setup();const params=await pending();
    await actor();await q("update smart_bin_demo_private.workspace set state=jsonb_set(state,'{session,evidence_deadline}',to_jsonb((now()-interval '1 second')::text)) where customer_id=$1",[cid]);await actor(customer);
    assert.equal((await step('deposit',{p_session_id:params.p_session_id})).state.records.length,1);
  });
  await test('revoked demo access and disabled switch stop further steps and hide customer data',async()=>{
    await setup();const created=await step('create',{p_bin_code:bin});
    await actor(admin);await rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:false});
    await actor(customer);await rejects(()=>step('scan',{p_session_id:created.state.session.qr_session_id,p_qr_payload:created.qr_payload}),/approve this account/);
    assert.equal((await get()).state,null);
    await actor(admin);const viewed=await rpc('get_smart_bin_demo',{p_customer_id:cid});assert.equal(viewed.state.session.qr_session_id,created.state.session.qr_session_id);
  });
  await test('demo preview calculates rule weight, campaign, rounding and cap without activating the rule',async()=>{
    await setup();await actor(admin);
    const rule=await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:'demo-preview',source_type:'smart_bin_disposal',item_category:'usb_cable',base_points:10,
      weight_points_per_kg:2.5,campaign_bonus_points:5,campaign_start_at:'2020-01-01T00:00:00Z',campaign_end_at:'2099-01-01T00:00:00Z',max_points:17,effective_from:'2020-01-01T00:00:00Z'})});
    await actor();const initial=await fingerprint();await actor(customer);
    const params=await pending();const result=await step('result',{...params,p_result:'accepted',p_weight_kg:1.5,p_rule_id:rule});
    assert.equal(result.state.wallet.total_points,17);
    assert.equal(result.state.transactions[0].calculation_breakdown.weight_points,3.75);
    assert.equal(result.state.transactions[0].calculation_breakdown.campaign_points,5);
    await actor();assert.equal(await scalar('select is_active from public.reward_rule where rule_id=$1',[rule]),false);assert.equal(await fingerprint(),initial);
  });
  await test('demo rejects mismatched rules, invalid weights, unsupported items and stale results',async()=>{
    await setup();const params=await pending();
    for(const changes of [{p_weight_kg:-1},{p_weight_kg:1001},{p_weight_kg:'NaN'},{p_item_type:'battery'},{p_result:'reviewed'}]) {
      await rejects(()=>step('result',{...params,p_result:'accepted',...changes}),/Choose an item/);
    }
    await rejects(()=>step('result',{...params,p_result:'accepted',p_rule_id:randomUUID()}),/Choose a Smart Bin rule/);
    await rejects(()=>step('result',{...params,p_result:'accepted',p_disposal_id:randomUUID()}),/deposited demo item/);
  });
  await test('demo test accounts cannot view or manipulate another customer workspace',async()=>{
    await setup();await pending();
    await rejects(()=>rpc('get_smart_bin_demo',{p_customer_id:randomUUID()}),/own active customer/);
    await rejects(()=>rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:true}),/administrator/);
    for(const [id,role] of [[admin,'authenticated'],[collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>step('reset'),/customer|permission denied/);
    }
  });
  await test('demo refuses unavailable, full and archived bins without changing the live status',async()=>{
    await setup();await actor();
    for(const [status,fill,archived] of [['unavailable',20,false],['full',95,false],['unavailable',0,true]]) {
      await q('update public.smart_bin set status=$1,fill_level=$2,archived_at=case when $3 then now() else null end where bin_code=$4',[status,fill,archived,bin]);
      await actor(customer);await rejects(()=>step('create',{p_bin_code:bin}),/Choose a current/);await actor();
    }
  });
  await test('reset clears only the customer demo workspace and keeps test-account approval',async()=>{
    await setup();await pending();await actor();const initial=await fingerprint();await actor(customer);
    const reset=await step('reset');assert.equal(reset.state,null);assert.equal(reset.allowed,true);
    await actor();assert.equal(await fingerprint(),initial);
    assert.equal(await scalar('select count(*)::integer from smart_bin_demo_private.access where customer_id=$1',[cid]),1);
  });
  await test('inactive demo customers are rejected even if their test access remains approved',async()=>{
    await setup();await actor();await q("update public.profiles set status='inactive' where id=$1",[customer]);await actor(customer);
    await rejects(()=>get(),/active customer|administrator/);await rejects(()=>step('create',{p_bin_code:bin}),/active customer/);
  });
  await test('admin can revoke demo access for an inactive test account without reactivating it',async()=>{
    await setup();await actor();await q("update public.profiles set status='inactive' where id=$1",[customer]);
    await actor(admin);await rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:false});
    await actor();assert.equal(await scalar('select enabled from smart_bin_demo_private.access where customer_id=$1',[cid]),false);
    assert.equal(await scalar('select status from public.profiles where id=$1',[customer]),'inactive');
  });
  await test('an unrecorded demo deposit is refused after the five-minute window',async()=>{
    await setup();const created=await step('create',{p_bin_code:bin}),params={p_session_id:created.state.session.qr_session_id};
    await step('scan',{...params,p_qr_payload:created.qr_payload});
    await actor();await q("update smart_bin_demo_private.workspace set state=jsonb_set(state,'{session,evidence_deadline}',to_jsonb((now()-interval '1 second')::text)) where customer_id=$1",[cid]);await actor(customer);
    await rejects(()=>step('deposit',params),/within five minutes/);
    assert.equal((await get()).state.records.length,0);
  });
  await test('demo deployment role checks run without any mutations in a read-only transaction',async()=>{
    const script=await readFile(new URL('tool/qa/smart_bin_demo_roles.sql',root),'utf8');
    await db.exec(script.replace(/^begin;$/m,'').replace(/^rollback;$/m,''));
    assert.equal(await scalar("select current_setting('transaction_read_only')"),'on');
    const checks=await scalar("select current_setting('ecocycle.demo.checks')::jsonb");
    assert.ok(Object.values(checks).every(v=>v===true));
  });
  assert.equal(await funcs(),beforeFuncs);
}
