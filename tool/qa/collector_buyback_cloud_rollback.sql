-- Real hosted Postgres checks. All synthetic records and email jobs ROLLBACK.+-- Storage metadata below is a fixture, not a bank transfer or uploaded document.
begin;
create temporary table qa_buyback_result(result jsonb);
do $$
declare cu uuid; ad uuid; cid uuid; item uuid; booking uuid; payment uuid;
 proof text; sent_time timestamptz:=now()-interval '1 hour'; receipt jsonb;
 blocked boolean; result jsonb;
begin
 select id into strict cu from public.profiles where email='sunranchan8@gmail.com' and status='active';
 select id into strict ad from public.profiles where email='ecocycle081@gmail.com' and status='active';
 select customer_id into strict cid from public.customer where user_id=cu;
 insert into public.e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id)
 values(cid,'Smartphone','QA ROLLBACK','Payment test','used','128GB',(select min(reference_id) from public.appraisal_price_reference)) returning item_id into item;
 insert into public.booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status)
 values(cid,item,'QA ROLLBACK ONLY - no collection',current_date,'09:00-11:00','completed') returning booking_id into booking;
 insert into public.buyback_payout(booking_id,customer_id,payout_method,account_name,account_ref,bank_name,amount,payout_status,created_at)
 values(booking,cid,'bank_transfer','QA recipient','123456789012','QA Bank',450,'pending',now()-interval '1 day') returning payout_id into payment;
 proof:=ad||'/'||booking||'/qa-rollback.jpg';
 insert into storage.objects(bucket_id,name) values('ecocycle-payout-proofs',proof);
 perform set_config('request.jwt.claim.role','authenticated',true);
 perform set_config('request.jwt.claim.sub',cu::text,true);
 blocked:=false;
 begin perform public.admin_record_buyback_transfer(booking,'QA-ROLLBACK',sent_time,proof); exception when others then blocked:=true; end;
 if not blocked then raise exception 'Customer was able to record transfer.'; end if;
 perform set_config('request.jwt.claim.sub',ad::text,true);
 perform public.admin_note_buyback_failure(booking,'QA test: bank unavailable. No actual transfer.');
 if (select payout_status from public.buyback_payout where payout_id=payment)<>'pending' then raise exception 'Failure changed payout status.'; end if;
 perform public.admin_record_buyback_transfer(booking,'QA-ROLLBACK',sent_time,proof);
 perform public.admin_record_buyback_transfer(booking,'QA-ROLLBACK',sent_time,proof);
 select receipt_snapshot into receipt from public.buyback_payout where payout_id=payment;
 if receipt->>'account_masked'<>'**** 9012' or (receipt->>'amount')::numeric<>450 then raise exception 'Receipt snapshot mismatch.'; end if;
 if (select count(*) from public.notification where event_key='payout_paid' and related_id=booking)<>1 then raise exception 'Duplicate or missing notification.'; end if;
 if (select count(*) from public.notification_email_delivery d join public.notification n using(notification_id) where n.event_key='payout_paid' and n.related_id=booking)<>1 then raise exception 'Missing email delivery job.'; end if;
 perform set_config('request.jwt.claim.sub',cu::text,true);
 result:=public.buyback_payout_details(booking);
 if result->0->>'account_ref' is not null or result->0->>'proof_path' is not null then raise exception 'Customer can access admin bank evidence.'; end if;
 perform public.customer_buyback_response(booking,'received');
 perform public.customer_buyback_response(booking,'issue','QA test: please investigate a payment discrepancy.');
 if private.has_open_work(cu) is null then raise exception 'Open issue did not protect account.'; end if;
 perform set_config('request.jwt.claim.sub',ad::text,true);
 perform public.admin_resolve_buyback_issue(booking,'QA test: investigated and explained to customer.');
 if (select issue_status from public.buyback_payout where payout_id=payment)<>'resolved' then raise exception 'Resolution not saved.'; end if;
 if (select receipt_snapshot from public.buyback_payout where payout_id=payment) is distinct from receipt then raise exception 'Receipt changed during support.'; end if;
 insert into qa_buyback_result values(jsonb_build_object('result','PASS','fixture_persistence','ROLLBACK','checks',jsonb_build_array(
 'customer cannot record transfer','failed transfer remains pending','record transfer','idempotent retry','frozen masked receipt',
 'one notification','one email job','customer view hides full bank evidence','customer confirms receipt','customer reports issue','admin resolves issue','receipt remains unchanged')));
end $$;
select * from qa_buyback_result;
rollback;
