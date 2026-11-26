-- Marketplace order counts, payments, refunds and order CSV share the Dashboard source rules.
begin;
create or replace function private.market_report_in_scope(session_id text, include_demo boolean)
returns boolean language sql immutable set search_path='' as $$
 select left(session_id,8)='cs_live_' or (include_demo is true and left(session_id,8)='cs_test_')
$$;
revoke all on function private.market_report_in_scope(text,boolean) from public,anon,authenticated;

create or replace function public.admin_scoped_report_summary(p_from date,p_to date,p_include_demo boolean)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare start_at timestamptz := p_from::timestamp at time zone 'Asia/Kuala_Lumpur';
declare end_at timestamptz := (p_to+1)::timestamp at time zone 'Asia/Kuala_Lumpur';
declare base jsonb;
declare marketplace jsonb;
begin
  -- The existing report checks active admin role and validates the requested period.
  base := public.admin_report_summary(p_from,p_to);
  with scoped as (
    select o.order_id,o.created_at from public.orders o
    join public.marketplace_checkout c using(checkout_id)
    where private.market_report_in_scope(c.stripe_session_id,p_include_demo)
  ), refunds as (
    select r.refund_amount from public.return_request r join scoped s using(order_id)
    where r.status='refunded' and r.refunded_at >= start_at and r.refunded_at < end_at
  )
  select jsonb_build_object(
    'orders',(select count(*) from scoped where created_at>=start_at and created_at<end_at),
    'revenue',(select coalesce(sum(p.amount),0) from public.payment p join scoped s using(order_id)
      where p.payment_status in ('paid','refunded') and p.paid_at>=start_at and p.paid_at<end_at),
    'refunds_count',(select count(*) from refunds),
    'refunds_amount',(select coalesce(sum(refund_amount),0) from refunds)
  ) into marketplace;
  return base || marketplace;
end $$;

create or replace function public.admin_scoped_order_rows(p_from date,p_to date,p_include_demo boolean)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare start_at timestamptz := p_from::timestamp at time zone 'Asia/Kuala_Lumpur';
declare end_at timestamptz := (p_to+1)::timestamp at time zone 'Asia/Kuala_Lumpur';
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.' using errcode='42501';
  end if;
  perform private.check_report_period(p_from,p_to);

    select coalesce(jsonb_agg(jsonb_build_object(
      'reference', private.ref_code('ORD', o.order_id),
      'payment_source', case when left(csh.stripe_session_id,8)='cs_live_' then 'Live' else 'Sandbox' end,
      'report_scope', case when p_include_demo then 'Live and Sandbox' else 'Live only' end,
      'created_at', o.created_at, 'customer', p.display_name,
      'items', (select string_agg(mp.product_name, '; ') from public.order_item oi
        join public.marketplace_product mp on mp.product_id = oi.product_id
        where oi.order_id = o.order_id),
      'total', o.total_amount, 'status', o.order_status,
      'payment_status', pay.payment_status, 'paid_at', pay.paid_at,
      'courier', o.courier_name, 'tracking_no', o.tracking_no,
      'refund_status', r.status, 'refund_amount', r.refund_amount
    ) order by o.created_at), '[]'::jsonb) into result
    from public.orders o
    join public.marketplace_checkout csh using (checkout_id)
    join public.customer c on c.customer_id = o.customer_id
    join public.profiles p on p.id = c.user_id
    left join public.payment pay on pay.order_id = o.order_id
    left join lateral (select rr.status, rr.refund_amount from public.return_request rr
      where rr.order_id = o.order_id order by rr.requested_at desc limit 1) r on true
    where private.market_report_in_scope(csh.stripe_session_id,p_include_demo) and o.created_at >= start_at and o.created_at < end_at;
  
  return result;
end $$;
revoke all on function public.admin_scoped_report_summary(date,date,boolean),public.admin_scoped_order_rows(date,date,boolean) from public,anon;
grant execute on function public.admin_scoped_report_summary(date,date,boolean),public.admin_scoped_order_rows(date,date,boolean) to authenticated;
notify pgrst,'reload schema';
commit;
