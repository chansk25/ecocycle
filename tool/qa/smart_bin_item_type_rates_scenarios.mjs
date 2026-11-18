import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';

export async function itemTypeRateScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,bin}) {
  const sql=await readFile(new URL('supabase/smart_bin_item_type_rates_20261117.sql',root),'utf8');
  const body=sql.replace(/^begin;$/m,'').replace(/^commit;$/m,'');
  const expected={usb_cable:10,wired_earphones:15,phone_charger:20,computer_mouse:20};
  await test('default rates create four published per-item rules with no weight or bonus',async()=>{
    const wallet=await q('select * from public.reward_account order by reward_account_id');
    const ledger=await q('select * from public.reward_transaction order by reward_transaction_id');
    const audits=await scalar('select count(*)::integer from public.audit_log');
    await db.exec(body);
    const rows=await q("select * from public.reward_rule where source_type='smart_bin_disposal'");
    assert.equal(rows.length,4);
    for(const row of rows) {
      assert.equal(row.base_points,expected[row.item_category]);assert.equal(row.max_points,row.base_points);
      assert.equal(Number(row.weight_points_per_kg),0);assert.equal(row.campaign_bonus_points,0);
      assert.equal(row.is_active,true);assert.equal(row.created_by,admin);assert.equal(row.effective_to,null);
    }
    assert.deepEqual(await q('select * from public.reward_account order by reward_account_id'),wallet);
    assert.deepEqual(await q('select * from public.reward_transaction order by reward_transaction_id'),ledger);
    assert.equal(await scalar('select count(*)::integer from public.audit_log'),audits+8);
  });
  await test('default-rate configuration is idempotent without duplicate versions or audits',async()=>{
    await db.exec(body);const before=await q('select * from public.reward_rule order by rule_id');
    const audits=await scalar('select count(*)::integer from public.audit_log');
    await db.exec(body);assert.deepEqual(await q('select * from public.reward_rule order by rule_id'),before);
    assert.equal(await scalar('select count(*)::integer from public.audit_log'),audits);
  });
  await test('default rates abort all categories if an existing active rule overlaps',async()=>{
    await actor(admin);const id=await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:'owner-existing',
      source_type:'smart_bin_disposal',item_category:'computer_mouse',base_points:50,max_points:50,effective_from:'2020-01-01T00:00:00Z'})});
    await rpc('admin_set_reward_rule_active',{p_rule_id:id,p_active:true});await actor();
    await rejects(()=>db.exec(body),/overlaps/);
    const rules=await q('select * from public.reward_rule');assert.equal(rules.length,1);assert.equal(rules[0].rule_id,id);
  });
  await test('default rates do not replace a differently configured canonical rule',async()=>{
    await actor(admin);await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:'smart_bin_usb_cable',
      source_type:'smart_bin_disposal',item_category:'usb_cable',base_points:99,max_points:99,effective_from:'2020-01-01T00:00:00Z'})});
    await actor();await rejects(()=>db.exec(body),/differs from the requested rate/);
    assert.equal(await scalar('select count(*)::integer from public.reward_rule'),1);
  });
  await test('configuration keeps existing Home Collection rules untouched',async()=>{
    await actor(admin);await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:'home-existing',
      source_type:'home_collection',item_category:'usb_cable',base_points:30,weight_points_per_kg:2,max_points:100,effective_from:'2020-01-01T00:00:00Z'})});
    await actor();const before=await q("select * from public.reward_rule where source_type='home_collection'");
    await db.exec(body);assert.deepEqual(await q("select * from public.reward_rule where source_type='home_collection'"),before);
  });
  for(const [item,points] of Object.entries(expected)) {
    await test(`published default ${item} credits exactly ${points} on accepted customer demo`,async()=>{
      await db.exec(body);
      const id=await scalar('select rule_id from public.reward_rule where item_category=$1',[item]);
      await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");
      await actor(admin);await rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:true});
      await actor(customer);
      const step=(action,args={})=>rpc('smart_bin_demo_step',{p_action:action,...args});
      const created=await step('create',{p_bin_code:bin}),args={p_session_id:created.state.session.qr_session_id};
      await step('scan',{...args,p_qr_payload:created.qr_payload});
      const deposited=await step('deposit',args);
      const result=await step('result',{...args,p_disposal_id:deposited.state.records[0].disposal_id,p_item_type:item,p_rule_id:id,p_result:'accepted'});
      assert.equal(result.state.wallet.total_points,points);
      assert.equal(result.state.records[0].demo_points,points);
    });
  }
}
