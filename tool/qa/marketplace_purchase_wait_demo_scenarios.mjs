import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';

export async function purchaseWaitDemoScenarios({db,q,scalar,actor,rejects,test,root,ids,aa,paid,receipt,earnings}) {
  await actor();
  // Mirror the existing private approved-account table in this isolated harness.
  await db.exec(`create schema smart_bin_demo_private;
    create table smart_bin_demo_private.access (
      customer_id uuid primary key references public.customer(customer_id),
      enabled boolean not null, granted_by uuid not null references public.profiles(id),
      updated_at timestamptz not null default now());
    alter table smart_bin_demo_private.access enable row level security;
    revoke all on schema smart_bin_demo_private from public,anon,authenticated,service_role;
    revoke all on smart_bin_demo_private.access from public,anon,authenticated,service_role;`);
  const customer=await scalar('select customer_id from public.customer where user_id=$1',[ids.a]);
  await q('insert into smart_bin_demo_private.access(customer_id,enabled,granted_by) values($1,true,$2)',[customer,ids.admin]);
  await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");
  const snapshot=async()=>({
    orders:await q('select * from public.orders order by order_id'),
    receipts:await q("select to_jsonb(r)-'demo_wait_skipped_at' as r from reward_private.marketplace_purchase_reward r order by order_id"),
    wallets:await q('select * from public.reward_account order by reward_account_id'),
    ledger:await q('select * from public.reward_transaction order by reward_transaction_id'),
    rules:await q('select * from public.reward_rule order by rule_id'),
    vouchers:await q('select * from public.reward_redemption order by redemption_id'),
  });
  const before=await snapshot();
  await db.exec(await readFile(new URL('supabase/marketplace_purchase_wait_demo_20261122.sql',root),'utf8'));
  await test('installed demo definitions, schema, private permissions and normal infrastructure verify',async()=>{
    const [checks]=await q(await readFile(new URL('tool/qa/marketplace_purchase_wait_demo_verify.sql',root),'utf8'));
    assert.equal(Object.keys(checks).length,16);assert.ok(Object.values(checks).every(v=>v===true));
  });
  await test('demo installation changes no existing order, rate, wallet, ledger or voucher',async()=>{
    assert.deepEqual(await snapshot(),before);
    assert.equal(await scalar('select count(*)::int from reward_private.marketplace_purchase_reward where demo_wait_skipped_at is not null'),0);
  });
  const read=order=>scalar('select public.get_marketplace_purchase_points($1)',[order]);
  const skip=order=>scalar('select public.demo_skip_marketplace_purchase_wait($1)',[order]);
  const balance=()=>scalar('select total_points from public.reward_account where reward_account_id=$1',[aa]);
  async function purchase({demo=true,delivered=true,price=698.90}={}) {
    const {order}=await paid(false,price);
    if(demo) await q("update public.marketplace_product set product_name='[DEMO] Reward test' where product_id in(select product_id from public.order_item where order_id=$1)",[order]);
    if(delivered) await q("update public.orders set order_status='completed',completed_at=now() where order_id=$1",[order]);
    return order;
  }
  await test('approved buyer sees a demo button only for their own demo purchase',async()=>{
    const order=await purchase();await actor(ids.a);
    const value=await read(order);assert.equal(value.demo_skip_available,true);assert.equal(value.can_skip_demo_wait,true);
    await actor(ids.admin);assert.equal((await read(order)).demo_skip_available,false);
    await rejects(()=>skip(order),/access denied/i);
    await actor(ids.b);await rejects(()=>skip(order),/access denied/i);
    await rejects(()=>read(order),/access denied/i);
  });
  await test('demo credits the normal wallet/history once using the original rate without backdating delivery',async()=>{
    const order=await purchase();const start=await balance();
    const original=(await q('select * from public.orders where order_id=$1',[order]))[0];
    const originalReceipt=await receipt(order);
    await actor(ids.a);let value=await skip(order);
    assert.equal(value.state,'credited');assert.equal(value.points,69);assert.ok(value.demo_wait_skipped_at);
    assert.equal(value.demo_skip_available,false);
    await skip(order);await actor();await scalar('select reward_private.monitor_marketplace_purchases()');
    assert.equal(await earnings(order),1);assert.equal(await balance(),start+69);
    assert.deepEqual((await q('select * from public.orders where order_id=$1',[order]))[0],original);
    assert.deepEqual((await receipt(order)).eligible_at,originalReceipt.eligible_at);
    const ledger=(await q("select * from public.reward_transaction where source_type='marketplace_order' and source_id=$1",[order]))[0];
    assert.equal(ledger.calculation_breakdown.demo_wait_skipped,true);
    assert.equal(await scalar("select count(*)::int from public.audit_log where action='marketplace.purchase_wait_skipped' and target_id=$1",[order]),1);
    await actor(ids.a);const history=await scalar("select public.get_reward_history($1,p_source=>'marketplace_order')",[aa]);
    assert.equal(history.rows.filter(r=>r.source_id===order).length,1);
  });
  await test('ordinary purchases retain the seven-day wait even for approved demo accounts',async()=>{
    const order=await purchase({demo:false});const start=await balance();await actor(ids.a);
    assert.equal((await read(order)).demo_skip_available,false);
    await rejects(()=>skip(order),/demo purchase/);
    await actor();await scalar('select reward_private.monitor_marketplace_purchases()');
    await scalar('select reward_private.settle_marketplace_purchase($1)',[order]);
    assert.equal(await balance(),start);assert.equal((await receipt(order)).state,'pending');
    assert.equal((await receipt(order)).demo_wait_skipped_at,null);
  });
  await test('normal seven-day boundaries and eventual exact-once credit remain intact after the demo update',async()=>{
    for (const [offset,expected] of [['1 second',0],['0 seconds',0],['-1 second',1]]) {
      const order=await purchase({demo:false,delivered:false});
      await q("update public.orders set order_status='completed',completed_at=now()-interval '7 days'+$2::interval where order_id=$1",[order,offset]);
      await scalar('select reward_private.settle_marketplace_purchase($1)',[order]);
      await scalar('select reward_private.settle_marketplace_purchase($1)',[order]);
      assert.equal(await earnings(order),expected);assert.equal((await receipt(order)).demo_wait_skipped_at,null);
    }
  });
  await test('retrying an already credited demo after switching demos off makes no further change',async()=>{
    const order=await purchase();await actor(ids.a);await skip(order);await actor();const start=await balance();
    await q("update private.app_setting set enabled=false where setting_key='demo_arrival'");await actor(ids.a);
    assert.equal((await skip(order)).state,'credited');await actor();assert.equal(await balance(),start);
    assert.equal(await earnings(order),1);
    assert.equal(await scalar("select count(*)::int from public.audit_log where action='marketplace.purchase_wait_skipped' and target_id=$1",[order]),1);
  });
  await test('delivery must be complete before the demo can skip waiting',async()=>{
    const order=await purchase({delivered:false});await actor(ids.a);
    assert.equal((await read(order)).demo_skip_available,true);assert.equal((await read(order)).can_skip_demo_wait,false);
    await rejects(()=>skip(order),/Complete delivery/);
    await actor();assert.equal((await receipt(order)).demo_wait_skipped_at,null);assert.equal(await earnings(order),0);
  });
  await test('disabled demo switch and unapproved/inactive accounts cannot release points',async()=>{
    const order=await purchase();
    await q("update private.app_setting set enabled=false where setting_key='demo_arrival'");await actor(ids.a);
    assert.equal((await read(order)).demo_skip_available,false);await rejects(()=>skip(order),/Demo shortcuts are off/);
    await actor();await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");
    await q('update smart_bin_demo_private.access set enabled=false where customer_id=$1',[customer]);await actor(ids.a);
    assert.equal((await read(order)).demo_skip_available,false);await rejects(()=>skip(order),/approved demo account/);
    await actor();await q('update smart_bin_demo_private.access set enabled=true where customer_id=$1',[customer]);
    await q("update public.profiles set status='inactive' where id=$1",[ids.a]);await actor(ids.a);
    await rejects(()=>skip(order),/access denied/i);
  });
  await test('unresolved returns block a demo release and rejected returns allow it',async()=>{
    const order=await purchase();const id=await scalar("insert into public.return_request(order_id,customer_id,request_type,reason_code,details,status) values($1,$2,'return','defective','QA return awaiting review','requested') returning return_id",[order,customer]);
    await actor(ids.a);assert.equal((await read(order)).can_skip_demo_wait,false);await rejects(()=>skip(order),/Resolve the return/);
    await actor();assert.equal((await receipt(order)).demo_wait_skipped_at,null);
    await q("update public.return_request set status='approved' where return_id=$1",[id]);await actor(ids.a);
    await rejects(()=>skip(order),/Resolve the return/);
    await actor();await q("update public.return_request set status='rejected',admin_note='QA rejection',decided_at=now() where return_id=$1",[id]);
    await actor(ids.a);assert.equal((await skip(order)).state,'credited');
  });
  await test('credited demo closes future returns even though recorded delivery is unchanged',async()=>{
    const order=await purchase();await actor(ids.a);await skip(order);
    await rejects(()=>scalar('select public.customer_request_return($1,$2,$3)',[order,'defective','QA late demo return']),/return window.*closed/i);
  });
  await test('cancelled and refunded purchases cannot be demo credited',async()=>{
    for(const status of ['cancelled','refunded']) {
      const order=await purchase();await q('update public.orders set order_status=$2 where order_id=$1',[order,status]);
      await actor(ids.a);assert.equal((await read(order)).can_skip_demo_wait,false);
      await rejects(()=>skip(order),/Only pending/);await actor();assert.equal(await earnings(order),0);
    }
  });
  await test('zero-point purchases do not expose the demo action',async()=>{
    const order=await purchase({price:9.99});await actor(ids.a);assert.equal((await read(order)).demo_skip_available,false);
    await rejects(()=>skip(order),/Only pending/);
  });
  await test('wallet failure rolls back the shortcut marker, credit and audit together',async()=>{
    const order=await purchase();const start=await balance();
    await db.exec("create function public.qa_demo_wallet_fail() returns trigger language plpgsql as $$ begin raise exception 'Fixture wallet failure'; end $$; create trigger zzzz_demo_fail before update of reward_points on public.profiles for each row execute function public.qa_demo_wallet_fail();");
    await actor(ids.a);await rejects(()=>skip(order),/Fixture wallet failure/);await actor();
    assert.equal(await balance(),start);assert.equal(await earnings(order),0);assert.equal((await receipt(order)).demo_wait_skipped_at,null);
    assert.equal(await scalar("select count(*)::int from public.audit_log where action='marketplace.purchase_wait_skipped' and target_id=$1",[order]),0);
    await db.exec('drop trigger zzzz_demo_fail on public.profiles; drop function public.qa_demo_wallet_fail()');
    await actor(ids.a);assert.equal((await skip(order)).state,'credited');
  });
  await test('mandatory demo audit failure rolls the wallet and marker back as well',async()=>{
    const order=await purchase();const start=await balance();
    await db.exec("create function public.qa_demo_audit_fail() returns trigger language plpgsql as $$ begin if new.action='marketplace.purchase_wait_skipped' then raise exception 'Fixture demo audit failure'; end if; return new; end $$; create trigger zzzz_demo_audit_fail before insert on public.audit_log for each row execute function public.qa_demo_audit_fail();");
    await actor(ids.a);await rejects(()=>skip(order),/Fixture demo audit failure/);await actor();
    assert.equal(await balance(),start);assert.equal(await earnings(order),0);assert.equal((await receipt(order)).demo_wait_skipped_at,null);
    await db.exec('drop trigger zzzz_demo_audit_fail on public.audit_log; drop function public.qa_demo_audit_fail()');
    await actor(ids.a);assert.equal((await skip(order)).state,'credited');
  });
  await test('clients cannot set the private skip timestamp or call private settlement',async()=>{
    const order=await purchase();
    for(const role of ['anon','authenticated','service_role']) {
      await actor(role==='authenticated'?ids.a:null,role);
      await rejects(()=>q('update reward_private.marketplace_purchase_reward set demo_wait_skipped_at=now() where order_id=$1',[order]),/permission denied/);
      await rejects(()=>scalar('select reward_private.settle_marketplace_purchase($1)',[order]),/permission denied/);
      if(role!=='authenticated') await rejects(()=>skip(order),/permission denied/);
    }
  });
}
