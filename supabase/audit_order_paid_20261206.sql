-- Audit trail: a paid Marketplace order.
-- Run once in the Supabase SQL Editor, AFTER admin_operations_setup.sql.
-- Safe to reapply. Adds one trigger only: audit_log keeps every attribute and
-- the payment functions are not replaced. Entries start from the day this
-- file is run.
--
-- New action
--   order.paid   the customer's payment was confirmed and the order was created
--
-- Later order events (shipped, received, cancelled, refunded) were already
-- recorded; the moment the order was paid for was not.
begin;

create or replace function private.audit_order_paid()
returns trigger language plpgsql security definer set search_path = '' as $$
declare buyer uuid;
begin
  if new.payment_status <> 'paid' then return null; end if;
  -- The payment provider confirms the payment, so nobody is signed in: the
  -- entry is recorded against the customer who placed the order.
  select c.user_id into buyer from public.orders o
    join public.customer c on c.customer_id = o.customer_id
    where o.order_id = new.order_id;
  insert into public.audit_log(actor_id, actor_role, action, target_type,
    target_id, summary, details)
  values (buyer,
    coalesce((select p.role::text from public.profiles p where p.id = buyer),
      'system'),
    'order.paid', 'order', new.order_id::text,
    private.ref_code('ORD', new.order_id) || ': ' || private.rm(new.amount) ||
      ' paid by ' || case new.payment_method
        when 'stripe_checkout' then 'Stripe checkout'
        else replace(new.payment_method, '_', ' ') end,
    jsonb_build_object('amount', new.amount,
      'payment_method', new.payment_method));
  return null;
exception when others then
  -- Like private.audit: an audit problem never blocks the payment.
  raise warning 'EcoCycle audit skipped: %', sqlerrm;
  return null;
end;
$$;
drop trigger if exists audit_order_paid on public.payment;
create trigger audit_order_paid after insert on public.payment
for each row execute function private.audit_order_paid();

revoke all on function private.audit_order_paid()
  from public, anon, authenticated;

commit;
