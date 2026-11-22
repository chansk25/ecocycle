import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';
import {purchaseWaitDemoScenarios} from './marketplace_purchase_wait_demo_scenarios.mjs';

export async function purchaseRewardScenarios({db,q,scalar,actor,rejects,test,root,ids,aa,voucherCheckout}) {
  // Install the current rule admin APIs in this isolated historical harness.
  await actor();
  const itemRewards=await readFile(new URL('supabase/smart_bin_item_type_rewards_20261117.sql',root),'utf8');
  const createRule=itemRewards.match(/create or replace function public\.admin_create_reward_rule\([\s\S]*?\$\$;/)[0];
  await db.exec(createRule);
  for(const name of ['reward_rule_simple_admin_20261117.sql','reward_rule_delete_20261117.sql','reward_rule_publish_unique_20261121.sql','reward_rule_activation_support_20261121.sql'])
    await db.exec(await readFile(new URL(`supabase/${name}`,root),'utf8'));
  // Scheduler fixture records the exact production schedule; jobs are invoked
  // explicitly below instead of waiting on a wall clock in a unit database.
  await db.exec(`create schema cron;
    create table cron.job(jobid bigserial primary key,jobname text unique,schedule text,command text,active boolean default true);
    create function cron.schedule(text,text,text) returns bigint language sql as $$
      insert into cron.job(jobname,schedule,command) values($1,$2,$3) returning jobid $$;`);
  const migration=await readFile(new URL('supabase/marketplace_purchase_rewards_20261121.sql',root),'utf8');
  const rpc=(name,args={})=>scalar(`select public.${name}(${Object.keys(args).map((k,i)=>`${k}=>$${i+1}`).join(',')})`,Object.values(args));
  async function paid(discount=false,price=800) {
    const {checkout,entitlement}=await voucherCheckout(price);
    if(discount) {
      await scalar('select public.marketplace_apply_reward_voucher($1,$2,$3,$4)',[checkout,ids.a,entitlement,79500]);
    }
    await scalar('select public.marketplace_attach_stripe_session($1,$2)',[checkout,`cs_${checkout}`]);
    const order=await scalar('select public.marketplace_complete_checkout($1,$2,$3,$4,$5)',[checkout,`cs_${checkout}`,discount?79500:Math.round(price*100),'myr',`pi_${checkout}`]);
    await actor();return {order,checkout};
  }
  const receipt=async id=>(await q('select * from reward_private.marketplace_purchase_reward where order_id=$1',[id]))[0];
  const earnings=id=>scalar("select count(*)::int from public.reward_transaction where source_type='marketplace_order' and source_id=$1 and transaction_type='earn'",[id]);
  const mature=id=>q("update public.orders set order_status='completed',completed_at=now()-interval '8 days' where order_id=$1",[id]);
  const settle=id=>scalar('select reward_private.settle_marketplace_purchase($1)',[id]);
  const program=()=>scalar("select to_jsonb(r) from public.reward_rule r where source_type='marketplace_order' and item_category='purchase' and is_active");
  const businessSnapshot=async()=>({
    wallets:await q('select * from public.reward_account order by reward_account_id'),
    ledger:await q('select * from public.reward_transaction order by reward_transaction_id'),
    offers:await q('select * from public.reward_offer order by offer_id'),
    vouchers:await q('select * from public.reward_redemption order by redemption_id'),
    orders:await q('select * from public.orders order by order_id'),
  });
  const old=await paid();const before=await businessSnapshot();
  await db.exec(migration);assert.deepEqual(await businessSnapshot(),before);
  await test('installed purchase definitions, access rules and scheduler verify',async()=>{
    const [checks]=await q(await readFile(new URL('tool/qa/marketplace_purchase_rewards_verify.sql',root),'utf8'));
    assert.equal(Object.keys(checks).length,15);assert.ok(Object.values(checks).every(v=>v===true));
  });
  await test('installation seeds one active rate and one scheduler without rewarding historical purchases',async()=>{
    assert.equal((await program()).base_points,1);assert.equal(await receipt(old.order),undefined);
    assert.equal(await scalar("select count(*)::int from cron.job where jobname='ecocycle-marketplace-purchase-points' and schedule='* * * * *' and command='select reward_private.monitor_marketplace_purchases()'"),1);
  });
  await test('paid orders snapshot points but do not earn before delivery and seven days',async()=>{
    const {order}=await paid();assert.equal((await receipt(order)).points,80);
    await settle(order);assert.equal(await earnings(order),0);
    await q("update public.orders set order_status='completed',completed_at=now() where order_id=$1",[order]);
    await settle(order);assert.equal(await earnings(order),0);assert.equal((await receipt(order)).state,'pending');
  });
  await test('mature purchase credits once, updates lifetime tier and persists calculation evidence',async()=>{
    const {order}=await paid();await mature(order);const start=await scalar('select total_points from public.reward_account where reward_account_id=$1',[aa]);
    await settle(order);await settle(order);await scalar('select reward_private.monitor_marketplace_purchases()');
    assert.equal(await earnings(order),1);assert.equal((await receipt(order)).state,'credited');
    assert.equal(await scalar('select total_points from public.reward_account where reward_account_id=$1',[aa]),start+80);
    const row=(await q("select * from public.reward_transaction where source_type='marketplace_order' and source_id=$1",[order]))[0];
    assert.equal(row.calculation_breakdown.eligible_spend_cents,80000);assert.equal(row.calculation_breakdown.points,80);
    await actor(ids.a);assert.equal((await rpc('get_reward_wallet')).lifetime_earned_points,98);
  });
  // Customer-visible example, exercised only in this disposable database.
  // Move fixture delivery timestamps instead of changing the real seven-day policy.
  for (const [stage,offset,expected] of [
    ['one second before the return window closes',1,0],
    ['exactly at the inclusive seven-day boundary',0,0],
    ['one second after the return window closes',-1,69],
  ]) {
    await test(`RM698.90 purchase ${stage} credits ${expected} points`,async()=>{
      const {order}=await paid(false,698.90);
      const start=await scalar('select total_points from public.reward_account where reward_account_id=$1',[aa]);
      assert.equal((await receipt(order)).points,69);
      assert.equal((await receipt(order)).state,'pending');
      await q("update public.orders set order_status='completed',completed_at=now()-interval '7 days'+($2::int * interval '1 second') where order_id=$1",[order,offset]);
      // Invoke the same worker scheduled on the live database, twice, to verify
      // release and retry behavior without waiting or creating live rewards.
      await scalar('select reward_private.monitor_marketplace_purchases()');
      await scalar('select reward_private.monitor_marketplace_purchases()');
      assert.equal(await scalar('select total_points from public.reward_account where reward_account_id=$1',[aa]),start+expected);
      assert.equal(await earnings(order),expected ? 1 : 0);
      assert.equal((await receipt(order)).state,expected ? 'credited' : 'pending');
      await actor(ids.a);
      const history=await rpc('get_reward_history',{p_account_id:aa,p_source:'marketplace_order'});
      assert.equal(history.rows.filter(row=>row.source_type==='marketplace_order'&&row.source_id===order).length,expected ? 1 : 0);
    });
  }
  await test('voucher discount reduces earning spend and whole RM10 blocks round down',async()=>{
    const {order}=await paid(true);assert.equal((await receipt(order)).eligible_spend_cents,79500);
    assert.equal((await receipt(order)).points,79);await mature(order);await settle(order);assert.equal(await earnings(order),1);
  });
  await test('an unresolved return holds points even after the window and a rejection releases them',async()=>{
    const {order}=await paid();await mature(order);
    const id=await scalar("insert into public.return_request(order_id,customer_id,request_type,reason_code,details,status) values($1,$2,'return','defective','Fixture faulty product return','requested') returning return_id",[order,await scalar('select customer_id from public.orders where order_id=$1',[order])]);
    await settle(order);assert.equal(await earnings(order),0);
    await actor(ids.a);assert.equal((await rpc('get_marketplace_purchase_points',{p_order_id:order})).hold_for_return,true);
    await actor();await q("update public.return_request set status='rejected',admin_note='Fixture',decided_at=now() where return_id=$1",[id]);
    await settle(order);assert.equal(await earnings(order),1);
  });
  await test('verified full refund cancels pending points without affecting the refund or restored voucher',async()=>{
    const {order,checkout}=await paid(true);
    await actor(ids.admin);const ret=await scalar('select public.admin_cancel_marketplace_order($1,$2)',[order,'Fixture refund']);
    await actor(null,'service_role');await scalar('select public.marketplace_prepare_refund($1,$2,$3)',[ret,ids.admin,`pi_${checkout}`]);
    await scalar('select public.marketplace_apply_refund($1,$2,$3,$4,$5,$6)',[ret,`re_${ret}`,`pi_${checkout}`,79500,'myr','succeeded']);
    await actor();await settle(order);assert.equal(await earnings(order),0);assert.equal((await receipt(order)).state,'cancelled');
    assert.equal(await scalar('select payment_status from public.payment where order_id=$1',[order]),'refunded');
  });
  await test('pending purchases keep their original rate after admin changes the rule',async()=>{
    const {order}=await paid();const r=await program();await actor(ids.admin);
    const data={rule_key:r.rule_key,source_type:r.source_type,item_category:r.item_category,base_points:2,weight_points_per_kg:0,max_points:2147483647,campaign_bonus_points:0,effective_from:new Date(r.effective_from).toISOString()};
    await rpc('admin_save_reward_rule',{p_rule:JSON.stringify(data),p_rule_id:r.rule_id,p_expected:JSON.stringify(r)});
    await actor();await mature(order);await settle(order);assert.equal((await receipt(order)).points,80);
    const next=await paid();assert.equal((await receipt(next.order)).points,160);
  });
  await test('deactivating purchase earning stops new receipts while preserving existing promises',async()=>{
    const {order}=await paid(),r=await program();await actor(ids.admin);
    await rpc('admin_change_reward_rule_state',{p_rule_id:r.rule_id,p_active:false,p_expected:JSON.stringify(r)});
    await actor();const next=await paid();assert.equal(await receipt(next.order),undefined);
    await mature(order);await settle(order);assert.equal(await earnings(order),1);
  });
  await test('only the buyer or admin may read an order reward; no API role may award it',async()=>{
    const {order}=await paid();await actor(ids.a);assert.equal((await rpc('get_marketplace_purchase_points',{p_order_id:order})).points,80);
    await actor(ids.b);await rejects(()=>rpc('get_marketplace_purchase_points',{p_order_id:order}),/access denied/);
    await actor(ids.admin);assert.equal((await rpc('get_marketplace_purchase_points',{p_order_id:order})).points,80);
    for(const role of ['anon','authenticated','service_role']) {
      await actor(role==='authenticated'?ids.a:null,role);
      await rejects(()=>q('select * from reward_private.marketplace_purchase_reward'),/permission denied/);
      await rejects(()=>settle(order),/permission denied/);
    }
  });
  for(const [price,points] of [[9.99,0],[10,1],[19.99,1],[20,2]]) {
    await test(`product spending RM${price} earns ${points} whole points`,async()=>{
      const {order}=await paid(false,price);assert.equal((await receipt(order)).points,points);
      await mature(order);await settle(order);assert.equal(await earnings(order),points?1:0);
      assert.equal((await receipt(order)).state,points?'credited':'no_points');
    });
  }
  await test('duplicate paid callbacks and delivery updates cannot create another receipt or earning',async()=>{
    const {order,checkout}=await paid();await actor(null,'service_role');
    assert.equal(await scalar('select public.marketplace_complete_checkout($1,$2,$3,$4,$5)',[checkout,`cs_${checkout}`,80000,'myr',`pi_${checkout}`]),order);
    await actor();await mature(order);await settle(order);
    await q("update public.orders set order_status='completed' where order_id=$1",[order]);await settle(order);
    assert.equal(await earnings(order),1);assert.equal(await scalar('select count(*)::int from reward_private.marketplace_purchase_reward where order_id=$1',[order]),1);
  });
  await test('a failed wallet projection leaves the receipt pending and the batch can retry safely',async()=>{
    const {order}=await paid();await mature(order);
    await db.exec("create function public.qa_purchase_fail() returns trigger language plpgsql as $$ begin raise exception 'Fixture wallet failure'; end $$; create trigger zzzz_purchase_fail before update of reward_points on public.profiles for each row execute function public.qa_purchase_fail();");
    const balance=await scalar('select total_points from public.reward_account where reward_account_id=$1',[aa]);
    await scalar('select reward_private.monitor_marketplace_purchases()');
    assert.equal(await earnings(order),0);assert.equal((await receipt(order)).state,'pending');
    assert.equal(await scalar('select total_points from public.reward_account where reward_account_id=$1',[aa]),balance);
    await db.exec('drop trigger zzzz_purchase_fail on public.profiles; drop function public.qa_purchase_fail()');
    await scalar('select reward_private.monitor_marketplace_purchases()');assert.equal(await earnings(order),1);
  });
  await test('the seven-day boundary still allows a return and does not release points early',async()=>{
    const {order}=await paid();await q("update public.orders set order_status='completed',completed_at=now()-interval '7 days' where order_id=$1",[order]);
    await settle(order);assert.equal(await earnings(order),0);
    await actor(ids.a);await rpc('customer_request_return',{p_order_id:order,p_reason_code:'defective',p_details:'Fixture faulty product return'});
  });
  await test('late return inserts cannot race a credited purchase after the return window',async()=>{
    const {order}=await paid();await mature(order);await settle(order);
    const customer=await scalar('select customer_id from public.orders where order_id=$1',[order]);
    await rejects(()=>q("insert into public.return_request(order_id,customer_id,request_type,reason_code,details) values($1,$2,'return','defective','Fixture delayed transaction')",[order,customer]),/return window.*closed/);
    assert.equal(await earnings(order),1);
  });
  await purchaseWaitDemoScenarios({db,q,scalar,actor,rejects,test,root,ids,aa,paid,receipt,earnings});
}
