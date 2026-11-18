-- Read-only hosted readiness and cross-module consistency audit. No secrets.
select jsonb_build_object(
  'checked_at',now(),
  'inspection_check_rls',(select relrowsecurity from pg_class where oid='public.inspection_image_check'::regclass),
  'direct_authenticated_read',has_table_privilege('authenticated','public.inspection_image_check','select'),
  'direct_authenticated_write',has_table_privilege('authenticated','public.inspection_image_check','insert'),
  'new_rpcs',(select jsonb_agg(jsonb_build_object('name',p.proname,'security_definer',p.prosecdef,
    'anon_execute',has_function_privilege('anon',p.oid,'execute'),
    'authenticated_execute',has_function_privilege('authenticated',p.oid,'execute')))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'
    and p.proname in('collector_preview_inspection','collector_submit_inspection_v2','staff_inspection_review')),
  'old_checks_preserved',(select count(*) from public.appraisal_image_check),
  'inspection_checks',(select count(*) from public.inspection_image_check),
  'active_bookings',(select coalesce(jsonb_object_agg(booking_status,c),'{}') from
    (select booking_status,count(*) c from booking_appointment group by booking_status) s),
  'pending_inspection_with_final_price',(select count(*) from pickup_inspection i join booking_appointment b using(booking_id)
    join price_appraisal a on a.item_id=b.item_id where i.offer_status='pending_customer' and a.final_price is not null),
  'reward_profile_mismatch',(select count(*) from reward_account r join customer c using(customer_id)
    join profiles p on p.id=c.user_id where p.reward_points is distinct from r.total_points),
  'reward_ledger_mismatch',(select count(*) from reward_account r where r.total_points <> coalesce(
    (select sum(case when transaction_type='earn' then points when transaction_type='redeem' then -points else points end)
      from reward_transaction t where t.reward_account_id=r.reward_account_id),0)),
  'expired_unpaid_checkouts',(select count(*) from marketplace_checkout where checkout_status in('open','creating') and expires_at<now()),
  'legacy_inspections',(select count(*) from pickup_inspection where recommended_price is null)
) as audit;

-- Only the three named test identities from the existing QA workflow.
select p.id,p.role,p.status,c.customer_id,col.collector_id,
  case when p.email='sunranchan8@gmail.com' then 'customer_A'
    when p.email='chansoonkit1225@gmail.com' then 'collector' else 'owner_admin' end as test_role
from profiles p left join customer c on c.user_id=p.id left join collector col on col.user_id=p.id
where p.email in ('sunranchan8@gmail.com','chansoonkit1225@gmail.com','ecocycle081@gmail.com');

select s.work_date,s.time_slot,s.schedule_status,s.service_area_id,
  a.name,a.latitude,a.longitude,a.is_active,
  (select count(*) from booking_appointment b where b.pickup_date=s.work_date and b.pickup_time=s.time_slot
    and b.booking_status in('pending','confirmed','assigned','en_route','arrived','awaiting_customer')) as bookings
from collector_schedule s join collector c using(collector_id) join profiles p on p.id=c.user_id
left join collection_service_area a using(service_area_id)
where p.email='chansoonkit1225@gmail.com' and s.work_date>=(now() at time zone 'Asia/Kuala_Lumpur')::date
order by work_date,time_slot limit 12;
