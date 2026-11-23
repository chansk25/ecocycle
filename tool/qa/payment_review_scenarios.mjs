import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';

export async function paymentReviewScenarios({db,q,scalar,actor,rejects,test,root,ids,voucherCheckout}) {
  await actor();
  for(const file of ['collector_accounts_buyback_20261117','payment_review_20261124','payment_review_20261124']){
    await db.exec(await readFile(new URL('supabase/'+file+'.sql',root),'utf8'));
  }
  await test('never-submitted recovery releases stock and voucher only after the setup grace period',async()=>{
    const {checkout,entitlement,product}=await voucherCheckout();
    await scalar('select public.marketplace_release_checkout($1)',[checkout]);
    const key=await scalar('select public.marketplace_reserve_reviewable_checkout($1,$2,$3)',[ids.a,JSON.stringify([{product_id:product,quantity:1}]),'Preview delivery address']);
    await scalar('select public.marketplace_apply_reward_voucher($1,$2,$3,$4)',[key,ids.a,entitlement,79500]);
    assert.equal((await scalar('select public.marketplace_review_submission($1)',[key])).state,'preparing');
    await actor();await q("update public.marketplace_checkout set created_at=now()-interval '5 minutes' where checkout_id=$1",[key]);
    await actor(ids.admin);
    assert.ok((await scalar('select public.admin_checkout_review_queue()')).some(row=>row.checkout_id===key));
    await actor(ids.b);await rejects(()=>scalar('select public.admin_checkout_review_queue()'),/administrator/);
    await actor(null,'service_role');assert.equal((await scalar('select public.marketplace_review_submission($1)',[key])).state,'expired');
    await rejects(()=>scalar('select public.marketplace_begin_submission($1,$2,$3)',[key,'form','acct/test']),/closed/);
    await actor();assert.equal(await scalar('select redemption_status from public.reward_redemption where redemption_id=$1',[entitlement]),'issued');
    assert.equal(await scalar('select product_status from public.marketplace_product where product_id=$1',[product]),'available');
  });
  await test('a reconciler with a stale observation cannot release an attached session',async()=>{
    const {checkout,product}=await voucherCheckout();
    await scalar('select public.marketplace_release_checkout($1)',[checkout]);
    const id=await scalar('select public.marketplace_reserve_reviewable_checkout($1,$2,$3)',[ids.a,JSON.stringify([{product_id:product,quantity:1}]),'Fixture address for review']);
    await scalar("select public.marketplace_begin_submission($1,'expires_at=1900000000','acct_fixture/test')",[id]);
    const saved=await scalar('select public.marketplace_review_submission($1)',[id]);
    const release=(context)=>scalar('select public.marketplace_release_unmatched_submission($1,$2,$3)',[id,context,saved.submitted_at]);
    assert.equal(await release('acct_other/test'),'processing');
    await scalar('select public.marketplace_attach_stripe_session($1,$2)',[id,'cs_'+id]);
    assert.equal(await release('acct_fixture/test'),'processing');
    await actor();assert.equal(await scalar('select product_status from public.marketplace_product where product_id=$1',[product]),'reserved');
  });
  await test('legacy checkout has no proof of non-submission; pending wallet credit is owner-scoped and separate',async()=>{
    const {checkout}=await voucherCheckout();
    assert.equal((await scalar('select public.marketplace_review_submission($1)',[checkout])).state,'creating');
    const order=await scalar("select public.marketplace_complete_checkout($1,$2,80000,'myr',$3)",[checkout,'cs_'+checkout,'pi_'+checkout]);
    await actor(ids.a);const wallet=await scalar('select public.payment_reward_wallet()');
    assert.ok(wallet.pending_purchases.some(p=>p.order_id===order && p.points>0 && !p.held));
    assert.equal(wallet.total_points,(await scalar('select public.get_reward_wallet()')).total_points);
    await actor(ids.b);assert.ok(!(await scalar('select public.payment_reward_wallet()')).pending_purchases.some(p=>p.order_id===order));
  });
  for (const expired of [false,true]) {
    await test('refund releases held purchase points and reports voucher '+(expired?'expired':'restored'),async()=>{
      const {checkout,entitlement}=await voucherCheckout();
      await scalar('select public.marketplace_apply_reward_voucher($1,$2,$3,$4)',[checkout,ids.a,entitlement,79500]);
      const order=await scalar("select public.marketplace_complete_checkout($1,$2,79500,'myr',$3)",[checkout,'cs_'+checkout,'pi_'+checkout]);
      await actor(ids.admin);const ret=await scalar('select public.admin_cancel_marketplace_order($1,$2)',[order,'Fixture full refund verification']);
      await actor(ids.a);assert.ok((await scalar('select public.payment_reward_wallet()')).pending_purchases.some(p=>p.order_id===order && p.held));
      if(expired){await actor();await q("update public.reward_redemption set issued_at=now()-interval '2 days',expires_at=now()-interval '1 day' where redemption_id=$1",[entitlement]);}
      await actor(null,'service_role');await scalar('select public.marketplace_prepare_refund($1,$2,$3)',[ret,ids.admin,'pi_'+checkout]);
      await scalar("select public.marketplace_apply_refund($1,$2,$3,79500,'myr','succeeded')",[ret,'re_'+ret,'pi_'+checkout]);
      await actor(ids.a);assert.equal(await scalar('select public.refund_voucher_outcome(o) from public.orders o where order_id=$1',[order]),expired?'expired':'restored');
      assert.ok(!(await scalar('select public.payment_reward_wallet()')).pending_purchases.some(p=>p.order_id===order));
    });
  }
  await test('reused transfer references require exact matched bookings, including from older apps',async()=>{
    const customer=await scalar('select customer_id from public.customer where user_id=$1',[ids.a]);
    async function booking(){
      const item=await scalar("insert into public.e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id) values($1,'Smartphone','QA','Phone','used','128GB',(select min(reference_id) from public.appraisal_price_reference)) returning item_id",[customer]);
      const id=await scalar("insert into public.booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status) values($1,$2,'QA test address',current_date,'09:00-11:00','completed') returning booking_id",[customer,item]);
      await q("insert into public.buyback_payout(booking_id,customer_id,payout_method,account_name,account_ref,bank_name,amount,payout_status,created_at) values($1,$2,'bank_transfer','QA recipient','123456789012','QA bank',450,'pending',now()-interval '1 day')",[id,customer]);
      const path=ids.admin+'/'+id+'/'+randomUUID()+'.png';
      await q("insert into storage.objects(bucket_id,name) values('ecocycle-payout-proofs',$1)",[path]);
      return [id,'REFERENCE-QA',new Date().toISOString(),path];
    }
    const first=await booking(),second=await booking();await actor(ids.admin);
    await scalar('select public.admin_record_buyback_transfer($1,$2,$3,$4)',first);
    assert.deepEqual(await scalar("select public.admin_record_checked_transfer($1,$2,$3,$4,'{}')",second),[first[0]]);
    await rejects(()=>scalar('select public.admin_record_buyback_transfer($1,$2,$3,$4)',second),/matching booking/);
    assert.deepEqual(await scalar('select public.admin_record_checked_transfer($1,$2,$3,$4,$5::uuid[])',[...second,'{'+first[0]+'}']),[]);
    await actor();assert.equal(await scalar("select count(*)::int from public.audit_log where action='payout.duplicate_reference_reviewed' and target_id=$1",[second[0]]),1);
  });
}
