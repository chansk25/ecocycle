-- Run after collector_accounts_buyback_20261117.sql and collection_price_approval_20261116.sql.
begin;

create or replace function public.collector_inspection_category(p_pickup_task_id uuid)
returns text language sql stable security definer set search_path='' as $$
  select e.category::text from public.pickup_task t
  join public.collector c using(collector_id)
  join public.booking_appointment b using(booking_id)
  join public.e_waste_item e using(item_id)
  where t.pickup_task_id=p_pickup_task_id and c.user_id=auth.uid()
    and public.current_app_role()='collector'::public.app_role;
$$;
revoke all on function public.collector_inspection_category(uuid) from public,anon;
grant execute on function public.collector_inspection_category(uuid) to authenticated;

create or replace function public.customer_respond_inspection(
  p_booking_id uuid, p_accept boolean, p_decline_reason text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_item uuid;
declare target_task uuid;
declare target_price numeric;
declare target_appraisal uuid;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  select b.item_id, t.pickup_task_id into target_item, target_task
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  join public.pickup_task t on t.booking_id = b.booking_id
  where b.booking_id = p_booking_id and c.user_id = auth.uid()
    and b.booking_status = 'awaiting_customer'
    and t.task_status = 'awaiting_customer'
  for update of b, t;
  if target_task is null then raise exception 'No offer awaiting your decision.'; end if;
  select proposed_price into target_price from public.pickup_inspection
  where pickup_task_id = target_task and offer_status = 'pending_customer'
  for update;
  if target_price is null then raise exception 'This offer was already answered.'; end if;
  if p_accept is null then raise exception 'Choose whether to accept the offer.'; end if;
  if not p_accept and (p_decline_reason is null or
      length(trim(p_decline_reason)) not between 10 and 500) then
    raise exception 'Enter a reason for declining (10-500 characters).';
  end if;
  if p_accept then
    select appraisal_id into target_appraisal from public.price_appraisal
    where item_id = target_item order by appraised_at desc limit 1 for update;
    if target_appraisal is null then raise exception 'Appraisal not found.'; end if;
    update public.price_appraisal set final_price = target_price,
      appraisal_status = 'confirmed' where appraisal_id = target_appraisal;
    update public.pickup_inspection set offer_status = 'accepted',
      responded_at = now() where pickup_task_id = target_task;
    -- The offer trigger has made the accepted amount payable. Only a cash
    -- handover waits for a second customer action before closing the visit.
    if exists (select 1 from public.buyback_payout
        where booking_id = p_booking_id and payout_method = 'cash') then
      return;
    end if;
    update public.pickup_task set task_status = 'completed',
      completed_at = now() where pickup_task_id = target_task;
    update public.booking_appointment set booking_status = 'completed'
    where booking_id = p_booking_id;
  else
    update public.pickup_inspection set offer_status = 'declined',
      decline_reason = trim(p_decline_reason), responded_at = now()
    where pickup_task_id = target_task;
    update public.pickup_task set task_status = 'cancelled'
    where pickup_task_id = target_task;
    update public.booking_appointment set booking_status = 'cancelled'
    where booking_id = p_booking_id;
  end if;
end;
$$;

create or replace function public.customer_buyback_response(p_booking_id uuid,p_action text,p_note text default null)
returns void language plpgsql security definer set search_path='' as $$
declare p public.buyback_payout%rowtype;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then raise exception 'Active customer required.'; end if;
  -- Consistent lock order with offer acceptance: booking, then payout.
  perform 1 from public.booking_appointment b join public.customer c using(customer_id)
    where b.booking_id=p_booking_id and c.user_id=auth.uid() for update of b;
  if not found then raise exception 'No payment to review.'; end if;
  select bp.* into p from public.buyback_payout bp join public.customer c using(customer_id)
    where bp.booking_id=p_booking_id and c.user_id=auth.uid() for update of bp;
  if p.payout_id is null or p.payout_status not in ('pending','paid') then raise exception 'No payment to review.'; end if;
  if p_action='received' then
    if p.payout_status<>'paid' then raise exception 'Wait for the payment to be recorded.'; end if;
    if p.received_at is not null then return; end if;
    if p.payout_method='cash' and exists (select 1 from public.booking_appointment
        where booking_id=p_booking_id and booking_status='awaiting_customer') then
      update public.pickup_task t set task_status='completed', completed_at=now()
      where t.booking_id=p_booking_id and t.task_status='awaiting_customer'
        and exists (select 1 from public.pickup_inspection i
          where i.pickup_task_id=t.pickup_task_id and i.offer_status='accepted');
      if not found then raise exception 'An accepted cash offer is required.'; end if;
      update public.booking_appointment set booking_status='completed' where booking_id=p_booking_id;
    end if;
    update public.buyback_payout set received_at=now(),updated_at=now() where payout_id=p.payout_id;
    perform private.audit('payout.received','booking',p_booking_id::text,'Customer confirmed receipt.');
  elsif p_action='issue' then
    if p.issue_status='open' then raise exception 'Your payment issue is already open.'; end if;
    if length(trim(coalesce(p_note,''))) not between 10 and 1000 then raise exception 'Describe the payment issue (10-1000 characters).'; end if;
    update public.buyback_payout set issue_status='open',issue_note=trim(p_note),issue_reported_at=now(),resolution_note=null,resolved_at=null,resolved_by=null,
      payout_events=payout_events||jsonb_build_array(jsonb_build_object('action','issue_reported','note',trim(p_note),'at',now(),'by',auth.uid())) where payout_id=p.payout_id;
    perform private.notify_admins('admin_payout_issue','Buyback payment issue',private.ref_code('BK',p_booking_id)||': '||trim(p_note),'booking',p_booking_id,'payout_issue:'||gen_random_uuid()::text);
    perform private.audit('payout.issue_reported','booking',p_booking_id::text,trim(p_note));
  else raise exception 'Unknown payment response.';
  end if;
end $$;

create or replace function private.inspection_review_payload(p_booking_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('booking_id',b.booking_id,'booking_status',b.booking_status,
    'device_name',concat_ws(' ',case when lower(trim(e.model))=lower(trim(e.brand)) or starts_with(lower(trim(e.model)),lower(trim(e.brand))||' ') then null else e.brand end,e.model,e.capacity),'item_id',b.item_id,
    'estimated_price',a.estimated_price,'original_answers',a.condition_answers,
    'collector_name',cp.display_name,'condition_answers',i.condition_answers,
    'battery_health_pct',i.battery_health_pct,'inspection_report',i.inspection_report,
    'proposed_price',i.proposed_price,'proof_image_url',i.proof_image_url,
    'payout_method',p.payout_method,'payout_status',p.payout_status,'cash_received',p.payout_method='cash' and p.received_at is not null,
    'offer_status',i.offer_status,'decline_reason',i.decline_reason,
    'inspected_at',i.inspected_at,'responded_at',i.responded_at,
    'process_rating',f.process_rating,'collector_rating',f.collector_rating,'rating_comment',f.comment,
    'recommended_price',i.recommended_price,'pricing_snapshot',i.pricing_snapshot,
    'calculation_breakdown',i.calculation_breakdown,'price_adjustment_reason',i.price_adjustment_reason,
    'price_review_status',i.price_review_status,'quote_version',i.quote_version,
    'price_review_note',i.price_review_note,'price_reviewed_at',i.price_reviewed_at,
    'image_check',case when ic.check_id is null then null else to_jsonb(ic) end)
  from public.booking_appointment b join public.e_waste_item e on e.item_id=b.item_id
  join public.pickup_inspection i on i.booking_id=b.booking_id
  join public.pickup_task t on t.pickup_task_id=i.pickup_task_id
  join public.collector c on c.collector_id=t.collector_id
  join public.profiles cp on cp.id=c.user_id
  left join lateral(select pa.* from public.price_appraisal pa where pa.item_id=b.item_id
    order by pa.appraised_at desc,pa.appraisal_id limit 1) a on true
  left join public.buyback_payout p on p.booking_id=b.booking_id
  left join public.collection_feedback f on f.booking_id=b.booking_id
  left join public.inspection_image_check ic on ic.pickup_task_id=i.pickup_task_id
  where b.booking_id=p_booking_id;
$$;

create or replace function public.customer_rate_collection(
  p_booking_id uuid, p_process_rating integer,
  p_collector_rating integer, p_comment text default null
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  if p_process_rating is null or p_collector_rating is null or
      p_process_rating not between 1 and 5 or p_collector_rating not between 1 and 5 or
      length(coalesce(p_comment, '')) > 1000 then
    raise exception 'Select two ratings from 1 to 5.';
  end if;
  if not exists (select 1 from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    where b.booking_id = p_booking_id and c.user_id = auth.uid()
      and ((b.booking_status = 'completed' and not exists
        (select 1 from public.buyback_payout p where p.booking_id=b.booking_id
          and p.payout_method='cash' and (p.payout_status<>'paid' or p.received_at is null)) and exists
        (select 1 from public.pickup_inspection i where i.booking_id = b.booking_id
          and i.offer_status = 'accepted')) or
        (b.booking_status = 'cancelled' and (exists
          (select 1 from public.pickup_inspection i where i.booking_id = b.booking_id
            and i.offer_status = 'declined') or exists
          (select 1 from public.pickup_exception e where e.booking_id = b.booking_id
            and e.case_status = 'closed'
            and e.reason_code <> 'customer_cancelled'))))) then
    raise exception 'Rate the visit after it is closed.';
  end if;
  insert into public.collection_feedback(booking_id, process_rating, collector_rating, comment)
  values (p_booking_id, p_process_rating, p_collector_rating,
    nullif(trim(p_comment), ''));
exception when unique_violation then
  raise exception 'This visit has already been rated.';
end;
$$;

create or replace function private.make_buyback_receipt(p public.buyback_payout)
returns jsonb language sql stable security definer set search_path='' as $$
  select jsonb_build_object('receipt_number','BR-'||upper(replace(p.payout_id::text,'-','')),
    'booking_id',p.booking_id,'customer_name',coalesce(pr.display_name,'Customer'),
    'device_name',concat_ws(' ',case when lower(trim(e.model))=lower(trim(e.brand)) or starts_with(lower(trim(e.model)),lower(trim(e.brand))||' ') then null else e.brand end,e.model,e.capacity),'amount',p.amount,
    'method',p.payout_method,'account_name',p.account_name,'bank_name',p.bank_name,
    'account_masked',case when p.account_ref is null then null else '**** '||right(p.account_ref,4) end,
    'reference',p.payout_ref,'paid_at',p.paid_at,'transferred_at',p.transferred_at,
    'statement',case when p.payout_method='cash' then 'The collector recorded a cash handover. The customer confirms receipt separately in Activity.' else 'Payment recorded by EcoCycle. This receipt is not independent bank verification.' end)
  from public.booking_appointment b join public.e_waste_item e on e.item_id=b.item_id
  join public.customer c on c.customer_id=p.customer_id join public.profiles pr on pr.id=c.user_id where b.booking_id=p.booking_id;
$$;

create or replace function private.notify_payout_updated()
returns trigger language plpgsql security definer set search_path='' as $$
declare buyer uuid;
begin
  if new.payout_status is not distinct from old.payout_status then return null; end if;
  select user_id into buyer from public.customer where customer_id=new.customer_id;
  if new.payout_status='paid' then
    perform private.notify(buyer,'payout_paid','Buyback receipt ready',private.rm(new.amount)||' for '||private.ref_code('BK',new.booking_id)||' was recorded by EcoCycle via '||private.payout_method_text(new.payout_method)||'. Reference '||new.payout_ref||case when new.payout_method='cash' then '. Your collector recorded the handover. Confirm in Activity after receiving the cash.' else '. Open your payout receipt. This is not independent bank confirmation.' end,
      'booking',new.booking_id,'payout_paid:'||new.booking_id);
  elsif new.payout_status='pending' and new.payout_method<>'cash' then
    perform private.notify_admins('admin_payout_due','Transfer payout due',private.rm(new.amount)||' for '||private.ref_code('BK',new.booking_id)||' is awaiting transfer. Open Buyback payouts.','booking',new.booking_id,'admin_payout_due:'||new.booking_id);
  end if;
  return null;
end $$;

notify pgrst,'reload schema';
commit;
