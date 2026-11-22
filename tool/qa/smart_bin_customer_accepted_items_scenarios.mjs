import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function acceptedItemScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector}) {
  await actor();
  const snapshot=()=>q("select jsonb_build_object('rules',(select jsonb_agg(to_jsonb(r) order by rule_id) from public.reward_rule r),'wallets',(select jsonb_agg(to_jsonb(a) order by reward_account_id) from public.reward_account a),'ledger',(select jsonb_agg(to_jsonb(t) order by reward_transaction_id) from public.reward_transaction t)) as data");
  const before=await snapshot();
  await db.exec(await readFile(new URL('supabase/smart_bin_customer_accepted_items_20261121.sql',root),'utf8'));
  assert.deepEqual(await snapshot(),before);
  const checks=(await q(await readFile(new URL('tool/qa/smart_bin_customer_accepted_items_verify.sql',root),'utf8')))[0];
  assert.ok(Object.values(checks).every(v=>v===true),JSON.stringify(checks));
  const inspect=async(sql,args=[])=>{
    const role=await scalar('select current_user');await db.exec('reset role');
    try{return await q(sql,args);}finally{if(role!=='postgres') await db.exec(`set role ${role}`);}
  };
  const row=async id=>(await inspect('select * from public.reward_rule where rule_id=$1',[id]))[0];
  const list=()=>rpc('get_smart_bin_accepted_items',{});
  const create=async(item,active=true)=>{
    const id=await rpc('admin_create_smart_bin_reward_rule',{p_item_type:item,p_points:10,p_request_id:randomUUID()});
    const r=await row(id);
    return active ? rpc('admin_change_reward_rule_state',{p_rule_id:id,p_active:true,p_expected:JSON.stringify(r)}) : id;
  };
  const clear=async()=>{
    await actor(admin);
    const rows=await inspect("select r.* from public.reward_rule r where source_type='smart_bin_disposal' and deleted_at is null and not exists(select 1 from public.reward_rule newer where newer.rule_key=r.rule_key and newer.version>r.version)");
    for(const r of rows) await rpc('admin_delete_reward_rule',{p_rule_id:r.rule_id,p_expected:JSON.stringify(r)});
  };
  await test('customer accepted items include only active supported rule categories',async()=>{
    await clear();await create('Phone charger');await create('Computer mouse');await create('USB cable',false);await create('Laptop',false);
    await actor(customer);assert.deepEqual(await list(),['computer_mouse','phone_charger']);
  });
  await test('deactivation hides an item and reactivation restores it on the next read',async()=>{
    await clear();const id=await create('Phone charger');await actor(customer);assert.deepEqual(await list(),['phone_charger']);
    await actor(admin);let r=await row(id);await rpc('admin_change_reward_rule_state',{p_rule_id:id,p_active:false,p_expected:JSON.stringify(r)});
    await actor(customer);assert.deepEqual(await list(),[]);
    await actor(admin);r=await row(id);await rpc('admin_change_reward_rule_state',{p_rule_id:id,p_active:true,p_expected:JSON.stringify(r)});
    await actor(customer);assert.deepEqual(await list(),['phone_charger']);
  });
  await test('an empty active rule set returns an empty list without fallback items',async()=>{
    await clear();await actor(customer);assert.deepEqual(await list(),[]);
  });
  await test('future and expired rules do not appear as currently accepted',async()=>{
    await clear();
    for(const [item,from,to] of [['usb_cable','now()+interval \'1 day\'','null'],['phone_charger','now()-interval \'2 days\'','now()-interval \'1 day\'']]) {
      const dates=(await inspect(`select ${from} as starts,${to} as ends`))[0];
      const id=await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:randomUUID(),source_type:'smart_bin_disposal',item_category:item,base_points:10,max_points:10,effective_from:dates.starts,effective_to:dates.ends})});
      await rpc('admin_set_reward_rule_active',{p_rule_id:id,p_active:true});
    }
    await actor(customer);assert.deepEqual(await list(),[]);
  });
  await test('deleted logical rules cannot leave a visible accepted category behind',async()=>{
    await clear();const id=await create('USB cable'),r=await row(id);
    await rpc('admin_delete_reward_rule',{p_rule_id:id,p_expected:JSON.stringify(r)});
    await actor(customer);assert.deepEqual(await list(),[]);
  });
  await test('other reward sources do not enable Smart Bin acceptance',async()=>{
    await clear();const id=await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:randomUUID(),source_type:'home_collection',item_category:'phone_charger',base_points:10,max_points:10,effective_from:'2020-01-01T00:00:00Z'})});
    await rpc('admin_set_reward_rule_active',{p_rule_id:id,p_active:true});await actor(customer);assert.deepEqual(await list(),[]);
  });
  await test('guidance reads expose only category keys and do not change business data or audit',async()=>{
    await clear();await create('Computer mouse');await actor();const saved=await snapshot(),audit=await q('select * from public.audit_log order by audit_id');
    await actor(customer);for(let i=0;i<3;i++) assert.deepEqual(await list(),['computer_mouse']);
    await actor();assert.deepEqual(await snapshot(),saved);assert.deepEqual(await q('select * from public.audit_log order by audit_id'),audit);
  });
  await test('administrators, collectors, anonymous and service roles cannot use the customer read',async()=>{
    for(const [id,role] of [[admin,'authenticated'],[collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(list,/Active customer required|permission denied/);
    }
  });
  await test('inactive customer profiles cannot read the accepted list',async()=>{
    await actor();await q("update public.profiles set status='inactive' where id=$1",[customer]);await actor(customer);await rejects(list,/Active customer required/);
  });
  await test('inactive customer records cannot read the accepted list',async()=>{
    await actor();await q("update public.customer set customer_status='inactive' where user_id=$1",[customer]);await actor(customer);await rejects(list,/Active customer required/);
  });
}
