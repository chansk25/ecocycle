-- Run once for projects that already executed marketplace_setup.sql.
-- Stripe Checkout can use cards, FPX or GrabPay; do not label every payment as a card.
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
