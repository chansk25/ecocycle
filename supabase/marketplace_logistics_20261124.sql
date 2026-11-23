-- Marketplace delivery v1. Apply after payment_review_20261124.sql.
begin;
alter table public.marketplace_checkout add column if not exists recipient_name text,
  add column if not exists recipient_phone text, add column if not exists delivery_postcode text;
alter table public.orders add column if not exists recipient_name text,
  add column if not exists recipient_phone text, add column if not exists delivery_postcode text,
  add column if not exists delivery_basis text, add column if not exists delivery_recorded_at timestamptz,
  add column if not exists delivery_recorded_by uuid;

create or replace function public.marketplace_reserve_delivery_checkout(
 p_customer_user_id uuid,p_items jsonb,p_delivery_address text,p_name text,p_phone text,p_postcode text
) returns uuid language plpgsql security definer set search_path='' as $$
declare id uuid; phone text := regexp_replace(trim(p_phone),'[ ()-]','','g');
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  if length(trim(coalesce(p_name,''))) not between 2 and 100
    or coalesce(phone,'') !~ '^[+]?[0-9]{8,15}$' or coalesce(trim(p_postcode),'') !~ '^[0-9]{5}$'
    then raise exception 'Check the recipient name, phone and five-digit Malaysian postcode.'; end if;
  id := public.marketplace_reserve_reviewable_checkout(p_customer_user_id,p_items,p_delivery_address);
  update public.marketplace_checkout set recipient_name=trim(p_name),recipient_phone=phone,delivery_postcode=trim(p_postcode)
    where checkout_id=id;
  return id;
end $$;

create or replace function private.copy_delivery_recipient() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.checkout_id is not null then
    select recipient_name,recipient_phone,delivery_postcode into new.recipient_name,new.recipient_phone,new.delivery_postcode
      from public.marketplace_checkout where checkout_id=new.checkout_id;
  end if;
  return new;
end $$;
drop trigger if exists copy_delivery_recipient on public.orders;
create trigger copy_delivery_recipient before insert on public.orders for each row execute function private.copy_delivery_recipient();

create or replace function public.admin_save_marketplace_shipment(
 p_order_id uuid,p_courier text,p_tracking_no text,p_expected_courier text,p_expected_tracking text,p_reason text,p_checked uuid[]
) returns jsonb language plpgsql security definer set search_path='' as $$
declare o public.orders%rowtype; company text:=trim(p_courier); tracking text:=upper(trim(p_tracking_no));
  matches uuid[]; buyer uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
  if length(coalesce(company,'')) not between 2 and 60 or coalesce(tracking,'') !~ '^[A-Z0-9][A-Z0-9-]{2,58}[A-Z0-9]$'
    then raise exception 'Choose a courier and enter a tracking number (4-60 letters, numbers or hyphens).'; end if;
  perform pg_advisory_xact_lock(hashtextextended(lower(company)||':'||tracking,830));
  select * into o from public.orders where order_id=p_order_id for update;
  if o.order_id is null or o.order_status not in ('processing','shipped') or
     not exists(select 1 from public.payment where order_id=p_order_id and payment_status='paid') or private.open_return_exists(p_order_id)
    then raise exception 'Only a paid order without an open cancellation or return can be shipped or corrected.'; end if;
  if o.order_status='shipped' and o.courier_name=company and o.tracking_no=tracking then return '[]'::jsonb; end if;
  if o.courier_name is distinct from p_expected_courier or o.tracking_no is distinct from p_expected_tracking
    then raise exception 'Shipment changed. Refresh and review the current tracking details.'; end if;
  if o.order_status='shipped' and length(trim(coalesce(p_reason,''))) not between 5 and 300
    then raise exception 'Explain the tracking correction (5-300 characters).'; end if;
  select coalesce(array_agg(order_id order by order_id),'{}'::uuid[]) into matches from public.orders
    where order_id<>p_order_id and lower(trim(courier_name))=lower(company) and upper(trim(tracking_no))=tracking;
  if cardinality(matches)>0 and matches is distinct from p_checked then return to_jsonb(matches); end if;
  if cardinality(matches)>0 then perform private.audit('order.shared_tracking','order',p_order_id::text,
    'Administrator reviewed a shared tracking number',jsonb_build_object('orders',matches)); end if;
  update public.orders set order_status='shipped',shipped_at=coalesce(shipped_at,now()),courier_name=company,tracking_no=tracking where order_id=p_order_id;
  if o.order_status='shipped' then
    perform private.audit('order.tracking_corrected','order',p_order_id::text,trim(p_reason),
      jsonb_build_object('previous_courier',o.courier_name,'previous_tracking',o.tracking_no,'courier',company,'tracking',tracking));
    select user_id into buyer from public.customer where customer_id=o.customer_id;
    perform private.notify(buyer,'order_shipped','Tracking details corrected',
      private.ref_code('ORD',p_order_id)||' now ships with '||company||', tracking '||tracking||'.',
      'order',p_order_id,'tracking_correction:'||gen_random_uuid()::text);
  end if;
  return '[]'::jsonb;
