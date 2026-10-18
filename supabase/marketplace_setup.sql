-- Run after collector_assignment_conflict.sql. Project 1 4.2.2 fields are kept.
begin;

create table if not exists public.refurbishment_record (
  refurbishment_id uuid primary key default gen_random_uuid(),
  item_id uuid not null unique references public.e_waste_item(item_id),
  admin_id uuid not null references public.admin(admin_id),
  condition_before text not null,
  condition_after text not null,
  repair_note text not null,
  refurbishment_cost numeric(10,2) not null check (refurbishment_cost >= 0),
  refurbishment_status text not null check (refurbishment_status in ('ready', 'listed')),
  created_at timestamptz not null default now()
);

create table if not exists public.marketplace_product (
  product_id uuid primary key default gen_random_uuid(),
  item_id uuid not null unique references public.e_waste_item(item_id),
  refurbishment_id uuid not null unique references public.refurbishment_record(refurbishment_id),
  product_name text not null check (length(trim(product_name)) between 5 and 120),
  price numeric(10,2) not null check (price > 0),
  product_status text not null default 'available'
    check (product_status in ('available', 'reserved', 'sold', 'archived')),
  stock_quantity integer not null default 1 check (stock_quantity between 0 and 1),
  category text not null,
  brand text not null,
  model text not null,
  capacity text not null,
  grade char(1) not null check (grade in ('A', 'B', 'C', 'D')),
  battery_health_pct smallint check (battery_health_pct between 0 and 100),
  diagnostics text not null,
  warranty_months smallint not null default 0 check (warranty_months between 0 and 24),
  image_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  reservation_checkout_id uuid,
  constraint marketplace_stock_status check (
    (product_status = 'sold' and stock_quantity = 0) or
    (product_status <> 'sold' and stock_quantity = 1)
  )
);
create index if not exists marketplace_product_status_idx
  on public.marketplace_product(product_status, created_at desc);

create table if not exists public.marketplace_checkout (
  checkout_id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customer(customer_id),
  total_amount numeric(10,2) not null check (total_amount > 0),
  delivery_address text not null check (length(trim(delivery_address)) between 10 and 255),
  checkout_status text not null default 'creating'
    check (checkout_status in ('creating', 'open', 'paid', 'expired')),
  stripe_session_id text unique,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '31 minutes'
);
create index if not exists marketplace_checkout_customer_idx
  on public.marketplace_checkout(customer_id, created_at desc);
do $$
begin
  if not exists (
    select 1 from pg_constraint where conrelid = 'public.marketplace_product'::regclass
      and conname = 'marketplace_product_reservation_fk'
  ) then
    alter table public.marketplace_product add constraint marketplace_product_reservation_fk
      foreign key (reservation_checkout_id)
      references public.marketplace_checkout(checkout_id);
  end if;
end $$;
create table if not exists public.marketplace_checkout_item (
  checkout_id uuid not null references public.marketplace_checkout(checkout_id),
  product_id uuid not null references public.marketplace_product(product_id),
  quantity integer not null check (quantity = 1),
  price numeric(10,2) not null check (price > 0),
  primary key(checkout_id, product_id)
);

create table if not exists public.orders (
  order_id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customer(customer_id),
  total_amount numeric(10,2) not null check (total_amount > 0),
  order_status text not null default 'processing'
    check (order_status in ('processing', 'shipped', 'completed', 'cancelled')),
  created_at timestamptz not null default now(),
  delivery_address text not null,
  checkout_id uuid not null unique references public.marketplace_checkout(checkout_id),
  shipped_at timestamptz,
  completed_at timestamptz
);
create index if not exists orders_customer_created_idx
  on public.orders(customer_id, created_at desc);
create table if not exists public.order_item (
  order_item_id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(order_id),
  product_id uuid not null references public.marketplace_product(product_id),
  quantity integer not null check (quantity = 1),
  price numeric(10,2) not null check (price > 0),
  subtotal numeric(10,2) not null check (subtotal = price * quantity),
  unique(order_id, product_id),
  unique(product_id)
);
create table if not exists public.payment (
  payment_id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references public.orders(order_id),
  payment_method text not null,
  amount numeric(10,2) not null check (amount > 0),
  payment_status text not null check (payment_status in ('paid', 'refunded')),
  paid_at timestamptz,
  transaction_ref text not null unique
);

alter table public.refurbishment_record enable row level security;
alter table public.marketplace_product enable row level security;
alter table public.marketplace_checkout enable row level security;
alter table public.marketplace_checkout_item enable row level security;
alter table public.orders enable row level security;
alter table public.order_item enable row level security;
alter table public.payment enable row level security;

