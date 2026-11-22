import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function activationSupportScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector}) {
  await actor();
  const snapshot=()=>q("select jsonb_build_object('rules',(select jsonb_agg(to_jsonb(r) order by rule_id) from public.reward_rule r),'wallets',(select jsonb_agg(to_jsonb(a) order by reward_account_id) from public.reward_account a),'ledger',(select jsonb_agg(to_jsonb(t) order by reward_transaction_id) from public.reward_transaction t)) as data");
  const before=await snapshot();
  await db.exec(await readFile(new URL('supabase/reward_rule_activation_support_20261121.sql',root),'utf8'));
  assert.deepEqual(await snapshot(),before);
  const verified=(await q(await readFile(new URL('tool/qa/reward_rule_activation_support_verify.sql',root),'utf8')))[0];
  assert.ok(Object.values(verified).every(x=>x===true),JSON.stringify(verified));
  const inspect=async(sql,args=[])=>{
    const role=await scalar('select current_user');await db.exec('reset role');
    try{return await q(sql,args);}finally{if(role!=='postgres') await db.exec(`set role ${role}`);}
  };
  const row=async id=>(await inspect('select * from public.reward_rule where rule_id=$1',[id]))[0];
  const create=(item='Laptop',points=70,id=randomUUID(),endpoint='admin_create_smart_bin_reward_rule')=>rpc(endpoint,{p_item_type:item,p_points:points,p_request_id:id});
  const state=(r,active)=>rpc('admin_change_reward_rule_state',{p_rule_id:r.rule_id,p_active:active,p_expected:JSON.stringify(r)});
  const clear=async item=>{
    const rows=await inspect("select r.* from public.reward_rule r where source_type='smart_bin_disposal' and item_category=$1 and deleted_at is null and not exists(select 1 from public.reward_rule newer where newer.rule_key=r.rule_key and newer.version>r.version)",[item]);
    for(const r of rows) await rpc('admin_delete_reward_rule',{p_rule_id:r.rule_id,p_expected:JSON.stringify(r)});
  };
  const save=(r,points)=>rpc('admin_save_reward_rule',{p_rule:JSON.stringify({rule_key:r.rule_key,source_type:r.source_type,item_category:r.item_category,base_points:points}),p_rule_id:r.rule_id,p_expected:JSON.stringify(r)});
  await test('a manually entered unsupported item is saved as an inactive rule',async()=>{
    await actor(admin);const r=await row(await create(' LAPTOP ',70));assert.equal(r.item_category,'laptop');assert.equal(r.base_points,70);assert.equal(r.is_active,false);
  });
  await test('supported items also start inactive and require a separate activation',async()=>{
    await actor(admin);await clear('phone_charger');const r=await row(await create('Phone charger',20));assert.equal(r.is_active,false);
    const active=await row(await state(r,true));assert.equal(active.is_active,true);assert.equal((await row(r.rule_id)).is_active,false);
  });
  await test('unsupported activation is rejected without creating a revision or audit event',async()=>{
    await actor(admin);const r=await row(await create());
    const rules=await inspect('select * from public.reward_rule order by rule_id'),audit=await inspect('select * from public.audit_log order by audit_id');
    await rejects(()=>state(r,true),/not supported by the Smart Bin/);
    assert.deepEqual(await inspect('select * from public.reward_rule order by rule_id'),rules);
    assert.deepEqual(await inspect('select * from public.audit_log order by audit_id'),audit);
    assert.equal((await row(r.rule_id)).is_active,false);
  });
  await test('legacy activation cannot bypass the supported-item guard',async()=>{
    await actor(admin);const r=await row(await create());
    await rejects(()=>rpc('admin_set_reward_rule_active',{p_rule_id:r.rule_id,p_active:true}),/not supported by the Smart Bin/);
    assert.equal((await row(r.rule_id)).is_active,false);
  });
  await test('direct active inserts and updates for unsupported Smart Bin items are rejected',async()=>{
    await actor(admin);const r=await row(await create());await actor();
    await rejects(()=>q('update public.reward_rule set is_active=true where rule_id=$1',[r.rule_id]),/not supported by the Smart Bin/);
    await rejects(()=>q("insert into public.reward_rule(rule_key,version,source_type,item_category,base_points,max_points,effective_from,created_by,is_active) values('bypass',1,'smart_bin_disposal','keyboard',10,10,now(),$1,true)",[admin]),/not supported by the Smart Bin/);
  });
  await test('the former Publish endpoint now creates inactive rules for stale clients',async()=>{
    await actor(admin);const r=await row(await create('Laptop',70,randomUUID(),'admin_publish_smart_bin_reward_rule'));assert.equal(r.is_active,false);
    await clear('computer_mouse');const supported=await row(await create('Computer mouse',20,randomUUID(),'admin_publish_smart_bin_reward_rule'));assert.equal(supported.is_active,false);
  });
  await test('inactive rules still prevent duplicate item names',async()=>{
    await actor(admin);await create();await rejects(()=>create('LAPTOP',80),/already has a rule/);
    await rejects(()=>create('Laptop',80,randomUUID(),'admin_publish_smart_bin_reward_rule'),/already has a rule/);
  });
  await test('create retries return one saved rule and never change its availability',async()=>{
    await actor(admin);await clear('phone_charger');const key=randomUUID(),id=await create('Phone charger',20,key);
    assert.equal(await create('Phone-charger',20,key),id);
    const activeId=await state(await row(id),true);assert.equal(await create('phone_charger',20,key),activeId);
    await state(await row(activeId),false);assert.equal(await create('Phone charger',20,key),activeId);assert.equal((await row(activeId)).is_active,false);
    await rejects(()=>create('Phone charger',30,key),/request changed/);
  });
  await test('points of an unsupported inactive rule remain editable without activating it',async()=>{
    await actor(admin);const original=await row(await create());const edited=await row(await save(original,80));
    assert.equal(edited.is_active,false);assert.equal(edited.base_points,80);assert.equal((await row(original.rule_id)).base_points,70);
  });
  await test('active supported rule edits and deactivation continue to work',async()=>{
    await actor(admin);await clear('computer_mouse');const r=await row(await create('Computer mouse',20));
    const active=await row(await state(r,true)),edited=await row(await save(active,25));assert.equal(edited.is_active,true);
    await state(edited,false);assert.equal((await row(edited.rule_id)).is_active,false);
  });
  await test('support check matches the current accepted Smart Bin item catalogue',async()=>{
    await actor();
    for(const item of ['usb_cable','phone_charger','wired_earphones','computer_mouse']) assert.equal(await scalar('select reward_private.smart_bin_supports_item($1)',[item]),true);
    for(const item of ['laptop','keyboard','',null]) assert.equal(await scalar('select reward_private.smart_bin_supports_item($1)',[item]),false);
    const body=await scalar("select prosrc from pg_proc where proname='smart_bin_demo_step' and pronamespace='public'::regnamespace");
    assert.match(body,/p_item_type not in \('usb_cable','phone_charger','wired_earphones','computer_mouse'\)/);
  });
  await test('other reward sources retain their original activation rules',async()=>{
    await actor(admin);const id=await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:'home-laptop',source_type:'home_collection',item_category:'laptop',base_points:5,max_points:5,effective_from:'2020-01-01T00:00:00Z'})});
    await rpc('admin_set_reward_rule_active',{p_rule_id:id,p_active:true});assert.equal((await row(id)).is_active,true);
  });
  await test('creation remains restricted to active administrators',async()=>{
    for(const [id,role] of [[customer,'authenticated'],[collector,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>create(),/Administrator required|permission denied/);
    }
    await actor();await q("update public.profiles set status='inactive' where id=$1",[admin]);await actor(admin);await rejects(()=>create(),/Administrator required/);
  });
}
