-- Current hosted RPC integration test, with NO committed data changes.
-- Synthetic coordinates / Storage metadata; does not upload a file, send email,
-- make a real payout, verify a JWT or exercise Stripe/camera/GPS hardware.
-- Every change, including notification outbox rows, is rolled back at the end.
-- Only named existing QA identities are used; no Auth accounts/roles are changed.
begin;
set local statement_timeout='30s';
do $$
declare
  admin_user uuid; collector_user uuid; customer_user uuid; collector_value uuid;
  area_value uuid; quote_value uuid; item_value uuid; booking_value uuid; task_value uuid;
  reference_value public.appraisal_price_reference.reference_id%type;
  work_day date := (now() at time zone 'Asia/Kuala_Lumpur')::date + 1;
  request_value jsonb; plan_value jsonb; price_value jsonb; review_value jsonb;
  handover_value text; proof_value text; final_value numeric;
  answers_value jsonb := '{"unlocked":true,"screen_condition":"flawless","body_condition":"minor_scratches","battery":"weak","biometric_ok":true,"core_functions_ok":true,"cameras_ok":true,"issues":[],"data_removal":"customer_removed"}';
begin
  select id into admin_user from public.profiles where email in('ecocycle081@gmail.com','admin@qa.invalid') and role='admin' and status='active' limit 1;
  select id into collector_user from public.profiles where email in('chansoonkit1225@gmail.com','collector@qa.invalid') and role='collector' and status='active' limit 1;
  select id into customer_user from public.profiles where email in('sunranchan8@gmail.com','customer@qa.invalid') and role='customer' and status='active' limit 1;
  if admin_user is null or collector_user is null or customer_user is null then raise exception 'Named QA identities are unavailable.'; end if;
  select collector_id into collector_value from public.collector where user_id=collector_user;
  if exists(select 1 from public.collector_schedule where collector_id=collector_value and work_date=work_day)
    then raise exception 'Do not overwrite an existing schedule; choose a free QA date.'; end if;
  -- Temporary in this transaction only. Never persist a change to the real shift.
  update public.collector set availability_status='available' where collector_id=collector_value;
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('request.jwt.claim.sub',admin_user::text,true);
  area_value:=public.admin_save_collection_area(jsonb_build_object('name','QA ROLLBACK '||gen_random_uuid(),
    'latitude',3.15,'longitude',101.7,'radius_km',1));
  request_value:=jsonb_build_object('collector_id',collector_value,'from',work_day,'to',work_day,
    'mode','batch','service_area_id',area_value,'weekdays',jsonb_build_array(1,2,3,4,5,6,7),
    'slots',jsonb_build_array('09:00-11:00'),'fill_only',true,'note','QA rollback only');
  plan_value:=public.admin_plan_collector_schedule(request_value);
  if not (plan_value->>'can_publish')::boolean then raise exception 'QA schedule not publishable: %',plan_value; end if;
  perform public.admin_plan_collector_schedule(request_value,true,plan_value->>'preview_token');

  perform set_config('request.jwt.claim.sub',customer_user::text,true);
  select reference_id into reference_value from public.appraisal_price_reference
    where active and category='Smartphone' and trade_in_reference_rm>0 order by reference_id limit 1;
  quote_value:=public.create_customer_appraisal_with_image_check(reference_value,true,'flawless','minor_scratches','weak',true,true,true,array[]::text[],null,null);
  select item_id into item_value from public.price_appraisal where appraisal_id=quote_value;
  if (select pricing_snapshot is null from public.price_appraisal where appraisal_id=quote_value) then raise exception 'New snapshot missing'; end if;
  booking_value:=public.create_customer_pickup_booking(item_value,'QA ROLLBACK ONLY - no physical pickup, Kuala Lumpur',
    work_day,'09:00-11:00',3.15,101.7,true,true,false,'cash');
  perform set_config('request.jwt.claim.sub',admin_user::text,true);
  perform public.admin_decide_booking(booking_value,'confirm');
  perform public.admin_assign_pickup(booking_value,collector_value);
  select pickup_task_id into task_value from public.pickup_task where booking_id=booking_value;
  perform set_config('request.jwt.claim.sub',collector_user::text,true);
  perform public.collector_advance_pickup(p_pickup_task_id=>task_value,p_next_status=>'en_route',p_demo=>true);
  perform public.collector_mark_arrival(task_value,3.15,101.7,5,now(),true);
  select handover_code into handover_value from public.pickup_handover where pickup_task_id=task_value;
  perform public.collector_verify_handover(task_value,handover_value,'QA-ROLLBACK-ONLY',false);

  price_value:=public.collector_preview_inspection(task_value,answers_value);
  if (price_value->>'recommended_price')::numeric<>(select estimated_price from public.price_appraisal where appraisal_id=quote_value)
    then raise exception 'Original estimate and inspection recommendation differ for identical answers'; end if;
  proof_value:=collector_user::text||'/'||task_value::text||'/qa-rollback.jpg';
  insert into storage.objects(bucket_id,name) values('ecocycle-pickup-proofs',proof_value);
  final_value:=round((price_value->>'recommended_price')::numeric*.95,2);
  perform public.collector_submit_inspection_v2(task_value,answers_value,75,
    'QA ROLLBACK ONLY: synthetic inspection; no actual device or money exchanged.',
    final_value,proof_value,price_value->>'preview_token','Synthetic connector-repair adjustment for rollback validation.',
    jsonb_build_object('prediction','inconclusive','confidence',null,'model_version','qa-rollback-not-inference',
      'image_sha256',repeat('a',64),'declared_screen_condition','flawless','confirmed_screen_condition','flawless',
      'resolution_note','Synthetic physical-check note; not an actual inspection.',
      'reason','Synthetic metadata only. No file has been uploaded.'));
  review_value:=public.staff_inspection_review(booking_value);
  if review_value->'image_check'->>'photo_path'<>proof_value then raise exception 'Collector review missing evidence'; end if;
  perform set_config('request.jwt.claim.sub',admin_user::text,true);
  if public.staff_inspection_review(booking_value)<>review_value then raise exception 'Admin and Collector reviews differ'; end if;
  perform set_config('request.jwt.claim.sub',customer_user::text,true);
  if public.customer_collection_review(booking_value)<>review_value then raise exception 'Customer and staff reviews differ'; end if;
  if (select final_price is not null from public.price_appraisal where appraisal_id=quote_value) then raise exception 'Final price written before consent'; end if;
  perform public.customer_respond_inspection(booking_value,true);
  if (select final_price from public.price_appraisal where appraisal_id=quote_value)<>final_value then raise exception 'Accepted final price missing'; end if;
  perform public.customer_rate_collection(booking_value,5,4,'QA ROLLBACK ONLY');
  perform set_config('request.jwt.claim.sub',collector_user::text,true);
  perform public.collector_mark_cash_paid(task_value);
  if not exists(select 1 from public.buyback_payout where booking_id=booking_value and payout_status='paid' and amount=final_value)
    then raise exception 'Payout record does not match accepted price'; end if;
end $$;
rollback;
select 'PASS: schedule, snapshot, booking, assignment, demo arrival, handover, suggestion, evidence, three role reviews, acceptance, ratings, payout record. All writes rolled back.' as result,
 (select count(*) from public.collection_service_area where name like 'QA ROLLBACK %') as remaining_qa_areas,
 (select count(*) from public.pickup_inspection where inspection_report like 'QA ROLLBACK ONLY:%') as remaining_qa_inspections;
