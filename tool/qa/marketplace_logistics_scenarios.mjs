import {returnTrackingScenarios} from './return_tracking_scenarios.mjs';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

export async function logisticsScenarios({db, q, scalar, actor, rejects, test, root, ids, voucherCheckout}) {
  const sql = await readFile(new URL('supabase/marketplace_logistics_20261124.sql',root),'utf8');
  await actor();
  await db.exec(sql);
  await db.exec(sql);
  async function purchase(productName) {
    const {checkout,product} = await voucherCheckout();
    await scalar('select public.marketplace_release_checkout($1)',[checkout]);
    if (productName) await q('update public.marketplace_product set product_name=$2 where product_id=$1',[product,productName]);
    const args = [ids.a,JSON.stringify([{product_id:product,quantity:1}]),'16 Jalan Melati, Segamat','Nur Aina','012-345 6789','85000'];
    const reserve='select public.marketplace_reserve_delivery_checkout($1,$2,$3,$4,$5,$6)';
    await rejects(()=>scalar(reserve,[...args.slice(0,5),'85']),/postcode/);
    const fresh = await scalar(reserve,args);
    await scalar('select public.marketplace_attach_stripe_session($1,$2)',[fresh,'cs_'+fresh]);
    const order=await scalar("select public.marketplace_complete_checkout($1,$2,80000,'myr',$3)",[fresh,'cs_'+fresh,'pi_'+fresh]);
    await actor();
    return order;
  }
  const ship=(order,number,old=null,reason=null,checked=[])=>scalar(
    "select public.admin_save_marketplace_shipment($1,'J&T Express',$2,$3,$4,$5,$6)",[order,number,old?'J&T Express':null,old,reason,checked]);
  await test('recipient snapshot survives profile edits; legacy orders keep their original address',async()=>{
    const order=await purchase();
    await q("update public.profiles set display_name='Changed' where id=$1",[ids.a]);
    assert.deepEqual((await q('select recipient_name,recipient_phone,delivery_postcode from public.orders where order_id=$1',[order]))[0],
      {recipient_name:'Nur Aina',recipient_phone:'0123456789',delivery_postcode:'85000'});
    assert.ok(await scalar('select exists(select 1 from public.orders where recipient_name is null and delivery_address is not null)'));
  });
  await test('duplicate review, retry, stale correction and notification are consistent',async()=>{
    const order=await purchase();
    const other=await scalar("update public.orders set courier_name='J&T Express',tracking_no='QA1234' where order_id=(select order_id from public.orders where order_id<>$1 limit 1) returning order_id",[order]);
    await actor(ids.a);await rejects(()=>ship(order,'QA1234'),/administrator/);
    await actor(ids.admin);assert.deepEqual(await ship(order,'QA1234'),[other]);
    assert.equal(await scalar('select order_status from public.orders where order_id=$1',[order]),'processing');
    await rejects(()=>scalar("select public.admin_ship_marketplace_order($1,'J&T Express','QA1234')",[order]),/duplicate/);
    assert.deepEqual(await ship(order,'QA1234',null,null,[other]),[]);
    await rejects(()=>ship(order,'QA5678','QA1234',''),/Explain/);
    await ship(order,'QA5678','QA1234','Corrected one digit');
    await ship(order,'QA5678','QA1234','Corrected one digit');
    await rejects(()=>ship(order,'QA9999','QA1234','Old browser tab'),/changed/);
    await actor();
    assert.equal(await scalar("select count(*)::int from public.notification where related_id=$1 and title='Tracking details corrected'",[order]),1);
    assert.equal(await scalar("select details->>'previous_tracking' from public.audit_log where target_id=$1 and action='order.tracking_corrected'",[order]),'QA1234');
  });
  await test('open cancellation blocks shipment; unconfirmed and unpaid orders cannot be delivered',async()=>{
    const order=await purchase();
    await actor(ids.a);await scalar("select public.customer_request_return($1,'other','Cancel before shipment')",[order]);
    await actor(ids.admin);await rejects(()=>ship(order,'QA1234'),/paid order/);
    await rejects(()=>scalar("select public.admin_confirm_marketplace_delivery($1,now(),'customer',null,null)",[order]),/paid, shipped/);
    await actor();await q('delete from public.return_request where order_id=$1',[order]);await q("update public.payment set payment_status='refunded' where order_id=$1",[order]);
    await actor(ids.admin);await rejects(()=>ship(order,'QA1234'),/paid order/);
  });
  for(const days of [1,8]) await test('actual delivery '+days+' days ago sets return and points deadlines',async()=>{
    const order=await purchase();
    await actor(ids.admin);await ship(order,'QA1234');
    await actor();await q("update public.orders set created_at=now()-interval '12 days', shipped_at=now()-interval '10 days' where order_id=$1",[order]);
    const delivery=(interval,basis='courier',tracking='QA1234')=>scalar("select public.admin_confirm_marketplace_delivery($1,now()-$2::interval,$3,'J&T Express',$4)",[order,interval,basis,tracking]);
    await actor(ids.admin);
    await rejects(()=>delivery('-1 hour'),/between/);await rejects(()=>delivery('11 days'),/between/);
    await rejects(()=>delivery('1 day',''),/source/);await rejects(()=>delivery('1 day','courier','old'),/changed/);
    await rejects(()=>scalar("select public.admin_advance_marketplace_order($1,'completed')",[order]),/updated/);
    await delivery(days+' days');await delivery(days+' days');
    await actor();assert.ok(await scalar("select delivery_recorded_by=$2 and delivery_recorded_at-completed_at=$3::interval from public.orders where order_id=$1",[order,ids.admin,days+' days']));
    assert.equal(await scalar("select r.eligible_at=o.completed_at+interval '7 days' from reward_private.marketplace_purchase_reward r join public.orders o using(order_id) where order_id=$1",[order]),true);
    await actor(ids.a);const request=()=>scalar("select public.customer_request_return($1,'damaged_in_delivery','Screen arrived damaged')",[order]);
    if(days===1)assert.ok(await request());else await rejects(request,/7 days|window/i);
  });
  await returnTrackingScenarios({db,q,scalar,actor,rejects,test,root,ids,purchase,ship});
}
