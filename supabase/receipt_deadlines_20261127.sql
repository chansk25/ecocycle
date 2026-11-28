-- Install after collection_cash_handover_20261125.sql and marketplace_customer_actions_20261125.sql.
-- Only transitions recorded after installation start a deadline.
begin;
create extension if not exists pg_cron;
alter table public.buyback_payout add column if not exists receipt_due_at timestamptz,
  add column if not exists auto_received_at timestamptz;
alter table public.orders add column if not exists receipt_due_at timestamptz,
  add column if not exists auto_received_at timestamptz,
  add column if not exists parcel_issue_at timestamptz,
  add column if not exists parcel_resolution text,
  add column if not exists parcel_resolved_at timestamptz;
create index if not exists buyback_receipt_due_idx on public.buyback_payout(receipt_due_at)
  where receipt_due_at is not null and received_at is null and auto_received_at is null;
create index if not exists order_receipt_due_idx on public.orders(receipt_due_at)
  where receipt_due_at is not null and customer_received_at is null and auto_received_at is null;

create or replace function private.buyback_receipt_window() returns trigger language plpgsql set search_path='' as $$
begin
  if new.payout_method='cash' or new.payout_status<>'paid' then
    new.receipt_due_at:=null;
  elsif new.issue_status='open' then new.receipt_due_at:=null;
  elsif tg_op='INSERT' or old.payout_status is distinct from 'paid'
    or (old.issue_status='open' and new.issue_status='resolved' and new.auto_received_at is null and new.received_at is null)
    then new.receipt_due_at:=clock_timestamp()+interval '72 hours';
  end if;
  return new;
end $$;
drop trigger if exists buyback_receipt_window on public.buyback_payout;
create trigger buyback_receipt_window before insert or update of payout_status,issue_status on public.buyback_payout
  for each row execute function private.buyback_receipt_window();

create or replace function private.delivery_receipt_window() returns trigger language plpgsql set search_path='' as $$
begin
  if new.order_status<>'completed' then new.receipt_due_at:=null;
  elsif new.completed_at is not null and (tg_op='INSERT' or old.order_status is distinct from 'completed' or old.completed_at is null)
    then new.receipt_due_at:=new.completed_at + interval '72 hours';
  end if;
  return new;
end $$;
drop trigger if exists delivery_receipt_window on public.orders;
create trigger delivery_receipt_window before insert or update of order_status,completed_at on public.orders
  for each row execute function private.delivery_receipt_window();

insert into public.notification_setting(event_key,category,audience,label) values
 ('admin_parcel_missing','market','admin','Parcel not received'),
 ('parcel_issue_resolved','market','customer','Parcel enquiry update'),
 ('parcel_auto_received','market','customer','Automatic parcel confirmation'),
 ('payout_auto_received','collection','customer','Automatic payout confirmation')
 on conflict(event_key) do nothing;

create or replace function public.review_parcel_receipt(p_order_id uuid,p_resolve boolean default false,p_note text default null)
returns void language plpgsql security definer set search_path='' as $$
declare o public.orders%rowtype; buyer uuid;
begin
  select ord.* into o from public.orders ord join public.customer c using(customer_id)
    where ord.order_id=p_order_id and (case when p_resolve then public.current_app_role()='admin'
    else public.current_app_role()='customer' and c.user_id=auth.uid() end) for update of ord;
  if not found then raise exception 'Order not available.'; end if;
  if p_resolve then
    if o.parcel_issue_at is null or o.parcel_resolved_at is not null then raise exception 'No open parcel enquiry.'; end if;
    if length(trim(coalesce(p_note,''))) not between 5 and 500 then raise exception 'Enter the delivery investigation result (5–500 characters).'; end if;
    update public.orders set parcel_resolved_at=clock_timestamp(),parcel_resolution=trim(p_note),
      receipt_due_at=case when auto_received_at is null and customer_received_at is null and order_status='completed' then clock_timestamp()+interval '72 hours' end
      where order_id=p_order_id;
    select user_id into buyer from public.customer where customer_id=o.customer_id;
    perform private.notify(buyer,'parcel_issue_resolved','Parcel enquiry update',trim(p_note),'order',p_order_id,'parcel_resolved:'||p_order_id||':'||o.parcel_issue_at);
  else
    if o.order_status<>'completed' or o.customer_received_at is not null or not exists(
      select 1 from public.payment where order_id=p_order_id and payment_status='paid') then raise exception 'A delivered, paid order is required.'; end if;
    if o.parcel_issue_at is not null and o.parcel_resolved_at is null then return; end if;
    update public.orders set parcel_issue_at=clock_timestamp(),parcel_resolved_at=null,parcel_resolution=null,receipt_due_at=null where order_id=p_order_id;
    perform private.notify_admins('admin_parcel_missing','Parcel not received',private.ref_code('ORD',p_order_id)||' needs a delivery check.','order',p_order_id,'parcel_missing:'||gen_random_uuid());
  end if;
  perform private.audit(case when p_resolve then 'order.parcel_resolved' else 'order.parcel_missing' end,'order',p_order_id::text,p_note);
