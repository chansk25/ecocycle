-- Install after marketplace_return_tracking_20261124.sql.
begin;
alter table public.orders add column if not exists customer_received_at timestamptz;
alter table public.return_request add column if not exists withdrawn_at timestamptz;
alter table public.return_request drop constraint if exists return_request_status_check;
alter table public.return_request add constraint return_request_status_check
  check (status in ('requested','approved','rejected','refunded','withdrawn'));
alter table public.return_request drop constraint if exists return_request_withdrawal_record;
alter table public.return_request add constraint return_request_withdrawal_record
  check ((status = 'withdrawn') = (withdrawn_at is not null) and
    (status <> 'withdrawn' or (request_type = 'return' and decided_at is null)));
-- Retain the withdrawn record and its ID. A fresh application gets a fresh ID.
drop index if exists public.return_request_order_type_idx;
create unique index return_request_order_type_idx on public.return_request(order_id, request_type)
  where status <> 'withdrawn';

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
  on conflict (order_id, request_type) where status <> 'withdrawn' do update set status = 'approved',
    admin_note = excluded.admin_note, initiated_by = excluded.initiated_by,
    decided_by = excluded.decided_by, decided_at = excluded.decided_at
  returning return_id into result;
  perform private.audit('order.cancel_requested', 'order', p_order_id::text,
    'Admin cancellation: ' || trim(p_reason));
  return result;
end;
$$;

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
  if o.order_status <> 'completed' or o.completed_at is null or not exists
    (select 1 from public.payment where order_id=p_order_id and payment_status='paid')
    then raise exception 'Only delivered, paid orders can be acknowledged.'; end if;
  update public.orders set customer_received_at=clock_timestamp() where order_id=p_order_id
    returning customer_received_at into confirmed;
  perform private.audit('order.customer_received','order',p_order_id::text,'Customer confirmed receipt.');
  return confirmed;
end;
$$;

create or replace function public.customer_withdraw_return(p_return_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare oid uuid; r public.return_request%rowtype;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  select o.order_id into oid from public.orders o join public.customer c using(customer_id)
    join public.return_request rr on rr.order_id=o.order_id
    where rr.return_id=p_return_id and c.user_id=auth.uid() for update of o;
  if not found then raise exception 'Return request not found.'; end if;
  select * into strict r from public.return_request where return_id=p_return_id for update;
  if r.status='withdrawn' then return; end if;
  if r.request_type<>'return' or r.status<>'requested' then
    raise exception 'Only a return awaiting review can be withdrawn.';
  end if;
  update public.return_request set status='withdrawn',withdrawn_at=clock_timestamp() where return_id=p_return_id;
end;
$$;
revoke all on function public.customer_acknowledge_delivery(uuid), public.customer_withdraw_return(uuid) from public,anon;
grant execute on function public.customer_acknowledge_delivery(uuid), public.customer_withdraw_return(uuid) to authenticated;
commit;