drop policy if exists "Admin reads refurbishment" on public.refurbishment_record;
create policy "Admin reads refurbishment" on public.refurbishment_record
  for select to authenticated using (public.current_app_role() = 'admin');
drop policy if exists "Customers read published products" on public.marketplace_product;
create policy "Customers read published products" on public.marketplace_product
  for select to authenticated using (
    public.current_app_role() = 'admin' or product_status = 'available' or
    exists (select 1 from public.order_item oi
      join public.orders o on o.order_id = oi.order_id
      join public.customer c on c.customer_id = o.customer_id
      where oi.product_id = marketplace_product.product_id and c.user_id = auth.uid())
  );
drop policy if exists "Customers read own checkout" on public.marketplace_checkout;
create policy "Customers read own checkout" on public.marketplace_checkout
  for select to authenticated using (
    public.current_app_role() = 'admin' or
    customer_id in (select c.customer_id from public.customer c where c.user_id = auth.uid())
  );
drop policy if exists "Customers read own checkout items" on public.marketplace_checkout_item;
create policy "Customers read own checkout items" on public.marketplace_checkout_item
  for select to authenticated using (
    public.current_app_role() = 'admin' or
    checkout_id in (select co.checkout_id from public.marketplace_checkout co
      join public.customer c on c.customer_id = co.customer_id where c.user_id = auth.uid())
  );
drop policy if exists "Customers read own orders" on public.orders;
create policy "Customers read own orders" on public.orders
  for select to authenticated using (
    public.current_app_role() = 'admin' or
    customer_id in (select c.customer_id from public.customer c where c.user_id = auth.uid())
  );
drop policy if exists "Customers read own order items" on public.order_item;
create policy "Customers read own order items" on public.order_item
  for select to authenticated using (
    public.current_app_role() = 'admin' or
    order_id in (select o.order_id from public.orders o
      join public.customer c on c.customer_id = o.customer_id where c.user_id = auth.uid())
  );
drop policy if exists "Customers read own payments" on public.payment;
create policy "Customers read own payments" on public.payment
  for select to authenticated using (
    public.current_app_role() = 'admin' or
    order_id in (select o.order_id from public.orders o
      join public.customer c on c.customer_id = o.customer_id where c.user_id = auth.uid())
  );
revoke all on public.refurbishment_record, public.marketplace_product,
  public.marketplace_checkout, public.marketplace_checkout_item,
  public.orders, public.order_item, public.payment from public, anon, authenticated;
grant select on public.refurbishment_record, public.marketplace_product,
  public.marketplace_checkout, public.marketplace_checkout_item,
  public.orders, public.order_item, public.payment to authenticated;
grant select on public.customer, public.marketplace_product,
  public.marketplace_checkout, public.marketplace_checkout_item to service_role;

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
  values ('ecocycle-marketplace', 'ecocycle-marketplace', true,
    5242880, array['image/jpeg']) on conflict (id) do nothing;
drop policy if exists "Admins upload marketplace photos" on storage.objects;
create policy "Admins upload marketplace photos" on storage.objects
  for insert to authenticated with check (
    bucket_id = 'ecocycle-marketplace' and
    public.current_app_role() = 'admin' and
    name like auth.uid()::text || '/%.jpg'
  );
drop policy if exists "Admins update marketplace photos" on storage.objects;
create policy "Admins update marketplace photos" on storage.objects
  for update to authenticated using (
    bucket_id = 'ecocycle-marketplace' and
    public.current_app_role() = 'admin' and name like auth.uid()::text || '/%.jpg'
  ) with check (
    bucket_id = 'ecocycle-marketplace' and
    public.current_app_role() = 'admin' and name like auth.uid()::text || '/%.jpg'
  );

create or replace function public.admin_marketplace_candidates()
returns table(item_id uuid, device_name text, condition_before text)
language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  return query
    select i.item_id, (i.brand || ' ' || i.model || ' ' || i.capacity)::text,
      pi.inspection_report
    from public.e_waste_item i
    join public.booking_appointment b on b.item_id = i.item_id
    join public.pickup_inspection pi on pi.booking_id = b.booking_id
    where b.booking_status = 'completed' and pi.offer_status = 'accepted'
      and not exists (select 1 from public.refurbishment_record r where r.item_id = i.item_id)
    order by b.created_at desc;
end;
$$;