end $$;
revoke all on function public.review_parcel_receipt(uuid,boolean,text) from public,anon;
grant execute on function public.review_parcel_receipt(uuid,boolean,text) to authenticated;

create or replace function private.confirm_due_receipts() returns void language plpgsql security definer set search_path='' as $$
declare row record;
begin
 for row in
   with due as (select payout_id from public.buyback_payout where payout_status='paid' and payout_method<>'cash'
     and receipt_due_at<=now() and received_at is null and auto_received_at is null and issue_status<>'open'
     order by receipt_due_at limit 100 for update skip locked)
   update public.buyback_payout p set auto_received_at=clock_timestamp() from due
    where p.payout_id=due.payout_id returning p.booking_id,p.customer_id
 loop
   perform private.audit('payout.auto_received','booking',row.booking_id::text,'72-hour automatic confirmation.');
   perform private.notify((select user_id from public.customer where customer_id=row.customer_id),'payout_auto_received',
    'Buyback confirmation period ended','72 hours have passed. If your transfer is missing, report it in Activity.',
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
revoke all on function private.confirm_due_receipts() from public,anon,authenticated,service_role;
select cron.schedule('ecocycle-confirm-due-receipts','* * * * *','select private.confirm_due_receipts()');
create or replace function public.customer_acknowledge_delivery(p_order_id uuid)
returns timestamptz language plpgsql security definer set search_path = '' as $$
declare o public.orders%rowtype; confirmed timestamptz;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  select ord.* into o from public.orders ord join public.customer c using(customer_id)
    where ord.order_id=p_order_id and c.user_id=auth.uid() for update of ord;
  if not found then raise exception 'Order not found.'; end if;
  if o.customer_received_at is not null then return o.customer_received_at; end if;
  if o.auto_received_at is not null then return o.auto_received_at; end if;
  if o.parcel_issue_at is not null and o.parcel_resolved_at is null then raise exception 'Delivery enquiry is open.'; end if;
  if o.order_status <> 'completed' or o.completed_at is null or not exists
    (select 1 from public.payment where order_id=p_order_id and payment_status='paid')
    then raise exception 'Only delivered, paid orders can be acknowledged.'; end if;
  update public.orders set customer_received_at=clock_timestamp() where order_id=p_order_id
    returning customer_received_at into confirmed;
  perform private.audit('order.customer_received','order',p_order_id::text,'Customer confirmed receipt.');
  return confirmed;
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
    if p.received_at is not null or p.auto_received_at is not null then return; end if;
    if p.payout_method<>'cash' and p.issue_status='open' then raise exception 'Payment enquiry is open.'; end if;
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
create or replace function public.buyback_payout_details(p_booking_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r public.app_role:=public.current_app_role(); result jsonb;
begin
  if r is null then raise exception 'Sign in to view payment details.'; end if;
  if p_booking_id is null and r<>'admin' then raise exception 'Administrator required for the payout queue.'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('booking_id',p.booking_id,'payout_id',p.payout_id,
    'customer_name',pr.display_name,'device_name',concat_ws(' ',e.brand,e.model,e.capacity),
    'collection_status',b.booking_status,'status',p.payout_status,'method',p.payout_method,'amount',p.amount,
    'account_name',case when r='admin' then p.account_name end,
    'account_ref',case when r='admin' then p.account_ref end,'bank_name',p.bank_name,
    'reference',p.payout_ref,'paid_at',p.paid_at,'transferred_at',p.transferred_at,'received_at',p.received_at,'auto_received_at',p.auto_received_at,'receipt_due_at',p.receipt_due_at,
    'proof_path',case when r='admin' then p.proof_path end,'receipt',p.receipt_snapshot,
    'issue_status',p.issue_status,'issue_note',p.issue_note,'issue_reported_at',p.issue_reported_at,
    'resolution_note',p.resolution_note,'resolved_at',p.resolved_at,
    'events',case when r='admin' then p.payout_events else '[]'::jsonb end) order by p.created_at desc),'[]'::jsonb) into result
  from public.buyback_payout p join public.booking_appointment b on b.booking_id=p.booking_id
  join public.e_waste_item e on e.item_id=b.item_id join public.customer c on c.customer_id=p.customer_id
  join public.profiles pr on pr.id=c.user_id
  where (p_booking_id is null or p.booking_id=p_booking_id) and (r='admin' or (r='customer' and c.user_id=auth.uid())
    or (r='collector' and exists(select 1 from public.pickup_task t join public.collector co using(collector_id) where t.booking_id=p.booking_id and co.user_id=auth.uid())));
  return result;
end $$;
notify pgrst,'reload schema';
commit;
