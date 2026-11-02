-- Marketplace feedback. Run AFTER admin_operations_setup.sql and
-- feedback_security_20261102.sql; BEFORE notification_email_20261102.sql.
-- Retains every Project 1 4.2.2 attribute. No remote operations in this change.
-- Added order_item: inventory_released_at (timestamptz), product_snapshot (jsonb).
-- Added marketplace_product: return_state (text).
-- Added return_request: initiated_by/received_by/inspected_by (profile UUID FKs),
-- received_at/inspected_at/refund_started_at (timestamptz), inspection_note (text),
-- inspection_passed (boolean), refund_state/stripe_refund_id/stripe_payment_intent/refund_error (text).
-- New admin RPCs: admin_cancel_marketplace_order, admin_receive_marketplace_return,
-- admin_inspect_marketplace_return. New service RPCs: marketplace_prepare_refund,
-- marketplace_apply_refund, marketplace_refund_error.
-- Open refund requests keep status=approved, including pending/error outcomes.
-- Lock order: checkout paths PROFILE -> CHECKOUT -> sorted PRODUCTS;
-- order paths ORDER -> RETURN -> PAYMENT -> sorted PRODUCTS.
-- Parent deactivation must lock the same profile before checking open work.
-- Provider delivery required later: refund.created/refund.updated/refund.failed
-- to marketplace-webhook (STRIPE_SECRET_KEY required). No deployment here.
begin;

-- Historical sale rows remain immutable; only unreleased inventory is unique.
alter table public.order_item add column if not exists inventory_released_at timestamptz;
alter table public.order_item add column if not exists product_snapshot jsonb;
update public.order_item oi set product_snapshot = jsonb_build_object(
  'product_name', p.product_name, 'grade', p.grade, 'capacity', p.capacity,
  'warranty_months', p.warranty_months)
from public.marketplace_product p where p.product_id = oi.product_id
  and oi.product_snapshot is null;
alter table public.order_item drop constraint if exists order_item_product_id_key;
create unique index if not exists order_item_active_inventory_idx
  on public.order_item(product_id) where inventory_released_at is null;

alter table public.marketplace_product add column if not exists return_state text
  not null default 'none' check (return_state in
    ('none','awaiting_receipt','awaiting_inspection','passed','failed'));
alter table public.marketplace_product drop constraint if exists marketplace_stock_status;
alter table public.marketplace_product add constraint marketplace_stock_status check (
  (product_status = 'sold' and stock_quantity = 0) or
  (product_status in ('available','reserved') and stock_quantity = 1) or
  (product_status = 'archived' and stock_quantity in (0,1)));

alter table public.return_request add column if not exists initiated_by uuid references public.profiles(id);
alter table public.return_request add column if not exists received_at timestamptz;
alter table public.return_request add column if not exists received_by uuid references public.profiles(id);
alter table public.return_request add column if not exists inspected_at timestamptz;
alter table public.return_request add column if not exists inspected_by uuid references public.profiles(id);
alter table public.return_request add column if not exists inspection_note text;
alter table public.return_request add column if not exists inspection_passed boolean;
alter table public.return_request add column if not exists refund_state text not null default 'none'
  check (refund_state in ('none','processing','pending','requires_action','succeeded','failed','canceled','error'));
alter table public.return_request add column if not exists stripe_refund_id text;
alter table public.return_request add column if not exists stripe_payment_intent text;
alter table public.return_request add column if not exists refund_started_at timestamptz;
alter table public.return_request add column if not exists refund_error text;
create unique index if not exists return_request_stripe_refund_idx
  on public.return_request(stripe_refund_id) where stripe_refund_id is not null;

-- Do not assume legacy refunded returns were received or checked.
update public.marketplace_product p set return_state = 'awaiting_receipt',
  stock_quantity = 0, product_status = 'archived'
where p.return_state = 'none' and exists (select 1 from public.order_item oi
  join public.return_request r on r.order_id = oi.order_id
  where oi.product_id = p.product_id and oi.inventory_released_at is null
    and r.request_type = 'return' and r.status = 'refunded');
update public.order_item oi set inventory_released_at = r.refunded_at
from public.return_request r join public.orders o on o.order_id = r.order_id
where oi.order_id = r.order_id and r.request_type = 'cancel'
  and r.status = 'refunded' and o.shipped_at is null and oi.inventory_released_at is null;

