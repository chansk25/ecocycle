-- Run after receipt_deadlines_20261127.sql and inspection_gallery_20261127.sql.
begin;

create or replace function private.buyback_receipt_window() returns trigger language plpgsql set search_path='' as $$
begin
  if new.payout_status<>'paid' then
    new.receipt_due_at:=null;
  elsif new.issue_status='open' then new.receipt_due_at:=null;
  elsif tg_op='INSERT' or old.payout_status is distinct from 'paid'
    or (old.issue_status='open' and new.issue_status='resolved' and new.auto_received_at is null and new.received_at is null)
    then new.receipt_due_at:=clock_timestamp()+interval '72 hours';
  end if;
  return new;
end $$;

create or replace function private.finish_cash_pickup(p_booking_id uuid)
returns void language plpgsql set search_path='' as $$
begin
  if exists (select 1 from public.booking_appointment
             where booking_id=p_booking_id and booking_status='awaiting_customer') then
    update public.pickup_task t set task_status='completed', completed_at=now()
      where t.booking_id=p_booking_id and t.task_status='awaiting_customer'
        and exists (select 1 from public.pickup_inspection i
                    where i.pickup_task_id=t.pickup_task_id and i.offer_status='accepted');
    if not found then raise exception 'An accepted cash offer is required.'; end if;
    update public.booking_appointment set booking_status='completed' where booking_id=p_booking_id;
  end if;
end $$;
revoke all on function private.finish_cash_pickup(uuid) from public,anon,authenticated,service_role;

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
    if p.received_at is not null or p.auto_received_at is not null then return; end if;
    if p.issue_status='open' then raise exception 'Payment enquiry is open.'; end if;
    if p.payout_method='cash' then perform private.finish_cash_pickup(p_booking_id); end if;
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

create or replace function private.confirm_due_receipts() returns void language plpgsql security definer set search_path='' as $$
declare row record;
begin
 -- Lock the booking before changing a payout, as in the customer response RPC.
 for row in
   select p.payout_id,p.booking_id,p.customer_id,p.payout_method
   from public.buyback_payout p join public.booking_appointment b using(booking_id)
   where p.payout_status='paid' and p.receipt_due_at<=now()
     and p.received_at is null and p.auto_received_at is null and p.issue_status<>'open'
     and (p.payout_method<>'cash' or (b.booking_status='awaiting_customer' and exists (
       select 1 from public.pickup_task t join public.pickup_inspection i using(pickup_task_id)
       where t.booking_id=b.booking_id and t.task_status='awaiting_customer' and i.offer_status='accepted')))
   order by p.receipt_due_at,p.payout_id limit 100 for update of b,p skip locked
 loop
   if row.payout_method='cash' then perform private.finish_cash_pickup(row.booking_id); end if;
   update public.buyback_payout set auto_received_at=clock_timestamp(),updated_at=now() where payout_id=row.payout_id;
   perform private.audit('payout.auto_received','booking',row.booking_id::text,'72-hour automatic confirmation.');
   perform private.notify((select user_id from public.customer where customer_id=row.customer_id),'payout_auto_received',
     'Buyback confirmation period ended','72 hours have passed. If you have not received your payment, report it in Activity.',
     'booking',row.booking_id,'buyback_auto:'||row.booking_id);
 end loop;
 for row in
   with due as (select o.order_id from public.orders o where o.order_status='completed' and o.completed_at is not null
     and o.receipt_due_at<=now() and o.customer_received_at is null and o.auto_received_at is null
     and (o.parcel_issue_at is null or o.parcel_resolved_at is not null)
     and exists(select 1 from public.payment p where p.order_id=o.order_id and p.payment_status='paid')
     and not exists(select 1 from public.return_request r where r.order_id=o.order_id and r.status in ('requested','approved','refunded'))
     order by o.receipt_due_at limit 100 for update of o skip locked)
   update public.orders o set auto_received_at=clock_timestamp() from due
     where o.order_id=due.order_id returning o.order_id,o.customer_id
 loop
   perform private.audit('order.auto_received','order',row.order_id::text,'72-hour automatic confirmation.');
   perform private.notify((select user_id from public.customer where customer_id=row.customer_id),'parcel_auto_received',
     'Parcel receipt automatically confirmed','The 72-hour confirmation period ended. The original return deadline still applies.',
     'order',row.order_id,'parcel_auto:'||row.order_id);
 end loop;
end $$;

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
          and p.payout_method='cash' and (p.payout_status<>'paid' or (p.received_at is null and p.auto_received_at is null))) and exists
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

create or replace function private.inspection_review_payload(p_booking_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('booking_id',b.booking_id,'booking_status',b.booking_status,
    'device_name',concat_ws(' ',case when lower(trim(e.model))=lower(trim(e.brand)) or starts_with(lower(trim(e.model)),lower(trim(e.brand))||' ') then null else e.brand end,e.model,e.capacity),'item_id',b.item_id,
    'estimated_price',a.estimated_price,'original_answers',a.condition_answers,
    'collector_name',cp.display_name,'condition_answers',i.condition_answers,
    'battery_health_pct',i.battery_health_pct,'inspection_report',i.inspection_report,
    'proposed_price',i.proposed_price,'proof_image_url',i.proof_image_url,'evidence_photos',i.evidence_photos,'pickup_task_id',i.pickup_task_id,
    'payout_method',p.payout_method,'payout_status',p.payout_status,'cash_received',p.payout_method='cash' and p.received_at is not null,
    'payout_receipt',jsonb_build_object('received_at',p.received_at,'auto_received_at',p.auto_received_at,
      'receipt_due_at',p.receipt_due_at,'issue_status',p.issue_status),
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

-- Give existing paid, unfinished cash pickups a full window from installation.
update public.buyback_payout p set receipt_due_at=statement_timestamp()+interval '72 hours'
where p.payout_method='cash' and p.payout_status='paid' and p.receipt_due_at is null
  and p.received_at is null and p.auto_received_at is null and p.issue_status<>'open'
  and exists (select 1 from public.booking_appointment b join public.pickup_task t using(booking_id)
              join public.pickup_inspection i using(pickup_task_id)
              where b.booking_id=p.booking_id and b.booking_status='awaiting_customer'
                and t.task_status='awaiting_customer' and i.offer_status='accepted');

notify pgrst,'reload schema';
commit;
