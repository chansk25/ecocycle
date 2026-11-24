import assert from 'node:assert/strict';
import {readFile,writeFile} from 'node:fs/promises';
import {join} from 'node:path';
import {findOrCreateRefund,verifyRefund,applyRefund} from '../../supabase/functions/_shared/marketplace_refund.ts';

export async function returnTrackingScenarios({db,q,scalar,actor,rejects,test,root,ids,purchase,ship}) {
  await actor();
  const migration=await readFile(new URL('supabase/marketplace_return_tracking_20261124.sql',root),'utf8');
  await db.exec(migration);await db.exec(migration);
  const actions = await readFile(new URL('supabase/marketplace_customer_actions_20261125.sql',root),'utf8');
  await db.exec(actions);
  await db.exec(actions);
  const address='EcoCycle QA Returns, 16 Jalan Melati, 85000 Segamat, Johor';
  const note='Include the charging cable for the power test.';
  const instructions=(id,deadline=null)=>scalar('select public.admin_issue_return_instructions($1,$2,$3,$4)',[id,address,note,deadline]);
  const submit=(id,tracking='RET85001234',previous=null,path=null)=>scalar(
    "select public.customer_submit_return_shipment($1,'Pos Laju',$2,$3,$4,$5)",[id,tracking,path,previous?'Pos Laju':null,previous]);
  const receive=id=>scalar('select public.admin_receive_marketplace_return($1)',[id]);
  const inspect=(id,pass)=>scalar('select public.admin_inspect_marketplace_return($1,$2,$3)',[id,pass,pass?'Serial matches. Device and accessories verified.':'Serial number needs a second check.']);
  const prepare=(id,pi)=>scalar('select public.marketplace_prepare_refund($1,$2,$3)',[id,ids.admin,pi]);
  async function requested(order) {
    await actor(ids.admin);await ship(order,'OUT85001234');
    await scalar("select public.admin_confirm_marketplace_delivery($1,now(),'courier','J&T Express','OUT85001234')",[order]);
    await actor(ids.a);return scalar("select public.customer_request_return($1,'defective','Device loses power during normal use.')",[order]);
  }
  await test('customer delivery acknowledgement and pending-return withdrawal', async () => {
    const order = await purchase();
    const acknowledge = () => scalar('select public.customer_acknowledge_delivery($1)',[order]);
    const withdraw = id => scalar('select public.customer_withdraw_return($1)',[id]);
    await actor(ids.a); await rejects(acknowledge,/delivered/);
    const id = await requested(order);
    await actor(ids.b); await rejects(acknowledge,/not found/); await rejects(()=>withdraw(id),/not found/);
    await actor(ids.a);
    const delivery = await scalar('select completed_at from public.orders where order_id=$1',[order]);
    const first = await acknowledge();
    assert.equal(String(await acknowledge()),String(first));
    assert.equal(String(await scalar('select completed_at from public.orders where order_id=$1',[order])),String(delivery));
    await withdraw(id); await withdraw(id);
    assert.equal(await scalar('select status from public.return_request where return_id=$1',[id]),'withdrawn');
    await actor(ids.admin); await rejects(()=>instructions(id),/awaiting|approved|review/i);
    await actor(ids.a);
    const next = await scalar("select public.customer_request_return($1,'defective','The charging port is faulty.')",[order]);
    assert.notEqual(next,id);
    await actor(ids.admin); await instructions(next);
    await actor(ids.a); await rejects(()=>withdraw(next),/awaiting review/);
  });
  await test('physical return: customer posts, admin receives and inspects, Stripe settles once',async()=>{
    const order=await purchase('Refurbished smartphone 128GB');const snapshots={};
    // Reads from the real disposable PostgreSQL rows for the external UI walkthrough.
    async function capture(stage){
      await actor(ids.a);
      snapshots[stage]=await scalar(`select to_jsonb(o)||jsonb_build_object(
        'return_request',(select to_jsonb(r) from public.return_request r where r.order_id=o.order_id),
        'payment',(select to_jsonb(p) from public.payment p where p.order_id=o.order_id),
        'order_item',(select jsonb_agg(to_jsonb(i)) from public.order_item i where i.order_id=o.order_id))
        from public.orders o where o.order_id=$1`,[order]);
    }
    await capture('processing');
    await actor(ids.admin);await ship(order,'OUT85001234');await capture('shipped');
    await actor(ids.admin);await scalar("select public.admin_confirm_marketplace_delivery($1,now(),'courier','J&T Express','OUT85001234')",[order]);
    await capture('delivered');
    const id=await scalar("select public.customer_request_return($1,'defective','Device loses power during normal use.')",[order]);await capture('requested');
    const pi=snapshots.delivered.payment.transaction_ref;
    await actor(ids.admin);await rejects(()=>scalar("select public.admin_decide_return($1,true,null)",[id]),/instructions/);
    await instructions(id);await instructions(id);await capture('approved');
    assert.equal(snapshots.approved.return_request.return_address,address);
    assert.equal(await scalar("select count(*)::int from public.notification where related_id=$1 and title='Return approved'",[order]),1);
    await actor(null,'service_role');await rejects(()=>prepare(id,pi),/inspection/);
    await actor(ids.admin);await rejects(()=>receive(id),/submit return tracking/);
    await actor(ids.b);await rejects(()=>submit(id),/awaiting shipment/);
    await actor(ids.a);await rejects(()=>submit(id,'?'),/valid tracking/);
    await submit(id);await submit(id);await capture('sent');
    assert.equal(snapshots.sent.tracking_no,'OUT85001234');
    await actor(ids.admin);await receive(id);await receive(id);await capture('received');
    await actor(ids.a);await rejects(()=>submit(id,'ANOTHER123','RET85001234'),/awaiting shipment/);
    await actor(null,'service_role');await rejects(()=>prepare(id,pi),/inspection/);
    await actor(ids.admin);await inspect(id,false);await capture('failed');
    await actor(null,'service_role');await rejects(()=>prepare(id,pi),/inspection/);
    await actor(ids.admin);await inspect(id,true);await capture('passed');
    await actor(null,'service_role');const intent=await prepare(id,pi);
    const refund={id:'re_fixture8500',payment_intent:pi,amount:intent.amount_cents,currency:'myr',status:'pending',metadata:{return_id:id,order_id:order}};
    let posts=0;
    async function stripe(url,options){
      if(String(url).includes('refunds?'))return Response.json({data:[],has_more:false});
      if(options?.method==='POST'){posts++;assert.equal(options.headers['Idempotency-Key'],'refund-'+id);
        assert.equal(options.body.get('amount'),String(intent.amount_cents));}
      return Response.json(refund);
    }
    const rpc={rpc:async(name,args)=>{assert.equal(name,'marketplace_apply_refund');
      await scalar('select public.marketplace_apply_refund($1,$2,$3,$4,$5,$6,$7)',Object.values(args));return {error:null};}};
    const pending=await findOrCreateRefund('fixture',intent,stripe);verifyRefund(intent,pending);await applyRefund(rpc,id,pending);
    await capture('pending');assert.equal(snapshots.pending.payment.payment_status,'paid');
    await actor(ids.admin);await rejects(()=>inspect(id,false),/locked/);
    await actor(null,'service_role');const retry=await prepare(id,pi);refund.status='succeeded';
    const done=await findOrCreateRefund('fixture',retry,stripe);verifyRefund(retry,done);
    await applyRefund(rpc,id,done);await applyRefund(rpc,id,done);await capture('refunded');
    assert.equal(posts,1);assert.equal(snapshots.refunded.payment.payment_status,'refunded');
    assert.equal(snapshots.refunded.order_status,'refunded');assert.equal(snapshots.refunded.return_request.status,'refunded');
    await actor();assert.equal(await scalar('select product_status from public.marketplace_product join public.order_item using(product_id) where order_id=$1',[order]),'archived');
    if(process.env.ECOCYCLE_RETURN_QA_DIR)await writeFile(join(process.env.ECOCYCLE_RETURN_QA_DIR,'stages.json'),JSON.stringify(snapshots,null,2));
  });
  await test('posting deadline, renewal, private evidence, corrections and stale tabs',async()=>{
    const order=await purchase();const id=await requested(order);
    await actor(ids.admin);await instructions(id);
    // Simulate an already approved pre-migration row with no posting instructions.
    await actor();await q('update public.return_request set return_address=null,ship_by=null where return_id=$1',[id]);
    await actor(ids.admin);await rejects(()=>receive(id),/submit return tracking/);await instructions(id);
    await actor();const expired=await scalar("update public.return_request set ship_by=now()-interval '1 day' where return_id=$1 returning ship_by",[id]);
    await actor(ids.a);await rejects(()=>submit(id),/deadline/);
    await actor(ids.admin);await instructions(id,expired);
    const path=ids.a+'/'+id+'/receipt.jpg';
    const upload=()=>q("insert into storage.objects(bucket_id,name) values('ecocycle-return-proofs',$1)",[path]);
    const read=()=>scalar("select count(*)::int from storage.objects where bucket_id='ecocycle-return-proofs' and name=$1",[path]);
    await actor(ids.b);await rejects(upload,/row-level security|permission/);
    await actor(ids.a);await rejects(()=>submit(id,'RET85001234',null,path),/proof first/);
    await upload();await submit(id,'RET85001234',null,path);
    await submit(id,'RET85001235','RET85001234');await rejects(()=>submit(id,'RET85001236','RET85001234'),/changed/);
    assert.equal(await read(),1);await actor(ids.b);assert.equal(await read(),0);await actor(ids.admin);assert.equal(await read(),1);
    assert.equal(await scalar('select shipping_proof_path from public.return_request where return_id=$1',[id]),path);
  });
  await test('pre-shipment cancellation can still prepare its refund without a parcel',async()=>{
    const order=await purchase();await actor(ids.admin);
    const id=await scalar("select public.admin_cancel_marketplace_order($1,'Cancel before dispatch')",[order]);
    await rejects(()=>instructions(id),/awaiting instructions/);
    await actor(null,'service_role');const pi=await scalar('select transaction_ref from public.payment where order_id=$1',[order]);assert.ok(await prepare(id,pi));
  });
}