create or replace function private.prevent_sold_product_relisting()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.product_status in ('available','reserved') and exists (
      select 1 from public.order_item where product_id = new.product_id
        and inventory_released_at is null) then
    raise exception 'Inventory is held by a sale, refund or return inspection.';
  end if;
  return new;
end;
$$;

-- A snapshot prevents edits for a resale changing old receipts/warranties.
create or replace function private.marketplace_sale_snapshot()
returns trigger language plpgsql security definer set search_path = '' as $$
declare p public.marketplace_product%rowtype;
begin
  select * into p from public.marketplace_product where product_id = new.product_id for update;
  if p.product_status <> 'reserved' or not exists (select 1 from public.orders o
      where o.order_id = new.order_id and o.checkout_id = p.reservation_checkout_id) then
    raise exception 'Sale requires this order checkout to hold the device.';
  end if;
  new.product_snapshot := jsonb_build_object('product_name', p.product_name,
    'grade', p.grade, 'capacity', p.capacity, 'warranty_months', p.warranty_months);
  new.inventory_released_at := null;
  return new;
end;
$$;
drop trigger if exists marketplace_sale_snapshot on public.order_item;
create trigger marketplace_sale_snapshot before insert on public.order_item
for each row execute function private.marketplace_sale_snapshot();

create or replace function public.marketplace_reserve_checkout(
  p_customer_user_id uuid, p_items jsonb, p_delivery_address text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  buyer uuid;
  co uuid;
  line record;
  listing public.marketplace_product%rowtype;
  total numeric(10,2) := 0;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  -- Shared with account deactivation: profile FIRST, then checkout, products.
  perform 1 from public.profiles where id = p_customer_user_id for update;
  if not exists (select 1 from public.profiles where id = p_customer_user_id
      and role = 'customer' and status = 'active' and deleted_at is null) then
    raise exception 'Active customer account required.';
  end if;
  select customer_id into buyer from public.customer
    where user_id = p_customer_user_id and customer_status = 'active';
  if buyer is null then raise exception 'Active customer account required.'; end if;
  if exists (select 1 from public.marketplace_checkout where customer_id = buyer
      and checkout_status in ('creating','open')) then
    raise exception 'Finish or cancel the earlier checkout first.';
  end if;
  if p_delivery_address is null or length(trim(p_delivery_address)) not between 10 and 255 then
    raise exception 'Enter a delivery address (10-255 characters).';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) not between 1 and 10 then
    raise exception 'Cart must contain 1-10 products.';
  end if;
  if (select count(*) from jsonb_to_recordset(p_items) as x(product_id uuid, quantity integer))
      <> (select count(distinct x.product_id) from
        jsonb_to_recordset(p_items) as x(product_id uuid, quantity integer)) then
    raise exception 'Duplicate products in cart.';
  end if;
  insert into public.marketplace_checkout(customer_id, total_amount, delivery_address)
    values (buyer, 0.01, trim(p_delivery_address)) returning checkout_id into co;
  for line in select x.product_id, x.quantity from
      jsonb_to_recordset(p_items) as x(product_id uuid, quantity integer)
      order by x.product_id loop
    if line.product_id is null or line.quantity is distinct from 1 then
      raise exception 'Each refurbished device has quantity one.';
    end if;
    select * into listing from public.marketplace_product
      where product_id = line.product_id for update;
    if not found or listing.product_status <> 'available' or listing.stock_quantity <> 1 then
      raise exception 'A product is no longer available. Refresh your cart.';
    end if;
    update public.marketplace_product set product_status = 'reserved',
      reservation_checkout_id = co, updated_at = now() where product_id = line.product_id;
    insert into public.marketplace_checkout_item(checkout_id, product_id, quantity, price)
      values (co, line.product_id, 1, listing.price);
    total := total + listing.price;
  end loop;
  update public.marketplace_checkout set total_amount = total where checkout_id = co;
  return co;
end;
$$;