end $$;

create or replace function public.admin_ship_marketplace_order(p_order_id uuid,p_courier text,p_tracking_no text)
returns void language plpgsql security definer set search_path='' as $$
begin
 if public.admin_save_marketplace_shipment(p_order_id,p_courier,p_tracking_no,null,null,null,null)<>'[]'::jsonb
 then raise exception 'Review the duplicate tracking number in the updated app.'; end if;
end $$;

create or replace function public.admin_confirm_marketplace_delivery(p_order_id uuid,p_delivered_at timestamptz,p_basis text,p_expected_courier text,p_expected_tracking text)
returns void language plpgsql security definer set search_path='' as $$
declare o public.orders%rowtype;
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
 select * into o from public.orders where order_id=p_order_id for update;
 if o.order_status='completed' and o.completed_at=p_delivered_at and o.delivery_basis=p_basis then return; end if;
 if o.order_status is distinct from 'shipped' or o.shipped_at is null or not exists(select 1 from public.payment where order_id=p_order_id and payment_status='paid')
   or private.open_return_exists(p_order_id) then raise exception 'Only a paid, shipped order can be confirmed.'; end if;
 if o.courier_name is distinct from p_expected_courier or o.tracking_no is distinct from p_expected_tracking then raise exception 'Tracking changed. Refresh this order first.'; end if;
 if p_delivered_at is null or not isfinite(p_delivered_at) or p_delivered_at<o.shipped_at or p_delivered_at>now()
   then raise exception 'Delivery must be between shipment and the current time.'; end if;
 if coalesce(p_basis,'') not in ('courier','customer') then raise exception 'Select the source of delivery confirmation.'; end if;
 update public.orders set order_status='completed',completed_at=p_delivered_at,delivery_basis=p_basis,
   delivery_recorded_at=now(),delivery_recorded_by=auth.uid() where order_id=p_order_id;
 perform private.audit('order.delivery_confirmed','order',p_order_id::text,'Actual delivery time confirmed',
   jsonb_build_object('delivered_at',p_delivered_at,'basis',p_basis));
end $$;
create or replace function public.admin_advance_marketplace_order(p_order_id uuid,p_next_status text)
returns void language plpgsql security definer set search_path='' as $$
begin raise exception 'Open the updated order screen to record shipment or confirm the actual delivery time and source.'; end $$;

revoke all on function private.copy_delivery_recipient(), public.marketplace_reserve_delivery_checkout(uuid,jsonb,text,text,text,text) from public,anon,authenticated;
grant execute on function public.marketplace_reserve_delivery_checkout(uuid,jsonb,text,text,text,text) to service_role;
revoke all on function public.admin_save_marketplace_shipment(uuid,text,text,text,text,text,uuid[]),public.admin_confirm_marketplace_delivery(uuid,timestamptz,text,text,text) from public,anon;
grant execute on function public.admin_save_marketplace_shipment(uuid,text,text,text,text,text,uuid[]),public.admin_confirm_marketplace_delivery(uuid,timestamptz,text,text,text) to authenticated;
commit;
