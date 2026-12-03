import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {readFile} from 'node:fs/promises';

export async function receiptGalleryScenarios({db,q,scalar,actor,ids,rpc,fixture,submission,test,rejects,customer}) {
  const migration = name => readFile(new URL('../../supabase/'+name,import.meta.url),'utf8');
  await db.exec(await migration('marketplace_customer_actions_20261125.sql'));
  // The embedded PostgreSQL runner has no cron worker. Exercise the scheduled SQL directly.
  await db.exec("create schema if not exists cron; create or replace function cron.schedule(text,text,text) returns bigint language sql as 'select 1::bigint'");
  for (const file of ['inspection_gallery_20261127.sql','receipt_deadlines_20261127.sql','buyback_receipt_all_methods_20261130.sql']) {
    const sql=(await migration(file)).replace('create extension if not exists pg_cron;','');
    await db.exec(sql); await db.exec(sql);
  }
  await test('Gallery verifies every private file, rolls back a bad submission, preserves the AI proof and caps attachments',async()=>{
    const f=await fixture(),args=await submission(f);
    const paths=Array.from({length:6},()=>ids.collector+'/'+f.task+'/'+randomUUID()+'.jpg');
    const submit=xs=>q('select public.collector_submit_inspection_v3($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)',[
      f.task,args.p_condition_answers,args.p_battery_health_pct,args.p_inspection_report,args.p_proposed_price,f.photo,
      args.p_preview_token,args.p_price_adjustment_reason,args.p_image_check,xs]);
    args.p_image_check.prediction='scratches';
    await rejects(()=>submit([]),/Record your physical check/);
    args.p_image_check.resolution_note='The collector checked the bare screen under diffuse light.';
    await rejects(()=>submit([paths[0]]),/Invalid supporting photo/);
    await actor();
    for(const p of paths) await q("insert into storage.objects(bucket_id,name) values('ecocycle-pickup-proofs',$1)",[p]);
    await actor(ids.collector);await rejects(()=>submit(paths),/six photos/);await submit(paths.slice(0,2));
    await actor(ids.customer);
    const review=await rpc('customer_collection_review',{p_booking_id:f.booking});
    assert.equal(review.proof_image_url,f.photo);assert.deepEqual(review.evidence_photos.map(x=>x.path),paths.slice(0,2));
    await actor(ids.collector);
    await rejects(()=>q('select public.collector_add_handover_photos($1,$2)',[f.task,[paths[2]]]),/assigned inspection/);
    await actor();
    await q("update pickup_inspection set offer_status='accepted' where pickup_task_id=$1",[f.task]);
    await q("update pickup_task set task_status='completed' where pickup_task_id=$1",[f.task]);
    await actor(ids.otherCollector);await rejects(()=>q('select public.collector_add_handover_photos($1,$2)',[f.task,[paths[2]]]),/assigned inspection/);
    await actor(ids.collector);
    for(let n=0;n<2;n++)await q('select public.collector_add_handover_photos($1,$2)',[f.task,[paths[2]]]);
    const final=await rpc('staff_inspection_review',{p_booking_id:f.booking});
    assert.equal(final.evidence_photos.length,3);assert.equal(final.evidence_photos[2].stage,'handover');
    assert.equal(final.proof_image_url,f.photo);
  });
  const tick=()=>db.exec('select private.confirm_due_receipts()');
  for(const method of ['cash','bank_transfer','duitnow']) await test('72-hour payment deadline, customer dispute, timeout and retry: '+method,async()=>{
    const f=await fixture();await actor();
    await q("insert into buyback_payout(booking_id,customer_id,payout_method,account_name,account_ref,bank_name,amount,payout_status) values($1,$2,$3,$4,$5,$6,450,'pending')",[f.booking,customer,method,method==='cash'?null:'QA holder',method==='cash'?null:'12345678',method==='bank_transfer'?'QA Bank':null]);
    await actor(ids.collector);
    await rpc('collector_submit_inspection_v2',await submission(f));
    await actor(ids.customer);
    await rpc('customer_respond_inspection',{p_booking_id:f.booking,p_accept:true});
    await actor();
    await q("update buyback_payout set payout_status='paid',paid_at=now()-interval '5 days',paid_by=$2,payout_ref='QA-TEST',transferred_at=now()-interval '5 days' where booking_id=$1",[f.booking,ids.admin]);
    const state=async()=> (await q('select *,receipt_due_at>now()+interval \'71 hours\' as full_window from buyback_payout where booking_id=$1',[f.booking]))[0];
    const bookingStatus=()=>scalar('select booking_status from booking_appointment where booking_id=$1',[f.booking]);
    if(method==='cash') {
      assert.equal(await bookingStatus(),'awaiting_customer');
      // An existing open cash handover gets a fresh window, even if recorded days ago.
      await q("update buyback_payout set receipt_due_at=null where booking_id=$1",[f.booking]);
      const upgrade=(await migration('buyback_receipt_all_methods_20261130.sql')).replace(/^begin;$/m,'').replace(/^commit;$/m,'');
      await db.exec(upgrade);
      const deadline=(await state()).receipt_due_at;
      await db.exec(upgrade);
      assert.deepEqual((await state()).receipt_due_at,deadline);
    }
    assert.equal((await state()).full_window,true);await tick();assert.equal((await state()).auto_received_at,null);
    await db.exec('savepoint manual_receipt');
    await actor(ids.customer);await rpc('customer_buyback_response',{p_booking_id:f.booking,p_action:'received'});
    await actor();await q("update buyback_payout set receipt_due_at=now()-interval '1 second' where booking_id=$1",[f.booking]);
    await tick();assert.equal(await bookingStatus(),'completed');assert.ok((await state()).received_at);assert.equal((await state()).auto_received_at,null);
    await db.exec('rollback to manual_receipt; release manual_receipt');
    const issue=()=>rpc('customer_buyback_response',{p_booking_id:f.booking,p_action:'issue',p_note:'The transfer has not arrived.'});
    await actor(ids.otherCustomer);await rejects(issue,/No payment/);
    await actor(ids.customer);await issue();
    await rejects(()=>rpc('customer_buyback_response',{p_booking_id:f.booking,p_action:'received'}),/enquiry is open/);
    await actor();await tick();assert.equal((await state()).receipt_due_at,null);
    await actor(ids.admin);await rpc('admin_resolve_buyback_issue',{p_booking_id:f.booking,p_note:'Reference and recipient checked.'});
    await actor();assert.equal((await state()).full_window,true);
    await q("update buyback_payout set receipt_due_at=now()-interval '1 second' where booking_id=$1",[f.booking]);
    await tick();await tick();assert.ok((await state()).auto_received_at);assert.equal((await state()).received_at,null);
    assert.equal(await bookingStatus(),'completed');
    assert.equal(await scalar('select task_status from pickup_task where pickup_task_id=$1',[f.task]),'completed');
    await actor(ids.customer);
    const review=await rpc('customer_collection_review',{p_booking_id:f.booking});
    assert.ok(review.payout_receipt.auto_received_at);assert.equal(review.payout_receipt.received_at,null);
    if(method==='cash') await rpc('customer_rate_collection',{p_booking_id:f.booking,p_process_rating:5,p_collector_rating:5});
    await actor();
    assert.equal(await scalar("select count(*) from notification where related_id=$1 and event_key='payout_auto_received'",[f.booking]),1);
    await actor(ids.customer);await issue();await actor();assert.equal((await state()).issue_status,'open');
  });
  await test('Delivered parcel only: suspend on investigation or return, preserve delivery date, confirm once',async()=>{
    const checkout=await scalar("insert into marketplace_checkout(customer_id,total_amount,delivery_address) values($1,12,'QA delivery address') returning checkout_id",[customer]);
    const order=await scalar("insert into orders(customer_id,total_amount,delivery_address,checkout_id) values($1,12,'QA delivery address',$2) returning order_id",[customer,checkout]);
    await q("insert into payment(order_id,payment_method,amount,payment_status,transaction_ref) values($1,'stripe',12,'paid',$2)",[order,randomUUID()]);
    const state=async()=>(await q('select * from orders where order_id=$1',[order]))[0];
    await q("update orders set order_status='shipped',shipped_at=now() where order_id=$1",[order]);assert.equal((await state()).receipt_due_at,null);
    await q("update orders set order_status='completed',completed_at=now() where order_id=$1",[order]);
    const delivered=(await state()).completed_at;assert.ok((await state()).receipt_due_at);
    await tick();assert.equal((await state()).auto_received_at,null);
    await db.exec('savepoint manual_delivery');
    await actor(ids.customer);await rpc('customer_acknowledge_delivery',{p_order_id:order});
    await actor();await q("update orders set receipt_due_at=now()-interval '1 second' where order_id=$1",[order]);
    await tick();assert.ok((await state()).customer_received_at);assert.equal((await state()).auto_received_at,null);
    await db.exec('rollback to manual_delivery; release manual_delivery');
    const report=()=>rpc('review_parcel_receipt',{p_order_id:order});
    await actor(ids.otherCustomer);await rejects(report,/not available/);await actor(ids.customer);await report();
    await actor();await tick();assert.equal((await state()).receipt_due_at,null);
    await actor(ids.admin);await rpc('review_parcel_receipt',{p_order_id:order,p_resolve:true,p_note:'Courier delivered the missing package.'});
    await actor();await q("update orders set receipt_due_at=now()-interval '1 second' where order_id=$1",[order]);
    await q("insert into return_request(order_id,customer_id,request_type,reason_code,details) values($1,$2,'return','defective','QA returned product')",[order,customer]);
    await tick();assert.equal((await state()).auto_received_at,null);
    await q("update return_request set status='withdrawn',withdrawn_at=now() where order_id=$1",[order]);
    await tick();await tick();const end=await state();assert.ok(end.auto_received_at);assert.equal(end.customer_received_at,null);
    assert.deepEqual(end.completed_at,delivered);
    await actor(ids.customer);await report();await actor();assert.ok((await state()).parcel_issue_at);
  });
}
