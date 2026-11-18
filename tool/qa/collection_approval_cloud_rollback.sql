-- Owner-authorized cloud regression. ALL fixture rows and notifications roll
-- back. Synthetic storage metadata is not an uploaded photo or AI accuracy test.
begin;
create temporary table qa_collection_result(result jsonb);
do $$
declare cu uuid; co uuid; ad uuid; cid uuid; col uuid; ref integer; appraisal uuid;
 item uuid; booking uuid; task uuid; photo text; args jsonb; preview jsonb; suggested numeric;
 rejected boolean; result jsonb; row_value public.pickup_inspection%rowtype;
begin
 select id into strict cu from profiles where email='sunranchan8@gmail.com';
 select id into strict co from profiles where email='chansoonkit1225@gmail.com';
 select id into strict ad from profiles where email='ecocycle081@gmail.com';
 select customer_id into strict cid from customer where user_id=cu;
 select collector_id into strict col from collector where user_id=co;
 select min(reference_id) into ref from appraisal_price_reference where active and trade_in_reference_rm>=500;
 perform set_config('request.jwt.claim.role','authenticated',true);
 perform set_config('request.jwt.claim.sub',cu::text,true);
 result:=public.pickup_slot_availability_at(private.kl_today()+1,2.4656793,102.9013747);
 if not exists(select 1 from jsonb_array_elements(result) s where (s->>'available')::integer>0) then
   raise exception 'Expected a bookable FYP slot: %',result;
 end if;
 appraisal:=public.create_customer_appraisal_v2(ref,true,'flawless','flawless','healthy',true,true,true,'{}'::text[]);
 select item_id into item from price_appraisal where appraisal_id=appraisal;
 insert into booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status,pickup_lat,pickup_lng)
 values(cid,item,'QA ROLLBACK ONLY - no physical visit',private.kl_today()+1,'09:00-11:00','arrived',2.4656793,102.9013747)
 returning booking_id into booking;
 insert into pickup_task(booking_id,collector_id,task_status) values(booking,col,'arrived') returning pickup_task_id into task;
 insert into pickup_handover(pickup_task_id,booking_id,handover_code,verified_at,verified_by,verify_method,device_serial)
 values(task,booking,'123456',now(),co,'code','QA-ROLLBACK-ONLY') on conflict(pickup_task_id)
 do update set verified_at=now(),verified_by=co,verify_method='code',device_serial='QA-ROLLBACK-ONLY';
 photo:=co||'/'||task||'/qa-rollback.jpg';
 insert into storage.objects(bucket_id,name) values('ecocycle-pickup-proofs',photo);
 args:='{"unlocked":true,"screen_condition":"flawless","body_condition":"flawless","battery":"healthy","biometric_ok":true,"core_functions_ok":true,"cameras_ok":true,"issues":[],"data_removal":"customer_removed"}'::jsonb;
 perform set_config('request.jwt.claim.sub',co::text,true);
 preview:=public.collector_preview_inspection(task,args);suggested:=(preview->>'recommended_price')::numeric;
 perform public.collector_submit_inspection_v2(task,args,90,'Synthetic regression inspection; no real device collected.',suggested+150,photo,
   preview->>'preview_token','QA manual adjustment requiring administrator approval.',
   jsonb_build_object('prediction','no_obvious_crack','confidence',0.9,'model_version','qa-synthetic-only',
   'image_sha256',repeat('ab',32),'declared_screen_condition','flawless','confirmed_screen_condition','flawless','reason','Synthetic metadata only.'));
 select * into row_value from pickup_inspection where pickup_task_id=task;
 if row_value.offer_status<>'pending_admin' then raise exception 'Approval gate failed.'; end if;
 perform set_config('request.jwt.claim.sub',cu::text,true);
 rejected:=false;
 begin perform public.customer_respond_inspection(booking,true); exception when others then rejected:=true; end;
 if not rejected then raise exception 'Customer accepted an unapproved offer.'; end if;
 perform set_config('request.jwt.claim.sub',ad::text,true);
 perform public.admin_review_inspection_price(booking,1,false,'Please revise the manual adjustment after checking.');
 perform set_config('request.jwt.claim.sub',co::text,true);
 perform public.collector_revise_inspection_price(booking,1,suggested+120,'Revised adjustment after administrator feedback.');
 select * into row_value from pickup_inspection where pickup_task_id=task;
 if row_value.quote_version<>2 or row_value.proof_image_url<>photo or row_value.condition_answers<>args then
   raise exception 'Revision did not preserve evidence and version.'; end if;
 perform set_config('request.jwt.claim.sub',ad::text,true);
 rejected:=false;
 begin perform public.admin_review_inspection_price(booking,1,true); exception when others then rejected:=true; end;
 if not rejected then raise exception 'Stale approval was accepted.'; end if;
 perform public.admin_review_inspection_price(booking,2,true,'QA approval only; transaction will roll back.');
 perform set_config('request.jwt.claim.sub',cu::text,true);
 perform public.customer_respond_inspection(booking,true);
 if (select final_price from price_appraisal where appraisal_id=appraisal)<>suggested+120 then raise exception 'Final price not saved.'; end if;
 insert into qa_collection_result values(jsonb_build_object('result','PASS',
  'checks',jsonb_build_array('bookable Segamat slot','manual price held','customer blocked before approval',
    'admin rejects','collector revises','photo and answers preserved','stale review rejected','admin approves','customer accepts final price'),
  'fixture_persistence','ROLLBACK','synthetic_photo_metadata_only',true));
end $$;
select * from qa_collection_result;
rollback;
