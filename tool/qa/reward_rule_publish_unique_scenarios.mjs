import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function uniqueRuleScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector}) {
  await actor();
  const before=await q('select to_jsonb(r) as row from public.reward_rule r order by rule_id');
  const wallets=await q('select * from public.reward_account order by reward_account_id');
  const ledger=await q('select * from public.reward_transaction order by reward_transaction_id');
  await db.exec(await readFile(new URL('supabase/reward_rule_publish_unique_20261121.sql',root),'utf8'));
  const verified=(await q(await readFile(new URL('tool/qa/reward_rule_publish_unique_verify.sql',root),'utf8')))[0];
  assert.ok(Object.values(verified).every(value=>value===true),JSON.stringify(verified));
  assert.deepEqual(await q('select to_jsonb(r) as row from public.reward_rule r order by rule_id'),before);
  assert.deepEqual(await q('select * from public.reward_account order by reward_account_id'),wallets);
  assert.deepEqual(await q('select * from public.reward_transaction order by reward_transaction_id'),ledger);
  const publish=(item='AA battery',points=15,request=randomUUID())=>rpc('admin_publish_smart_bin_reward_rule',{
    p_item_type:item,p_points:points,p_request_id:request,
  });
  const inspect=async(sql,args=[])=>{
    const role=await scalar('select current_user');
    await db.exec('reset role');
    try{return await q(sql,args);}finally{if(role!=='postgres') await db.exec(`set role ${role}`);}
  };
  const inspectScalar=async(sql,args=[])=>Object.values((await inspect(sql,args))[0])[0];
  const row=async id=>(await inspect('select * from public.reward_rule where rule_id=$1',[id]))[0];
  const state=(r,active)=>rpc('admin_change_reward_rule_state',{p_rule_id:r.rule_id,p_active:active,p_expected:JSON.stringify(r)});
  const remove=r=>rpc('admin_delete_reward_rule',{p_rule_id:r.rule_id,p_expected:JSON.stringify(r)});
  const legacy=(key,item='aa_battery')=>rpc('admin_create_reward_rule',{p_rule:JSON.stringify({
    rule_key:key,source_type:'smart_bin_disposal',item_category:item,base_points:10,max_points:10,effective_from:'2020-01-01T00:00:00Z',
  })});
  await test('manual rule publish normalizes and activates a new item atomically',async()=>{
    await actor(admin);const r=await row(await publish(' AA--Battery '));
    assert.equal(r.item_category,'aa_battery');assert.equal(r.is_active,true);
    assert.equal(r.base_points,15);assert.equal(r.max_points,15);assert.equal(Number(r.weight_points_per_kg),0);
  });
  await test('manual rule duplicate variants cannot create another active or inactive rule',async()=>{
    await actor(admin);const r=await row(await publish());
    for(const item of ['aa_battery','AA BATTERY','aa---battery','Aa__Battery']) await rejects(()=>publish(item,50),/already has a rule/);
    await state(r,false);await rejects(()=>publish('AA battery',50),/already has a rule/);
  });
  await test('legacy create and simple save cannot bypass duplicate item protection',async()=>{
    await actor(admin);await publish();
    await rejects(()=>legacy('legacy-duplicate'),/already has a rule/);
    await rejects(()=>rpc('admin_save_reward_rule',{p_rule:JSON.stringify({rule_key:'save-duplicate',source_type:'smart_bin_disposal',item_category:'aa_battery',base_points:50})}),/already has a rule/);
  });
  await test('publishing retry returns the original rule without duplicate rows',async()=>{
    await actor(admin);const request=randomUUID(),id=await publish('AA battery',15,request);
    assert.equal(await publish('AA-Battery',15,request),id);
    assert.equal(await inspectScalar("select count(*)::int from public.reward_rule where item_category='aa_battery'"),1);
    await state(await row(id),false);
    assert.equal(await publish('AA battery',15,request),id);assert.equal((await row(id)).is_active,false);
  });
  await test('publishing request cannot be reused with different inputs or after deletion',async()=>{
    await actor(admin);const request=randomUUID(),id=await publish('AA battery',15,request);
    await rejects(()=>publish('AA battery',16,request),/request changed/);
    await rejects(()=>publish('Other battery',15,request),/request changed/);
    await remove(await row(id));await rejects(()=>publish('AA battery',15,request),/request changed/);
  });
  await test('manual item rules can edit points and change activation with full snapshots',async()=>{
    await actor(admin);const original=await row(await publish());
    const id=await rpc('admin_save_reward_rule',{p_rule:JSON.stringify({rule_key:original.rule_key,source_type:original.source_type,item_category:original.item_category,base_points:25}),p_rule_id:original.rule_id,p_expected:JSON.stringify(original)});
    const edited=await row(id);assert.equal(edited.base_points,25);assert.equal(edited.is_active,true);
    assert.equal((await row(original.rule_id)).base_points,15);
    await state(edited,false);const activated=await state(await row(id),true);assert.equal((await row(activated)).is_active,true);
  });
  await test('a deleted logical item rule permits a fresh replacement without losing history',async()=>{
    await actor(admin);const original=await row(await publish());await remove(original);
    const replacement=await row(await publish('AA BATTERY',30));assert.notEqual(replacement.rule_key,original.rule_key);
    assert.equal((await row(original.rule_id)).base_points,15);assert.equal(replacement.is_active,true);
  });
  await test('legacy version creation cannot change the item identity under an existing key',async()=>{
    await actor(admin);const original=await row(await publish());
    await rejects(()=>legacy(original.rule_key,'another_battery'),/item type.*cannot be changed/);
  });
  await test('invalid item names, negative points and missing request identities are rejected',async()=>{
    await actor(admin);
    for(const item of ['', '123', 'battery!', 'a'.repeat(101)]) await rejects(()=>publish(item),/Enter an item type/);
    await rejects(()=>publish('AA battery',-1),/valid whole/);
    await rejects(()=>publish('AA battery',10,null),/valid whole/);
  });
  await test('zero-point rules remain valid and active',async()=>{
    await actor(admin);const r=await row(await publish('Zero test item',0));assert.equal(r.base_points,0);assert.equal(r.max_points,1);assert.equal(r.is_active,true);
  });
  await test('a publication failure rolls back the new rule and audit entries',async()=>{
    await actor();
    await db.exec(`create function pg_temp.reject_rule_publish() returns trigger language plpgsql as $$
      begin if new.item_category='atomic_rollback' and new.is_active then raise exception 'Simulated publish failure'; end if; return new; end $$;
      create trigger test_atomic_publish before update on public.reward_rule for each row execute function pg_temp.reject_rule_publish();`);
    const audit=await scalar('select count(*)::int from public.audit_log');
    await actor(admin);await rejects(()=>publish('Atomic rollback'),/Simulated publish failure/);
    assert.equal(await inspectScalar("select count(*)::int from public.reward_rule where item_category='atomic_rollback'"),0);
    assert.equal(await inspectScalar('select count(*)::int from public.audit_log'),audit);
  });
  await test('other reward sources keep their existing creation behavior',async()=>{
    await actor(admin);
    for(const key of ['home-source-one','home-source-two']) await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({
      rule_key:key,source_type:'home_collection',item_category:'aa_battery',base_points:5,max_points:50,effective_from:'2020-01-01T00:00:00Z',
    })});
    assert.equal(await inspectScalar("select count(*)::int from public.reward_rule where rule_key in ('home-source-one','home-source-two')"),2);
  });
  await test('customers, collectors, anonymous and service-role callers cannot publish rules',async()=>{
    for(const [id,role] of [[customer,'authenticated'],[collector,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>publish(),/Administrator required|permission denied/);
    }
  });
  await test('inactive admins cannot publish rules',async()=>{
    await actor();await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin);await rejects(()=>publish(),/Administrator required/);
  });
  await test('manual rule setup does not expand hardware or demo acceptance',async()=>{
    const body=await scalar("select prosrc from pg_proc where proname='smart_bin_demo_step' and pronamespace='public'::regnamespace");
    assert.match(body,/p_item_type not in \('usb_cable','phone_charger','wired_earphones','computer_mouse'\)/);
  });
}