create or replace function public.admin_publish_marketplace_product(
  p_item_id uuid, p_condition_after text, p_repair_note text,
  p_refurbishment_cost numeric, p_product_name text, p_price numeric,
  p_grade text, p_battery_health_pct integer, p_diagnostics text,
  p_warranty_months integer, p_image_path text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  target_admin uuid;
  target_item public.e_waste_item%rowtype;
  before_report text;
  new_refurbishment uuid;
  new_product uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select a.admin_id into target_admin from public.admin a
    where a.user_id = auth.uid() and a.status = 'active';
  if target_admin is null then raise exception 'Admin record is unavailable.'; end if;
  select * into target_item from public.e_waste_item i
    where i.item_id = p_item_id for update;
  if not found then raise exception 'Device not found.'; end if;
  select pi.inspection_report into before_report
    from public.booking_appointment b
    join public.pickup_inspection pi on pi.booking_id = b.booking_id
    where b.item_id = p_item_id and b.booking_status = 'completed'
      and pi.offer_status = 'accepted';
  if before_report is null then
    raise exception 'Only a completed, customer-accepted collection can be listed.';
  end if;
  if exists (select 1 from public.refurbishment_record r where r.item_id = p_item_id) then
    raise exception 'This device is already refurbished/listed.';
  end if;
  if length(trim(coalesce(p_condition_after, ''))) < 10 or
     length(trim(coalesce(p_repair_note, ''))) < 10 or
     length(trim(coalesce(p_product_name, ''))) not between 5 and 120 or
     length(trim(coalesce(p_diagnostics, ''))) < 10 or
     p_refurbishment_cost is null or p_refurbishment_cost < 0 or
     p_price is null or p_price <= 0 or p_grade not in ('A','B','C','D') or
     p_warranty_months is null or p_warranty_months not between 0 and 24 or
     (p_battery_health_pct is not null and p_battery_health_pct not between 0 and 100) then
    raise exception 'Complete the refurbishment details and enter a valid resale price.';
  end if;
  if p_image_path is not null and (
    p_image_path not like auth.uid()::text || '/%.jpg' or
    not exists (select 1 from storage.objects where bucket_id = 'ecocycle-marketplace'
      and name = p_image_path)
  ) then raise exception 'Upload the product photo first.'; end if;
  insert into public.refurbishment_record(item_id, admin_id, condition_before,
    condition_after, repair_note, refurbishment_cost, refurbishment_status)
  values (p_item_id, target_admin, before_report, trim(p_condition_after),
    trim(p_repair_note), p_refurbishment_cost, 'listed')
  returning refurbishment_id into new_refurbishment;
  insert into public.marketplace_product(item_id, refurbishment_id, product_name,
    price, product_status, stock_quantity, category, brand, model, capacity,
    grade, battery_health_pct, diagnostics, warranty_months, image_path)
  values (p_item_id, new_refurbishment, trim(p_product_name), p_price,
    'available', 1, target_item.category, target_item.brand,
    target_item.model, target_item.capacity, p_grade, p_battery_health_pct,
    trim(p_diagnostics), p_warranty_months, p_image_path)
  returning product_id into new_product;
  return new_product;
end;
$$;

create or replace function public.admin_update_marketplace_product(
  p_product_id uuid, p_product_name text, p_price numeric,
  p_diagnostics text, p_warranty_months integer, p_image_path text,
  p_grade text, p_battery_health_pct integer, p_archive boolean
)
returns void language plpgsql security definer set search_path = '' as $$
declare current_status text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select product_status into current_status from public.marketplace_product
    where product_id = p_product_id for update;
  if current_status not in ('available', 'archived') then
    raise exception 'Reserved or sold products cannot be edited.';
  end if;
  if length(trim(coalesce(p_product_name,''))) not between 5 and 120 or
     p_price is null or p_price <= 0 or
     length(trim(coalesce(p_diagnostics,''))) < 10 or
     p_warranty_months is null or p_warranty_months not between 0 and 24 or
     p_grade not in ('A','B','C','D') or
     (p_battery_health_pct is not null and p_battery_health_pct not between 0 and 100) then
    raise exception 'Enter valid listing details.';
  end if;
  if p_image_path is not null and (
    p_image_path not like auth.uid()::text || '/%.jpg' or
    not exists (select 1 from storage.objects where bucket_id = 'ecocycle-marketplace'
      and name = p_image_path)
  ) then raise exception 'Upload the product photo first.'; end if;
  update public.marketplace_product set product_name = trim(p_product_name),
    price = p_price, diagnostics = trim(p_diagnostics),
    warranty_months = p_warranty_months, image_path = p_image_path,
    grade = p_grade, battery_health_pct = p_battery_health_pct,
    product_status = case when p_archive then 'archived' else 'available' end,
    updated_at = now() where product_id = p_product_id;
end;
$$;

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
  select customer_id into buyer from public.customer
    where user_id = p_customer_user_id and customer_status = 'active';
  if buyer is null then raise exception 'Active customer account required.'; end if;
  if p_delivery_address is null or length(trim(p_delivery_address)) not between 10 and 255 then
    raise exception 'Enter a delivery address (10-255 characters).';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) not between 1 and 10 then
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
    if line.product_id is null or line.quantity <> 1 then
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

