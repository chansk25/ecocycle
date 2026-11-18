-- Admin Dashboard: seven Malaysia calendar days of completed activity.
-- Run this file once in the Supabase SQL Editor. Safe to reapply.
begin;

create or replace function public.admin_dashboard_weekly_activity()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $function$
declare
  stamp timestamptz := statement_timestamp();
  today date := (stamp at time zone 'Asia/Kuala_Lumpur')::date;
  window_start timestamptz := (today - 6)::timestamp at time zone 'Asia/Kuala_Lumpur';
  days jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active administrator required.' using errcode = '42501';
  end if;

  with events(metric,stamp_at,source) as (
    select 'pickups', t.completed_at,
      case when t.arrival_method='demo' or h.verify_method='demo'
                  or t.proof_image_url like 'demo://%'
                  or (t.started_at at time zone 'Asia/Kuala_Lumpur')::date < b.pickup_date
                  or exists (select 1 from public.price_appraisal a where a.item_id=b.item_id
                             and a.calculation_breakdown @> '{"demo_seed":true}'::jsonb)
           then 'demo'
           when t.arrival_method='gps' and h.verify_method='code' and t.started_at is not null then 'real'
           else 'unknown' end
    from public.pickup_task t join public.booking_appointment b using (booking_id)
    left join public.pickup_handover h using (pickup_task_id)
    where t.task_status='completed' and b.booking_status='completed'
      and t.completed_at between window_start and stamp
    union all
    -- Payment activity is counted on its original payment day, even after refund.
    select 'orders',p.paid_at,
      case when left(c.stripe_session_id,8)='cs_test_' then 'demo'
           when left(c.stripe_session_id,8)='cs_live_' then 'real'
           else 'unknown' end
    from public.payment p join public.orders o using (order_id)
    left join public.marketplace_checkout c using (checkout_id)
    where p.payment_status in ('paid','refunded') and p.paid_at between window_start and stamp
    union all
    select 'deposits',coalesce(d.verified_at,d.disposed_at),
      case when d.is_demo then 'demo' when d.is_demo=false then 'real' else 'unknown' end
    from public.disposal_record d
    where d.disposal_status='accepted'
      and coalesce(d.verified_at,d.disposed_at) between window_start and stamp
  ), totals as (
    select (stamp_at at time zone 'Asia/Kuala_Lumpur')::date as day,metric,
      count(*) filter (where source='real') as real_count,
      count(*) filter (where source='demo') as demo_count,
      count(*) filter (where source='unknown') as unknown_count
    from events group by 1,2
  ), calendar as (
    select (today-6+i) as day, metric
    from generate_series(0,6) i cross join (values ('pickups'),('orders'),('deposits')) m(metric)
  ), daily as (
    select c.day,jsonb_object_agg(c.metric,jsonb_build_object(
      'real',coalesce(t.real_count,0),'demo',coalesce(t.demo_count,0),'unknown',coalesce(t.unknown_count,0)
    )) as metrics from calendar c left join totals t using (day,metric) group by c.day
  )
  select jsonb_agg(jsonb_build_object('day',day,'metrics',metrics) order by day) into days from daily;
  return jsonb_build_object('as_of',stamp,'days',days);
end;
$function$;

revoke all on function public.admin_dashboard_weekly_activity() from public, anon, authenticated, service_role;
grant execute on function public.admin_dashboard_weekly_activity() to authenticated;
notify pgrst, 'reload schema';
commit;