create or replace function public.marketplace_complete_checkout(
  p_checkout_id uuid, p_session_id text, p_amount_cents integer,
  p_currency text, p_transaction_ref text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare co public.marketplace_checkout%rowtype;
declare new_order uuid;
declare line record;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  -- Payment reconciliation also serializes with profile deactivation.
  perform 1 from public.profiles p join public.customer c on c.user_id = p.id
    join public.marketplace_checkout ch on ch.customer_id = c.customer_id
    where ch.checkout_id = p_checkout_id for update of p;
  select * into co from public.marketplace_checkout
    where checkout_id = p_checkout_id for update;
  if co.checkout_status = 'creating' and co.stripe_session_id is null
      and p_session_id like 'cs_%' and p_currency = 'myr'
      and p_amount_cents = (co.total_amount * 100)::integer then
    -- Trusted reconciliation verifies Stripe metadata before calling this RPC.
    -- Recover a crash between session creation and attachment.
    update public.marketplace_checkout set stripe_session_id = p_session_id,
      checkout_status = 'open' where checkout_id = p_checkout_id;
    co.stripe_session_id := p_session_id;
    co.checkout_status := 'open';
  end if;
  if co.checkout_id is null or co.stripe_session_id is distinct from p_session_id
     or p_currency is distinct from 'myr' or
     p_amount_cents is distinct from (co.total_amount * 100)::integer then
    raise exception 'Stripe payment does not match the reserved checkout.';
  end if;
  if co.checkout_status = 'paid' then
    select order_id into new_order from public.orders where checkout_id = p_checkout_id;
    return new_order;
  end if;
  if co.checkout_status <> 'open' then raise exception 'Checkout is not payable.'; end if;
  if not exists (select 1 from public.customer c join public.profiles p on p.id = c.user_id
      where c.customer_id = co.customer_id and p.status = 'active'
        and p.role = 'customer' and p.deleted_at is null and c.customer_status = 'active') then
    raise exception 'Customer is inactive; paid checkout requires reconciliation.';
  end if;
  perform 1 from public.marketplace_product p join public.marketplace_checkout_item ci
    on ci.product_id = p.product_id where ci.checkout_id = p_checkout_id
    order by p.product_id for update of p;
  if exists (select 1 from public.marketplace_checkout_item ci
    join public.marketplace_product p on p.product_id = ci.product_id
    where ci.checkout_id = p_checkout_id
      and (p.product_status <> 'reserved' or p.reservation_checkout_id is distinct from p_checkout_id)) then
    raise exception 'Reserved stock is inconsistent; payment requires reconciliation.';
  end if;
  insert into public.orders(customer_id, total_amount, order_status,
    delivery_address, checkout_id)
    values (co.customer_id, co.total_amount, 'processing',
      co.delivery_address, p_checkout_id) returning order_id into new_order;
  for line in select * from public.marketplace_checkout_item
      where checkout_id = p_checkout_id order by product_id loop
    insert into public.order_item(order_id, product_id, quantity, price, subtotal)
      values (new_order, line.product_id, line.quantity,
        line.price, line.price * line.quantity);
  end loop;
  insert into public.payment(order_id, payment_method, amount, payment_status,
    paid_at, transaction_ref)
    values (new_order, 'stripe_checkout', co.total_amount, 'paid', now(), p_transaction_ref);
  update public.marketplace_product set product_status = 'sold',
    stock_quantity = 0, return_state = 'none', reservation_checkout_id = null, updated_at = now()
    where reservation_checkout_id = p_checkout_id;
  update public.marketplace_checkout set checkout_status = 'paid'
    where checkout_id = p_checkout_id;
  return new_order;
end;
$$;
create or replace function public.marketplace_release_checkout(
  p_checkout_id uuid, p_session_id text default null
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  perform 1 from public.marketplace_checkout
    where checkout_id = p_checkout_id and checkout_status in ('creating','open')
      and (p_session_id is null or stripe_session_id = p_session_id or
        (checkout_status = 'creating' and stripe_session_id is null)) for update;
  if not found then return; end if;
  update public.marketplace_product set product_status = 'available',
    reservation_checkout_id = null, updated_at = now()
    where reservation_checkout_id = p_checkout_id and product_status = 'reserved';
  update public.marketplace_checkout set checkout_status = 'expired'
    where checkout_id = p_checkout_id;
end;
$$;


-- Every order operation locks ORDER before RETURN, PAYMENT, then sorted PRODUCTS.
-- admin_ship_marketplace_order already locks ORDER and checks approved requests;
-- approved remains open throughout pending/error refunds so shipping stays blocked.
create or replace function public.admin_cancel_marketplace_order(p_order_id uuid, p_reason text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare o public.orders%rowtype; r public.return_request%rowtype; result uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if length(trim(coalesce(p_reason,''))) not between 10 and 500 then
    raise exception 'Enter the cancellation reason (10-500 characters).';
  end if;
  select * into o from public.orders where order_id = p_order_id for update;
  if o.order_id is null or o.order_status <> 'processing' or o.shipped_at is not null then
    raise exception 'Only a paid, unshipped order can be cancelled.';
  end if;
  if not exists (select 1 from public.payment where order_id = p_order_id and payment_status = 'paid') then
    raise exception 'Only a paid order can be cancelled.';
  end if;
  select * into r from public.return_request where order_id = p_order_id
    and request_type = 'cancel' for update;
  if r.status in ('approved','refunded') then return r.return_id; end if;
  insert into public.return_request(order_id, customer_id, request_type,
    reason_code, details, status, admin_note, initiated_by, decided_by, decided_at)
  values (p_order_id, o.customer_id, 'cancel', 'other', trim(p_reason), 'approved',
    trim(p_reason), auth.uid(), auth.uid(), now())
  on conflict (order_id, request_type) do update set status = 'approved',
    admin_note = excluded.admin_note, initiated_by = excluded.initiated_by,
    decided_by = excluded.decided_by, decided_at = excluded.decided_at
  returning return_id into result;
  perform private.audit('order.cancel_requested', 'order', p_order_id::text,
    'Admin cancellation: ' || trim(p_reason));
  return result;
end;
$$;
create or replace function public.admin_decide_return(
  p_return_id uuid, p_approve boolean, p_note text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.return_request%rowtype; o public.orders%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select o1.* into o from public.orders o1 join public.return_request r1
    on r1.order_id = o1.order_id where r1.return_id = p_return_id for update of o1;
  select * into r from public.return_request where return_id = p_return_id for update;
  if r.return_id is null or r.status <> 'requested' then raise exception 'Request is not awaiting a decision.'; end if;
  if p_approve is null or length(coalesce(p_note,'')) > 500 or
      (not p_approve and length(trim(coalesce(p_note,''))) < 5) then
    raise exception 'Give a valid decision and note (5-500 characters for rejection).';
  end if;
  if p_approve and r.request_type = 'cancel' and
      (o.order_status <> 'processing' or o.shipped_at is not null) then
    raise exception 'Shipped orders cannot be cancelled.';
  end if;
  update public.return_request set status = case when p_approve then 'approved' else 'rejected' end,
    admin_note = nullif(trim(p_note),''), decided_at = now(), decided_by = auth.uid()
    where return_id = p_return_id;
  if p_approve and r.request_type = 'return' then
    perform 1 from public.marketplace_product p join public.order_item oi on oi.product_id = p.product_id
      where oi.order_id = o.order_id order by p.product_id for update of p;
    update public.marketplace_product p set return_state = 'awaiting_receipt', updated_at = now()
      from public.order_item oi where oi.order_id = o.order_id and oi.product_id = p.product_id
        and oi.inventory_released_at is null;
  end if;
end;
$$;
create or replace function private.marketplace_release_refunded_inventory(p_return_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.return_request%rowtype;
begin
  select * into r from public.return_request where return_id = p_return_id;
  if r.status <> 'refunded' or (r.request_type = 'return' and
      (r.received_at is null or r.inspected_at is null or r.inspection_passed is distinct from true)) then return; end if;
  perform 1 from public.marketplace_product p join public.order_item oi on oi.product_id = p.product_id
    where oi.order_id = r.order_id order by p.product_id for update of p;
  -- Released history must never touch the same product in a later sale.
  update public.marketplace_product p set product_status = 'archived', stock_quantity = 1,
    reservation_checkout_id = null, updated_at = now()
    from public.order_item oi where oi.order_id = r.order_id and oi.product_id = p.product_id
      and oi.inventory_released_at is null;
  update public.order_item set inventory_released_at = now()
    where order_id = r.order_id and inventory_released_at is null;
end;
$$;
create or replace function public.admin_receive_marketplace_return(p_return_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.return_request%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active admin account required.'; end if;
  perform 1 from public.orders o join public.return_request rr on rr.order_id = o.order_id
    where rr.return_id = p_return_id for update of o;
  select * into r from public.return_request where return_id = p_return_id for update;
  if r.return_id is null or r.request_type <> 'return' or r.status not in ('approved','refunded') then
    raise exception 'Approve the return before recording receipt.';
  end if;
  if r.received_at is not null then return; end if;
  perform 1 from public.marketplace_product p join public.order_item oi on oi.product_id = p.product_id
    where oi.order_id = r.order_id order by p.product_id for update of p;
  update public.return_request set received_at = now(), received_by = auth.uid() where return_id = p_return_id;
  update public.marketplace_product p set return_state = 'awaiting_inspection', updated_at = now()
    from public.order_item oi where oi.order_id = r.order_id and oi.product_id = p.product_id
      and oi.inventory_released_at is null;
  perform private.audit('return.received', 'order', r.order_id::text, 'All returned devices recorded received.');
end;
$$;
create or replace function public.admin_inspect_marketplace_return(
  p_return_id uuid, p_passed boolean, p_note text
)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.return_request%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active admin account required.'; end if;
  if p_passed is null or length(trim(coalesce(p_note,''))) not between 10 and 1000 then
    raise exception 'Record inspection findings (10-1000 characters).';
  end if;
  perform 1 from public.orders o join public.return_request rr on rr.order_id = o.order_id
    where rr.return_id = p_return_id for update of o;
  select * into r from public.return_request where return_id = p_return_id for update;
  if r.return_id is null or r.request_type <> 'return' or r.received_at is null
      or r.status not in ('approved','refunded') then raise exception 'Record receipt before inspection.'; end if;
  if exists (select 1 from public.order_item where order_id = r.order_id and inventory_released_at is not null) then
    raise exception 'This return was already cleared for resale.';
  end if;
  perform 1 from public.marketplace_product p join public.order_item oi on oi.product_id = p.product_id
    where oi.order_id = r.order_id order by p.product_id for update of p;
  update public.return_request set inspected_at = now(), inspected_by = auth.uid(),
    inspection_passed = p_passed, inspection_note = trim(p_note) where return_id = p_return_id;
  update public.marketplace_product p set return_state = case when p_passed then 'passed' else 'failed' end,
    updated_at = now() from public.order_item oi where oi.order_id = r.order_id
      and oi.product_id = p.product_id and oi.inventory_released_at is null;
  perform private.marketplace_release_refunded_inventory(p_return_id);
  perform private.audit('return.inspected', 'order', r.order_id::text, trim(p_note), jsonb_build_object('passed',p_passed));
end;
$$;
-- Durable intent BEFORE contacting Stripe. The approved request is the shipping
-- fence across HTTP calls, timeouts, webhook retries, and failed refunds.
create or replace function public.marketplace_prepare_refund(
  p_return_id uuid, p_admin_user_id uuid, p_payment_intent text
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.return_request%rowtype; o public.orders%rowtype; pay public.payment%rowtype;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  if not exists (select 1 from public.profiles where id = p_admin_user_id and role = 'admin' and status = 'active') then
    raise exception 'Active admin account required.';
  end if;
  select o1.* into o from public.orders o1 join public.return_request r1 on r1.order_id = o1.order_id
    where r1.return_id = p_return_id for update of o1;
  select * into r from public.return_request where return_id = p_return_id for update;
  if r.return_id is null or r.status not in ('approved','refunded') then raise exception 'Approve the request before refunding.'; end if;
  if r.request_type = 'cancel' and (o.shipped_at is not null or o.order_status not in ('processing','refunded')) then
    raise exception 'Shipped orders cannot be cancelled.';
  end if;
  select * into pay from public.payment where order_id = o.order_id for update;
  if pay.payment_id is null or (r.status <> 'refunded' and pay.payment_status <> 'paid') then raise exception 'No paid payment found.'; end if;
  if p_payment_intent is null or p_payment_intent not like 'pi_%' or
      (pay.transaction_ref like 'pi_%' and pay.transaction_ref <> p_payment_intent) or
      (r.stripe_payment_intent is not null and r.stripe_payment_intent <> p_payment_intent) then
    raise exception 'Refund does not match the original payment.';
  end if;
  update public.return_request set stripe_payment_intent = p_payment_intent,
    refund_started_at = coalesce(refund_started_at, now()),
    refund_state = case when refund_state = 'none' then 'processing' else refund_state end
    where return_id = p_return_id returning * into r;
  return to_jsonb(r) || jsonb_build_object('amount_cents',(pay.amount * 100)::integer);
end;
$$;
create or replace function public.marketplace_apply_refund(
  p_return_id uuid, p_refund_id text, p_payment_intent text, p_amount_cents integer,
  p_currency text, p_status text, p_error text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.return_request%rowtype; o public.orders%rowtype; pay public.payment%rowtype;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  select o1.* into o from public.orders o1 join public.return_request r1 on r1.order_id = o1.order_id
    where r1.return_id = p_return_id for update of o1;
  select * into r from public.return_request where return_id = p_return_id for update;
  select * into pay from public.payment where order_id = o.order_id for update;
  if r.return_id is null or r.status not in ('approved','refunded') or
      p_refund_id is null or p_refund_id not like 're_%' or
      p_payment_intent is distinct from r.stripe_payment_intent or r.stripe_payment_intent is null or
      p_amount_cents is distinct from (pay.amount * 100)::integer or p_currency is distinct from 'myr' or
      p_status is null or p_status not in ('pending','requires_action','succeeded','failed','canceled') then
    raise exception 'Stripe refund does not match the approved full refund.';
  end if;
  if r.status = 'refunded' then return; end if;
  if r.stripe_refund_id is not null and r.stripe_refund_id <> p_refund_id and not
      (r.refund_state in ('failed','canceled') and p_status = 'succeeded') then
    raise exception 'Another refund is already linked; reconcile it first.';
  end if;
  if r.request_type = 'cancel' and (o.shipped_at is not null or o.order_status <> 'processing') then
    raise exception 'Shipped orders cannot be cancelled.';
  end if;
  -- Terminal outcomes cannot be regressed by a late pending event.
  if r.refund_state in ('failed','canceled') and p_status in ('pending','requires_action') then return; end if;
  update public.return_request set stripe_refund_id = p_refund_id, refund_state = p_status,
    refund_error = left(p_error,1000) where return_id = p_return_id;
  if p_status <> 'succeeded' then return; end if;
  update public.payment set payment_status = 'refunded' where order_id = o.order_id;
  update public.orders set order_status = 'refunded' where order_id = o.order_id;
  update public.return_request set status = 'refunded', refund_ref = p_refund_id,
    refund_amount = pay.amount, refunded_at = now(), refund_error = null where return_id = p_return_id;
  perform 1 from public.marketplace_product p join public.order_item oi on oi.product_id = p.product_id
    where oi.order_id = o.order_id order by p.product_id for update of p;
  update public.marketplace_product p set product_status = 'archived', stock_quantity = 0,
    return_state = case when r.request_type = 'return' and r.received_at is null then 'awaiting_receipt'
      when r.request_type = 'return' and r.inspected_at is null then 'awaiting_inspection' else p.return_state end,
    updated_at = now() from public.order_item oi where oi.order_id = o.order_id
      and oi.product_id = p.product_id and oi.inventory_released_at is null;
  perform private.marketplace_release_refunded_inventory(p_return_id);
end;
$$;
create or replace function public.marketplace_refund_error(p_return_id uuid, p_error text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  update public.return_request set refund_error = left(p_error,1000),
    refund_state = case when stripe_refund_id is null then 'error' else refund_state end
    where return_id = p_return_id and status = 'approved';
end;
$$;
-- Old clients must not mark a refund successful from an arbitrary reference.
create or replace function private.complete_refund(p_return_id uuid, p_refund_ref text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'Use marketplace-refund to verify the refund with Stripe.';
end;
$$;
create or replace function public.marketplace_complete_refund(
  p_return_id uuid, p_refund_ref text, p_amount_cents integer
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'Update marketplace-refund and marketplace-webhook to the verified refund flow.';
end;
$$;
revoke all on function private.marketplace_sale_snapshot(), private.marketplace_release_refunded_inventory(uuid)
  from public, anon, authenticated;
revoke all on function public.admin_cancel_marketplace_order(uuid,text),
  public.admin_receive_marketplace_return(uuid), public.admin_inspect_marketplace_return(uuid,boolean,text)
  from public, anon;
grant execute on function public.admin_cancel_marketplace_order(uuid,text),
  public.admin_receive_marketplace_return(uuid), public.admin_inspect_marketplace_return(uuid,boolean,text) to authenticated;
revoke all on function public.marketplace_prepare_refund(uuid,uuid,text),
  public.marketplace_apply_refund(uuid,text,text,integer,text,text,text),
  public.marketplace_refund_error(uuid,text) from public, anon, authenticated;
grant execute on function public.marketplace_prepare_refund(uuid,uuid,text),
  public.marketplace_apply_refund(uuid,text,text,integer,text,text,text),
  public.marketplace_refund_error(uuid,text) to service_role;
commit;
