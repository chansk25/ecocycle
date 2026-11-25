-- Synthetic three-role test. The inner subtransaction discards the entire cycle, including outgoing email jobs.
do $$
declare
  admin_user uuid; collector_user uuid; customer_user uuid; collector_value uuid;
  area_value uuid; quote_value uuid; item_value uuid; booking_value uuid; task_value uuid;
  reference_value public.appraisal_price_reference.reference_id%type;
  work_day date := (now() at time zone 'Asia/Kuala_Lumpur')::date + 1;
  request_value jsonb; plan_value jsonb; price_value jsonb; review_value jsonb;
  handover_value text; proof_value text; final_value numeric;
  answers_value jsonb := '{"unlocked":true,"screen_condition":"flawless","body_condition":"minor_scratches","battery":"weak","biometric_ok":true,"core_functions_ok":true,"cameras_ok":true,"issues":[],"data_removal":"customer_removed"}';
  spot_lat double precision; spot_lng double precision; work_slot text; state jsonb; early boolean; events jsonb:='[]'::jsonb; cnt integer; result jsonb;
begin
 begin
  select id into admin_user from public.profiles where email in('ecocycle081@gmail.com','admin@qa.invalid') and role='admin' and status='active' limit 1;
  select id into collector_user from public.profiles where email in('chansoonkit1225@gmail.com','collector@qa.invalid') and role='collector' and status='active' limit 1;
  select id into customer_user from public.profiles where email in('sunranchan8@gmail.com','customer@qa.invalid') and role='customer' and status='active' limit 1;
  if admin_user is null or collector_user is null or customer_user is null then raise exception 'Named QA identities are unavailable.'; end if;
  select collector_id into collector_value from public.collector where user_id=collector_user;
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('request.jwt.claim.sub',customer_user::text,true);
  -- Only use a published shift with both an area-wide place and a free collector.
  select s.work_date,s.time_slot,a.latitude,a.longitude
    into work_day,work_slot,spot_lat,spot_lng
    from public.collector_schedule s
    join public.collection_service_area a using(service_area_id)
    where s.collector_id=collector_value and s.schedule_status='working'
      and a.is_active and s.work_date between work_day and work_day+29
      and exists (
        select 1 from jsonb_array_elements(public.pickup_slot_availability_at(
          s.work_date,a.latitude,a.longitude)) opt
        where opt->>'slot'=s.time_slot and (opt->>'available')::int>0
          and opt->>'service_area_id'=a.service_area_id::text)
      and not exists (select from public.bin_clearance bc
        where bc.schedule_id=s.schedule_id and bc.status<>'cancelled')
      and not exists (select from public.pickup_task pt
        join public.booking_appointment other using(booking_id)
        where pt.collector_id=s.collector_id and pt.task_status<>'cancelled'
          and other.pickup_date=s.work_date and other.pickup_time=s.time_slot
          and other.booking_status not in ('rejected','cancelled'))
    order by s.work_date,s.time_slot limit 1;
  if work_slot is null then raise exception 'No published pickup slot is free for the QA collector in the next 30 days.'; end if;
  select reference_id into reference_value from public.appraisal_price_reference
    where active and category='Smartphone' and brand<>'Apple' and trade_in_reference_rm>0 order by reference_id limit 1;
  quote_value:=public.create_customer_appraisal_with_image_check(reference_value,true,'flawless','minor_scratches','weak',true,true,true,array[]::text[],null,null);
  select item_id into item_value from public.price_appraisal where appraisal_id=quote_value;
  if (select pricing_snapshot is null from public.price_appraisal where appraisal_id=quote_value) then raise exception 'New snapshot missing'; end if;
  booking_value:=public.create_customer_pickup_booking(item_value,'QA ROLLBACK ONLY - simulated pickup, Segamat',
    work_day,work_slot,spot_lat,spot_lng,true,true,true,'cash');
  perform set_config('request.jwt.claim.sub',admin_user::text,true);
  perform public.admin_decide_booking(booking_value,'confirm');
  perform public.admin_assign_pickup(booking_value,collector_value);
  select pickup_task_id into task_value from public.pickup_task where booking_id=booking_value;
  perform set_config('request.jwt.claim.sub',collector_user::text,true);
  perform public.collector_advance_pickup(p_pickup_task_id=>task_value,p_next_status=>'en_route',p_demo=>true);
  perform public.collector_mark_arrival(task_value,spot_lat,spot_lng,5,now(),true);
  select handover_code into handover_value from public.pickup_handover where pickup_task_id=task_value;
  perform public.collector_verify_handover(task_value,handover_value,'QA-ROLLBACK-ONLY',false);

  price_value:=public.collector_preview_inspection(task_value,answers_value);
  if (price_value->>'recommended_price')::numeric<>(select estimated_price from public.price_appraisal where appraisal_id=quote_value)
    then raise exception 'Original estimate and inspection recommendation differ for identical answers'; end if;
  proof_value:=collector_user::text||'/'||task_value::text||'/qa-rollback.jpg';
  insert into storage.objects(bucket_id,name) values('ecocycle-pickup-proofs',proof_value);
  final_value:=round((price_value->>'recommended_price')::numeric*.95,2);
  perform public.collector_submit_inspection_v2(task_value,answers_value,null,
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
  state:=public.customer_collection_review(booking_value);
  if state->>'booking_status' is distinct from 'awaiting_customer' then raise exception 'Premature completion at acceptance: %',state->>'booking_status'; end if;
  early:=true;
  begin perform public.customer_rate_collection(booking_value,5,4,'QA before payment');
  exception when others then if sqlerrm not ilike '%closed%' then raise; end if; early:=false; end;
  if early then raise exception 'Rating accepted before cash was recorded'; end if;
  events:=events||jsonb_build_array(jsonb_build_object('step','offer_accepted','booking',state->>'booking_status','payout',state->>'payout_status','rating_blocked',true));
  perform set_config('request.jwt.claim.sub',collector_user::text,true);
  perform public.collector_mark_cash_paid(task_value);
  perform set_config('request.jwt.claim.sub',customer_user::text,true);
  state:=public.customer_collection_review(booking_value);
  if state->>'payout_status' is distinct from 'paid' or state->>'cash_received' is distinct from 'false' or state->>'booking_status' is distinct from 'awaiting_customer' then raise exception 'Wrong state after collector payment: %/%/%',state->>'payout_status',state->>'cash_received',state->>'booking_status'; end if;
  early:=true; begin perform public.customer_rate_collection(booking_value,5,4,'QA before customer confirmation');
  exception when others then if sqlerrm not ilike '%closed%' then raise; end if; early:=false; end;
  if early then raise exception 'Rating accepted before customer acknowledgement'; end if;
  events:=events||jsonb_build_array(jsonb_build_object('step','collector_recorded_cash','booking',state->>'booking_status','payout',state->>'payout_status','received',state->'cash_received','rating_blocked',true));
  perform public.customer_buyback_response(booking_value,'received');
  perform public.customer_buyback_response(booking_value,'received');
  state:=public.customer_collection_review(booking_value);
  if state->>'booking_status' is distinct from 'completed' or state->>'cash_received' is distinct from 'true' then raise exception 'Confirmation did not complete pickup'; end if;
  perform public.customer_rate_collection(booking_value,5,4,'QA rollback: cash handover confirmed');
  select count(*) into cnt from public.collection_feedback where booking_id=booking_value;
  if cnt<>1 then raise exception 'Feedback count %',cnt; end if;
  events:=events||jsonb_build_array(jsonb_build_object('step','customer_confirmed_twice','booking',state->>'booking_status','received',state->'cash_received','feedback_rows',cnt));
  perform set_config('request.jwt.claim.sub',admin_user::text,true);
  perform public.admin_start_data_wipe(booking_value);
  perform public.admin_issue_wipe_certificate(booking_value);
  if not exists(select from public.data_wipe_consent where booking_id=booking_value and wipe_started_at<=wipe_completed_at and wipe_completed_at<=certified_at) then raise exception 'Ordered wipe timestamps missing'; end if;
  result:=jsonb_build_object('bk','BK-'||upper(left(booking_value::text,8)),'amount',final_value,'stages',events,'wipe_certificate',true,
  'receipt',exists(select from public.buyback_payout where booking_id=booking_value and received_at is not null and receipt_snapshot is not null),
  'queued_mails',(select count(*) from public.notification_email_delivery d join public.notification n using(notification_id) where related_id=booking_value));
  raise exception using errcode='Z0025',message='Discard synthetic cycle';
 exception when sqlstate 'Z0025' then null; end;
 if exists(select from public.booking_appointment where booking_id=booking_value) then raise exception 'Unexpected remaining booking'; end if;
 perform set_config('qa.cash_cycle', (result||jsonb_build_object('booking_rows_remaining',0))::text,true);
end $$;
select current_setting('qa.cash_cycle')::jsonb as result;
