import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function simpleRuleScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin}) {
  const sql=await readFile(new URL('supabase/reward_rule_simple_admin_20261117.sql',root),'utf8');
  const existing=await q('select * from public.reward_rule order by rule_id');
  const functions=await scalar("select md5(string_agg(oid::regprocedure::text||prosrc,'|' order by oid::regprocedure::text)) from pg_proc where pronamespace in ('public'::regnamespace,'reward_private'::regnamespace)");
  await db.exec(sql);
  assert.deepEqual(await q('select * from public.reward_rule order by rule_id'),existing);
  assert.equal(await scalar("select md5(string_agg(oid::regprocedure::text||prosrc,'|' order by oid::regprocedure::text)) from pg_proc where pronamespace in ('public'::regnamespace,'reward_private'::regnamespace) and proname not in ('admin_list_reward_rules','admin_save_reward_rule','admin_change_reward_rule_state')"),functions);
  const list=(args={})=>rpc('admin_list_reward_rules',args);
  const payload=(points=10,key='simple-usb',extra={})=>({rule_key:key,source_type:'smart_bin_disposal',item_category:'usb_cable',base_points:points,...extra});
  const save=(data,old=null)=>rpc('admin_save_reward_rule',{p_rule:JSON.stringify(data),p_rule_id:old?.rule_id??null,p_expected:old?JSON.stringify(old):null});
  const change=(row,active)=>rpc('admin_change_reward_rule_state',{p_rule_id:row.rule_id,p_active:active,p_expected:JSON.stringify(row)});
  const latest=async(key='simple-usb')=>(await list()).find(r=>r.rule_key===key);
  async function create(points=10,key='simple-usb',extra={}) {
    await actor(admin);await save(payload(points,key,extra));return latest(key);
  }
  await test('simple rule creation fills hidden fields on the server and starts inactive',async()=>{
    const row=await create(15);
    assert.equal(row.base_points,15);assert.equal(row.max_points,15);assert.equal(Number(row.weight_points_per_kg),0);
    assert.equal(row.campaign_bonus_points,0);assert.equal(row.campaign_start_at,null);assert.equal(row.campaign_end_at,null);
    assert.equal(row.effective_to,null);assert.equal(row.is_active,false);assert.equal(row.version,1);
    assert.equal(row.created_by,admin);
  });
  await test('zero point rules remain valid with a private positive database cap',async()=>{
    const row=await create(0);assert.equal(row.base_points,0);assert.equal(row.max_points,1);
  });
  await test('publishing Smart Bin rules starts now, clears old scheduling/bonus inputs, and lists one rule',async()=>{
    await actor(admin);await rpc('admin_create_reward_rule',{p_rule:JSON.stringify(payload(10,'future-rule',{
      max_points:100,campaign_bonus_points:5,campaign_start_at:'2020-01-01T00:00:00Z',campaign_end_at:'2099-01-01T00:00:00Z',effective_from:'2098-01-01T00:00:00Z'}))});
    const draft=await latest('future-rule');const id=await change(draft,true),published=await latest('future-rule');
    assert.equal(published.rule_id,id);assert.equal(published.is_active,true);assert.equal(published.max_points,10);
    assert.equal(published.campaign_bonus_points,0);assert.equal(published.effective_to,null);
    assert.equal(await scalar('select $1::timestamptz=now()',[published.effective_from]),true);
    assert.equal((await list()).length,1);
    await actor();assert.equal(await scalar('select count(*)::integer from public.reward_rule'),2);
  });
  await test('editing an inactive logical rule changes its points without publishing or showing copies',async()=>{
    const old=await create();const id=await save(payload(25),old),row=await latest();
    assert.notEqual(id,old.rule_id);assert.equal(row.base_points,25);assert.equal(row.max_points,25);assert.equal(row.is_active,false);
    assert.equal((await list()).length,1);await actor();
    assert.equal(await scalar('select base_points from public.reward_rule where rule_id=$1',[old.rule_id]),10);
  });
  await test('published edits replace the current rule atomically and preserve immutable older rate details',async()=>{
    let row=await create();await change(row,true);row=await latest();
    const id=await save(payload(30),row),current=await latest();
    assert.equal(current.rule_id,id);assert.equal(current.base_points,30);assert.equal(current.is_active,true);
    await actor();const old=(await q('select * from public.reward_rule where rule_id=$1',[row.rule_id]))[0];
    assert.equal(old.base_points,10);assert.equal(old.is_active,false);
    assert.equal(await scalar("select count(*)::integer from public.audit_log where action='reward.rule_edited'"),1);
  });
  await test('unchanged rule saves create no revision or audit entry',async()=>{
    const row=await create();await actor();const before=await scalar('select count(*) from public.audit_log');
    await actor(admin);assert.equal(await save(payload(),row),row.rule_id);await actor();
    assert.equal(await scalar('select count(*)::integer from public.reward_rule'),1);
    assert.equal(await scalar('select count(*) from public.audit_log'),before);
  });
  await test('stale edits and publication snapshots cannot replace newer changes',async()=>{
    const row=await create();await save(payload(20),row);
    await rejects(()=>save(payload(30),row),/changed/);await rejects(()=>change(row,true),/changed/);
    assert.equal((await latest()).base_points,20);
  });
  await test('missing or forged optimistic snapshots are rejected before editing',async()=>{
    const row=await create();
    await rejects(()=>rpc('admin_save_reward_rule',{p_rule:JSON.stringify(payload(25)),p_rule_id:row.rule_id}),/Refresh/);
    await rejects(()=>save(payload(25),{...row,base_points:999}),/changed/);
    assert.equal((await latest()).base_points,10);
  });
  await test('duplicate new keys require Edit and do not make another rule',async()=>{
    await create();await rejects(()=>save(payload(20)),/key already exists/);assert.equal((await list()).length,1);
  });
  await test('rule identity/source/item type cannot silently change during a Smart Bin edit',async()=>{
    const row=await create();
    await rejects(()=>save(payload(20,'different-key'),row),/cannot be changed/);
    await rejects(()=>save(payload(20,'simple-usb',{source_type:'home_collection'}),row),/cannot be changed/);
    await rejects(()=>save(payload(20,'simple-usb',{item_category:'phone_charger'}),row),/item type cannot/);
  });
  await test('invalid and client-controlled fields cannot enter simple rule creation',async()=>{
    await actor(admin);
    for(const points of [-1,1.5,2147483648]) await rejects(()=>save(payload(points)),/whole number/);
    await rejects(()=>save(payload(10,'bad',{is_active:true})),/Invalid rule fields/);
    await rejects(()=>save(payload(10,'bad',{item_category:'battery'})),/supported Smart Bin item/);
    assert.equal((await list()).length,0);
  });
  await test('a conflicting publication rolls back without losing the existing active rule',async()=>{
    let row=await create();await change(row,true);row=await latest();
    const other=await create(99,'conflicting-usb');await rejects(()=>change(other,true),/overlaps/);
    const current=await latest();assert.equal(current.rule_id,row.rule_id);assert.equal(current.is_active,true);
  });
  await test('deactivation needs the current snapshot and leaves past rates and ledger alone',async()=>{
    let row=await create();await change(row,true);row=await latest();
    assert.equal(await change(row,false),row.rule_id);assert.equal((await latest()).is_active,false);
    await actor();assert.equal(await scalar('select count(*)::integer from public.reward_transaction'),0);
  });
  await test('Home Collection edits retain advanced rates, campaign and scheduling',async()=>{
    const data=payload(10,'simple-home',{source_type:'home_collection',weight_points_per_kg:2.5,max_points:100,
      campaign_bonus_points:5,campaign_start_at:'2020-01-01T00:00:00Z',campaign_end_at:'2099-01-01T00:00:00Z',
      effective_from:'2020-01-01T00:00:00Z',effective_to:'2099-01-01T00:00:00Z'});
    await actor(admin);await save(data);const row=await latest('simple-home');await save({...data,base_points:20},row);
    const current=await latest('simple-home');assert.equal(Number(current.weight_points_per_kg),2.5);
    assert.equal(current.campaign_bonus_points,5);assert.equal(current.max_points,100);assert.notEqual(current.effective_to,null);
  });
  await test('customer, collector, missing, anonymous and service roles cannot read/edit/publish rules',async()=>{
    for(const [id,role] of [[customer,'authenticated'],[collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>list(),/Administrator required|permission denied/);
      await rejects(()=>save(payload()),/Administrator required|permission denied/);
      await rejects(()=>change({rule_id:randomUUID()},true),/Administrator required|permission denied/);
    }
  });
  await test('inactive admins cannot use simple reward APIs',async()=>{
    await actor();await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin);await rejects(()=>list(),/Administrator required/);
    await rejects(()=>save(payload()),/Administrator required/);
  });
  await test('new simple APIs have authenticated-only grants, security definer and empty search paths',async()=>{
    const rows=await q("select prosecdef,proconfig,has_function_privilege('anon',oid,'EXECUTE') as anon,has_function_privilege('authenticated',oid,'EXECUTE') as app,has_function_privilege('service_role',oid,'EXECUTE') as service from pg_proc where pronamespace='public'::regnamespace and proname in ('admin_list_reward_rules','admin_save_reward_rule','admin_change_reward_rule_state')");
    assert.equal(rows.length,3);
    for(const row of rows) {assert.equal(row.prosecdef,true);assert.equal(row.anon,false);assert.equal(row.app,true);assert.equal(row.service,false);assert.deepEqual(row.proconfig,['search_path=""']);}
  });
  await test('latest-only pagination never returns an old edit and validates cursor pairs',async()=>{
    const row=await create();await save(payload(20),row);await create(15,'earphones',{item_category:'wired_earphones'});
    const page=await list({p_limit:1});assert.equal(page.length,2);
    const rest=await list({p_limit:1,p_before:page[0].created_at,p_before_id:page[0].rule_id});
    assert.equal(rest.length,1);assert.notEqual(rest[0].rule_id,row.rule_id);
    await rejects(()=>list({p_limit:51}),/Invalid rule page/);
    await rejects(()=>list({p_before_id:row.rule_id}),/Invalid rule page/);
  });
  await test('editing points preserves old customer earnings and uses the new points for the next accepted demo',async()=>{
    let row=await create();await change(row,true);row=await latest();
    await actor();await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");
    await actor(admin);await rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:true});
    async function accept(id) {
      await actor(customer);const step=(action,args={})=>rpc('smart_bin_demo_step',{p_action:action,...args});
      const qr=await step('create',{p_bin_code:bin}),args={p_session_id:qr.state.session.qr_session_id};
      await step('scan',{...args,p_qr_payload:qr.qr_payload});const deposited=await step('deposit',args);
      return step('result',{...args,p_disposal_id:deposited.state.records[0].disposal_id,p_item_type:'usb_cable',p_result:'accepted',p_rule_id:id});
    }
    assert.equal((await accept(row.rule_id)).state.wallet.total_points,10);
    await actor(admin);await save(payload(25),row);const updated=await latest();
    await actor();await q("update public.qr_code_session set created_at=created_at-interval '6 seconds'");
    assert.equal((await accept(updated.rule_id)).state.wallet.total_points,35);
    await actor();const entries=await q('select rule_id,points from public.reward_transaction order by points');
    assert.deepEqual(entries,[{rule_id:row.rule_id,points:10},{rule_id:updated.rule_id,points:25}]);
  });
  await test('simple rule deployment verifier is backend-enforced read-only',async()=>{
    const script=await readFile(new URL('tool/qa/reward_rule_simple_admin_verify.sql',root),'utf8');
    await db.exec(script.replace(/^begin;$/m,'').replace(/^rollback;$/m,''));
    assert.equal(await scalar("select current_setting('transaction_read_only')"),'on');
  });
  await test('simple rule live role checks issue no successful writes',async()=>{
    const script=await readFile(new URL('tool/qa/reward_rule_simple_admin_roles.sql',root),'utf8');
    await db.exec(script.replace(/^begin;$/m,'').replace(/^rollback;$/m,''));
    const checks=await scalar("select current_setting('ecocycle.rule.checks')::jsonb");
    assert.ok(Object.values(checks).every(value=>value===true));
  });
}
