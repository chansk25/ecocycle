import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function itemTypeRewardScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin}) {
  const snapshot=async()=>({
    rules:await q('select * from public.reward_rule order by rule_id'),
    wallets:await q('select * from public.reward_account order by reward_account_id'),
    ledger:await q('select * from public.reward_transaction order by reward_transaction_id'),
    workspaces:await q('select * from smart_bin_demo_private.workspace order by customer_id'),
    columns:await q("select table_schema,table_name,column_name,data_type,is_nullable from information_schema.columns where table_schema in ('public','smart_bin_private','smart_bin_demo_private') order by table_schema,table_name,ordinal_position"),
    hardware:await scalar("select md5(string_agg(proname||prosrc,'|' order by proname)) from pg_proc where pronamespace='public'::regnamespace and proname in ('create_smart_bin_qr_session','verify_smart_bin_qr_session','record_smart_bin_disposal','admin_list_smart_bin_disposals')")
  });
  const before=await snapshot();
  await db.exec(await readFile(new URL('supabase/smart_bin_item_type_rewards_20261117.sql',root),'utf8'));
  assert.deepEqual(await snapshot(),before);
  const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
  const step=(action,args={})=>rpc('smart_bin_demo_step',{p_action:action,...args});
  const get=()=>rpc('get_smart_bin_demo',{});
  async function rule(item='usb_cable',points=10,extra={}) {
    return rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:randomUUID(),source_type:'smart_bin_disposal',
      item_category:item,base_points:points,weight_points_per_kg:0,campaign_bonus_points:0,max_points:100,
      effective_from:'2020-01-01T00:00:00Z',...extra})});
  }
  async function setup({item='usb_cable',points=10,extra={},withRule=true}={}) {
    await actor();await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");
    await actor(admin);await rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:true});
    let id=null;
    if(withRule) {id=await rule(item,points,extra);await rpc('admin_set_reward_rule_active',{p_rule_id:id,p_active:true});}
    await actor(customer);return id;
  }
  async function pending(item='usb_cable') {
    const qr=await step('create',{p_bin_code:bin}),args={p_session_id:qr.state.session.qr_session_id};
    await step('scan',{...args,p_qr_payload:qr.qr_payload});
    const deposit=await step('deposit',args);
    return {...args,p_disposal_id:deposit.state.records[0].disposal_id,p_item_type:item};
  }
  const accept=(args,id,extra={})=>step('result',{...args,p_result:'accepted',p_rule_id:id,...extra});
  for(const [item,points] of [['usb_cable',10],['phone_charger',20],['wired_earphones',15],['computer_mouse',25]]) {
    await test(`item-type rewards: ${item} earns its configured points without any weight`,async()=>{
      const id=await setup({item,points}),args=await pending(item),result=await accept(args,id);
      assert.equal(result.state.wallet.total_points,points);
      assert.equal(result.state.records[0].item_type,item);
      await actor(admin);const records=await rpc('admin_list_smart_bin_disposals',{});
      assert.equal(records[0].awarded_points,points);assert.equal(records[0].is_demo,true);
      await actor();const entry=(await q('select * from public.reward_transaction'))[0];
      assert.equal('verified_weight_kg' in entry.calculation_breakdown.inputs,false);
      assert.equal('weight_points' in entry.calculation_breakdown,false);
    });
  }
  await test('old client weight is ignored, not saved, and cannot change reward or double-credit retries',async()=>{
    const id=await setup(),args=await pending();
    await accept(args,id,{p_weight_kg:999});
    await accept(args,id,{p_weight_kg:-5});
    assert.equal((await accept(args,id)).state.wallet.total_points,10);
    await actor();const receipt=await scalar("select state->'connected_results'->$2 from smart_bin_demo_private.workspace where customer_id=$1",[cid,args.p_disposal_id]);
    assert.equal('weight_kg' in receipt,false);assert.equal(await scalar('select count(*)::integer from public.reward_transaction'),1);
  });
  await test('new Smart Bin rules always save zero weight rate, including a copied legacy rate',async()=>{
    await actor(admin);const id=await rule('usb_cable',10,{weight_points_per_kg:99});
    await actor();
    assert.equal(await scalar('select weight_points_per_kg::integer from public.reward_rule where rule_id=$1',[id]),0);
  });
  await test('existing nonzero Smart Bin rule rates cannot add weight points',async()=>{
    const id=await setup(),args=await pending();await actor();
    // Historical rule fixture: bypass the immutability guard only in disposable test DB.
    await db.exec('alter table public.reward_rule disable trigger user');
    await q('update public.reward_rule set weight_points_per_kg=250 where rule_id=$1',[id]);
    await db.exec('alter table public.reward_rule enable trigger user');
    await actor(customer);assert.equal((await accept(args,id,{p_weight_kg:1000})).state.wallet.total_points,10);
  });
  await test('demo read exposes item-type basis without weight fields, including old receipt data',async()=>{
    const id=await setup(),args=await pending();await accept(args,id);await actor();
    await q("update smart_bin_demo_private.workspace set state=jsonb_set(state,array['connected_results',$2,'weight_kg'],'55'::jsonb) where customer_id=$1",[cid,args.p_disposal_id]);
    await actor(customer);const result=await get();
    assert.equal(result.reward_basis,'item_type');
    assert.equal('demo_weight_kg' in result.state.records[0],false);
    assert.equal('weight_points_per_kg' in result.rules[0],false);
    assert.equal((await accept(args,id)).state.wallet.total_points,10);
  });
  await test('item-type earnings retain rule campaign bonuses and caps',async()=>{
    const id=await setup({points:20,extra:{campaign_bonus_points:7,campaign_start_at:'2020-01-01T00:00:00Z',campaign_end_at:'2099-01-01T00:00:00Z',max_points:25}});
    assert.equal((await accept(await pending(),id)).state.wallet.total_points,25);
  });
  await test('missing active item rule keeps deposit pending and wallet uncredited',async()=>{
    await setup({withRule:false});const args=await pending();
    await rejects(()=>accept(args,null),/No active Smart Bin reward rule/);
    const result=await get();assert.equal(result.state.records[0].disposal_status,'pending');assert.equal(result.state.wallet.total_points,0);
  });
  await test('rejected item needs neither weight nor reward rule and earns no points',async()=>{
    await setup({withRule:false});const result=await step('result',{...await pending(),p_result:'rejected'});
    assert.equal(result.state.records[0].disposal_status,'rejected');assert.equal(result.state.wallet.total_points,0);
  });
  await test('changed final item type remains denied even though weight is no longer a condition',async()=>{
    const id=await setup(),args=await pending();await accept(args,id);
    await rejects(()=>accept({...args,p_item_type:'phone_charger'},id),/already final/);
    assert.equal((await get()).state.wallet.total_points,10);
  });
  await test('private Smart Bin reward core also ignores weight for trusted hardware adapters',async()=>{
    await setup();await actor();const source=randomUUID(),key=randomUUID(),stamp=await scalar('select now()');
    const earn=weight=>scalar('select reward_private.post_verified_earn($1,$2,$3,$4,$5,$6,$7)',[cid,'smart_bin_disposal',source,'usb_cable',stamp,weight,key]);
    const id=await earn(1000);assert.equal(await earn(null),id);
    assert.equal(await scalar('select points from public.reward_transaction where reward_transaction_id=$1',[id]),10);
  });
  await test('previous Smart Bin ledger entries retain original amounts and accept matching legacy retries',async()=>{
    await setup();await actor();const source=randomUUID(),key=randomUUID(),stamp=await scalar('select now()');
    const id=await scalar('select reward_private.post_verified_earn($1,$2,$3,$4,$5,$6,$7)',[cid,'smart_bin_disposal',source,'usb_cable',stamp,null,key]);
    // Simulate the old ledger input shape without changing its financial amount.
    await db.exec('alter table public.reward_transaction disable trigger user');
    await q("update public.reward_transaction set calculation_breakdown=jsonb_set(calculation_breakdown,'{inputs,verified_weight_kg}','1.5'::jsonb) where reward_transaction_id=$1",[id]);
    await db.exec('alter table public.reward_transaction enable trigger user');
    assert.equal(await scalar('select reward_private.post_verified_earn($1,$2,$3,$4,$5,$6,$7)',[cid,'smart_bin_disposal',source,'usb_cable',stamp,null,key]),id);
    assert.equal(await scalar('select count(*)::integer from public.reward_transaction'),1);
  });
  await test('Home Collection weight rates and calculation stay unchanged',async()=>{
    await actor(admin);const id=await rule('usb_cable',10,{source_type:'home_collection',weight_points_per_kg:2.5});
    await rpc('admin_set_reward_rule_active',{p_rule_id:id,p_active:true});
    await actor();const entry=await scalar("select reward_private.post_verified_earn($1,'home_collection',$2,'usb_cable',now(),2,$3)",[cid,randomUUID(),randomUUID()]);
    assert.equal(await scalar('select points from public.reward_transaction where reward_transaction_id=$1',[entry]),15);
  });
  await test('Marketplace rule calculation and invalid non-Smart-Bin weight rejection stay unchanged',async()=>{
    await actor(admin);const id=await rule('usb_cable',10,{source_type:'marketplace_order',weight_points_per_kg:3});
    await rpc('admin_set_reward_rule_active',{p_rule_id:id,p_active:true});await actor();
    const entry=await scalar("select reward_private.post_verified_earn($1,'marketplace_order',$2,'usb_cable',now(),2,$3)",[cid,randomUUID(),randomUUID()]);
    assert.equal(await scalar('select points from public.reward_transaction where reward_transaction_id=$1',[entry]),16);
    await rejects(()=>scalar("select reward_private.post_verified_earn($1,'marketplace_order',$2,'usb_cable',now(),-1,$3)",[cid,randomUUID(),randomUUID()]),/Invalid trusted reward inputs/);
  });
  await test('unsupported item types remain rejected with no accepted record or earnings',async()=>{
    const id=await setup(),args=await pending();
    await rejects(()=>accept({...args,p_item_type:'battery'},id),/supported item type/);
    const result=await get();assert.equal(result.state.records[0].disposal_status,'pending');assert.equal(result.state.wallet.total_points,0);
  });
  await test('item-type demo points can redeem a normal voucher exactly once',async()=>{
    const id=await setup(),args=await pending();await accept(args,id);await actor(admin);
    const offer=await rpc('admin_create_reward_offer',{p_offer:JSON.stringify({offer_key:'item-type-test',title:'Item type test',points_cost:10,
      discount_cents:100,minimum_spend_cents:300,validity_days:30,stock_limit:1,terms:'Disposable local test.'})});
    await rpc('admin_publish_reward_offer',{p_offer_id:offer,p_active:true});await actor(customer);
    const key=randomUUID(),voucher=await rpc('redeem_reward_offer',{p_offer_id:offer,p_key:key});
    assert.equal(await rpc('redeem_reward_offer',{p_offer_id:offer,p_key:key}),voucher);
    assert.equal((await rpc('get_reward_wallet',{})).total_points,0);
  });
  await test('item-only changes retain private rewards and demo role restrictions',async()=>{
    for(const [id,role] of [[admin,'authenticated'],[collector,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>step('reset'),/customer|permission denied/);
      await rejects(()=>scalar("select reward_private.post_verified_earn($1,'smart_bin_disposal',$2,'usb_cable',now(),null,'blocked')",[cid,randomUUID()]),/permission denied/);
    }
  });
  await test('item-only deployment verification is valid and backend-enforced read-only',async()=>{
    const script=await readFile(new URL('tool/qa/smart_bin_item_type_rewards_verify.sql',root),'utf8');
    await db.exec(script.replace(/^begin;$/m,'').replace(/^rollback;$/m,''));
    assert.equal(await scalar("select current_setting('transaction_read_only')"),'on');
  });
}