create or replace function public.marketplace_attach_stripe_session(
  p_checkout_id uuid, p_session_id text
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  update public.marketplace_checkout set stripe_session_id = p_session_id,
    checkout_status = 'open' where checkout_id = p_checkout_id and checkout_status = 'creating';
  if not found then raise exception 'Checkout is no longer creating.'; end if;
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
      and (p_session_id is null or stripe_session_id = p_session_id) for update;
  if not found then return; end if;
  update public.marketplace_product set product_status = 'available',
    reservation_checkout_id = null, updated_at = now()
    where reservation_checkout_id = p_checkout_id and product_status = 'reserved';
  update public.marketplace_checkout set checkout_status = 'expired'
    where checkout_id = p_checkout_id;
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
  select * into co from public.marketplace_checkout
    where checkout_id = p_checkout_id for update;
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
  if exists (select 1 from public.marketplace_checkout_item ci
    join public.marketplace_product p on p.product_id = ci.product_id
    where ci.checkout_id = p_checkout_id
      and (p.product_status <> 'reserved' or p.reservation_checkout_id <> p_checkout_id)) then
    raise exception 'Reserved stock is inconsistent; payment requires reconciliation.';
  end if;
  insert into public.orders(customer_id, total_amount, order_status,
    delivery_address, checkout_id)
    values (co.customer_id, co.total_amount, 'processing',
      co.delivery_address, p_checkout_id) returning order_id into new_order;
  for line in select * from public.marketplace_checkout_item
      where checkout_id = p_checkout_id loop
    insert into public.order_item(order_id, product_id, quantity, price, subtotal)
      values (new_order, line.product_id, line.quantity,
        line.price, line.price * line.quantity);
  end loop;
  insert into public.payment(order_id, payment_method, amount, payment_status,
    paid_at, transaction_ref)
    values (new_order, 'stripe_checkout', co.total_amount, 'paid', now(), p_transaction_ref);
  update public.marketplace_product set product_status = 'sold',
    stock_quantity = 0, reservation_checkout_id = null, updated_at = now()
    where reservation_checkout_id = p_checkout_id;
  update public.marketplace_checkout set checkout_status = 'paid'
    where checkout_id = p_checkout_id;
  return new_order;
end;
$$;

create or replace function public.admin_advance_marketplace_order(
  p_order_id uuid, p_next_status text
)
returns void language plpgsql security definer set search_path = '' as $$
declare previous text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select order_status into previous from public.orders
    where order_id = p_order_id for update;
  if not ((previous = 'processing' and p_next_status = 'shipped') or
          (previous = 'shipped' and p_next_status = 'completed')) then
    raise exception 'Order status must progress from processing to shipped to completed.';
  end if;
  update public.orders set order_status = p_next_status,
    shipped_at = case when p_next_status = 'shipped' then now() else shipped_at end,
    completed_at = case when p_next_status = 'completed' then now() else completed_at end
    where order_id = p_order_id;
end;
$$;

revoke execute on function public.admin_marketplace_candidates(),
  public.admin_publish_marketplace_product(uuid,text,text,numeric,text,numeric,text,integer,text,integer,text),
  public.admin_update_marketplace_product(uuid,text,numeric,text,integer,text,text,integer,boolean),
  public.admin_advance_marketplace_order(uuid,text) from public, anon;
grant execute on function public.admin_marketplace_candidates(),
  public.admin_publish_marketplace_product(uuid,text,text,numeric,text,numeric,text,integer,text,integer,text),
  public.admin_update_marketplace_product(uuid,text,numeric,text,integer,text,text,integer,boolean),
  public.admin_advance_marketplace_order(uuid,text) to authenticated;
revoke execute on function public.marketplace_reserve_checkout(uuid,jsonb,text),
  public.marketplace_attach_stripe_session(uuid,text),
  public.marketplace_release_checkout(uuid,text),
  public.marketplace_complete_checkout(uuid,text,integer,text,text)
  from public, anon, authenticated;
grant execute on function public.marketplace_reserve_checkout(uuid,jsonb,text),
  public.marketplace_attach_stripe_session(uuid,text),
  public.marketplace_release_checkout(uuid,text),
  public.marketplace_complete_checkout(uuid,text,integer,text,text)
  to service_role;
commit;
