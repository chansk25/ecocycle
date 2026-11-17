-- Live PostgreSQL regression checks. Every synthetic record is rolled back;
-- no mail from this transaction can be delivered by the background worker.
begin;
create temporary table qa_wipe_results(result jsonb);
do $$
declare cu uuid; ad uuid; col uuid; cid uuid; item uuid; booking uuid;
  blocked boolean; first_start timestamptz; first_certificate timestamptz;
  w public.data_wipe_consent%rowtype; staff_row jsonb;
begin
  select id into strict cu from public.profiles where email='sunranchan8@gmail.com' and status='active';
  select id into strict ad from public.profiles where email='ecocycle081@gmail.com' and status='active';
  select id into strict col from public.profiles where email='chansoonkit1225@gmail.com' and role='collector' and status='active';
  select customer_id into strict cid from public.customer where user_id=cu;
  insert into public.e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id)
  values(cid,'Smartphone','QA ROLLBACK','Wipe certificate regression','used','128GB',(select min(reference_id) from public.appraisal_price_reference)) returning item_id into item;
  insert into public.booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status)
  values(cid,item,'QA ROLLBACK - no actual pickup',current_date,'09:00-11:00','cancelled') returning booking_id into booking;
  insert into public.data_wipe_consent(booking_id,data_removal_confirmed,factory_reset_allowed,certificate_requested)
  values(booking,true,true,true);
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('request.jwt.claim.sub',ad::text,true);
  blocked:=false;
  begin perform public.admin_start_data_wipe(booking); exception when others then blocked:=sqlerrm like '%complete the collection%'; end;
  if not blocked then raise exception 'Wipe start allowed before collection.'; end if;
  blocked:=false;
  begin perform public.admin_issue_wipe_certificate(booking); exception when others then blocked:=sqlerrm like '%completed collection%'; end;
  if not blocked then raise exception 'Certificate allowed before collection.'; end if;
  update public.booking_appointment set booking_status='completed' where booking_id=booking;
  update public.data_wipe_consent set certificate_requested=false where booking_id=booking;
  blocked:=false;
  begin perform public.admin_start_data_wipe(booking); exception when others then blocked:=sqlerrm like '%requested certificate%'; end;
  if not blocked then raise exception 'Wipe start allowed without request.'; end if;
  update public.data_wipe_consent set certificate_requested=true where booking_id=booking;
  blocked:=false;
  begin perform public.admin_issue_wipe_certificate(booking); exception when others then blocked:=sqlerrm like '%Start the data wipe%'; end;
  if not blocked then raise exception 'Certificate allowed without start.'; end if;
  foreach col in array array[cu,col] loop
    perform set_config('request.jwt.claim.sub',col::text,true);
    blocked:=false;
    begin perform public.admin_start_data_wipe(booking); exception when others then blocked:=sqlerrm like '%Active admin%'; end;
    if not blocked then raise exception 'Non-admin can start wipe.'; end if;
    blocked:=false;
    begin perform public.admin_issue_wipe_certificate(booking); exception when others then blocked:=sqlerrm like '%Active admin%'; end;
    if not blocked then raise exception 'Non-admin can certify.'; end if;
  end loop;
  perform set_config('request.jwt.claim.sub',ad::text,true);
  perform public.admin_start_data_wipe(booking);
  select * into w from public.data_wipe_consent where booking_id=booking;
  first_start:=w.wipe_started_at;
  if first_start is null or w.wipe_started_by<>ad or w.wipe_completed_at is not null or w.certified_at is not null then raise exception 'Started state incorrect.'; end if;
  perform public.admin_start_data_wipe(booking);
  if (select wipe_started_at from public.data_wipe_consent where booking_id=booking) is distinct from first_start then raise exception 'Retry overwrote start time.'; end if;
  perform public.admin_issue_wipe_certificate(booking);
  select * into w from public.data_wipe_consent where booking_id=booking;
  first_certificate:=w.certified_at;
  if w.wipe_completed_at is null or w.certified_at is null or w.certified_by<>ad or w.wipe_completed_at<first_start then raise exception 'Completed state incorrect.'; end if;
  perform public.admin_issue_wipe_certificate(booking);
  perform public.admin_start_data_wipe(booking);
  if (select certified_at from public.data_wipe_consent where booking_id=booking) is distinct from first_certificate then raise exception 'Retry changed issued date.'; end if;
  select e into staff_row from jsonb_array_elements(public.home_collection_jobs()) e where e->>'booking_id'=booking::text;
  if staff_row->>'wipe_started_at' is null or staff_row->>'wipe_completed_at' is null or staff_row->>'wipe_certified_at' is null then raise exception 'Staff response lacks dates.'; end if;
  if (select count(*) from public.notification where related_id=booking and event_key in('wipe_started','wipe_certificate'))<>2 then raise exception 'Missing/duplicate notification.'; end if;
  if (select count(*) from public.notification_email_delivery d join public.notification n using(notification_id) where n.related_id=booking and n.event_key in('wipe_started','wipe_certificate'))<>2 then raise exception 'Missing/duplicate email job.'; end if;
  perform set_config('qa.wipe_booking',booking::text,true);
  perform set_config('request.jwt.claim.sub',cu::text,true);
  insert into qa_wipe_results values(jsonb_build_object('result','PASS','fixture_persistence','ROLLBACK','checks',jsonb_build_array(
    'completed pickup required','customer request required','start required before certification','customer and collector denied',
    'server records start and actor','completion and issuer saved','retry preserves original dates','staff reads all dates','one notice per phase','one email job per phase')));
end $$;
set local role authenticated;
do $$
declare w public.data_wipe_consent%rowtype;
begin
  select * into strict w from public.data_wipe_consent where booking_id=current_setting('qa.wipe_booking')::uuid;
  if w.wipe_started_at is null or w.wipe_completed_at is null or w.certified_at is null then raise exception 'Customer cannot read complete certificate.'; end if;
end $$;
reset role;
select result || '{"customer_RLS_read":"PASS"}'::jsonb as result from qa_wipe_results;
rollback;
