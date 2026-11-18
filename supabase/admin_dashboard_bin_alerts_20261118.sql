-- Install after smart_bin_notifications_20261118.sql and bin_dispatch_20261118.sql.
begin;
create or replace function public.admin_dashboard_bin_alerts()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare checked_at timestamptz := statement_timestamp();
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501';
  end if;
  return (
    with contact as (
      select d.bin_code, max(d.last_seen_at) as latest,
             max(d.last_seen_at) filter (where d.revoked_at is null) as active_latest
      from smart_bin_private.device d where d.last_seen_at <= checked_at
      group by d.bin_code
    ), bins as (
      select b.bin_code,b.location_name,b.address,b.latitude,b.longitude,b.status as bin_status,b.fill_level,b.last_updated,
             greatest(d.latest,h.last_contact_at) as last_contact_at,
             case when d.active_latest > checked_at - interval '90 seconds' then 'connected'
                  when d.latest is not null or h.ever_connected or h.last_contact_at is not null then 'lost'
                  else 'never' end as connection,
             t.status as clearance_status,t.task_id,t.revision,t.opened_at
      from public.smart_bin b
      left join contact d using (bin_code)
      left join smart_bin_notification_private.bin_state h using (bin_code)
      left join public.bin_clearance t on t.bin_code=b.bin_code and t.status not in ('completed','cancelled')
      where b.archived_at is null
    ), classified as (
      select *,case when clearance_status='queued' then 'dispatch'
                    when connection='lost' then 'offline'
                    when clearance_status is null and fill_level>=70 and fill_level<90 then 'almost_full'
                    when connection='never' then 'setup' end as reason
      from bins
    )
    select coalesce(jsonb_agg((to_jsonb(a)-'opened_at')
      order by case a.reason when 'dispatch' then 1 when 'offline' then 2 when 'almost_full' then 3 else 4 end,
        case when a.reason='dispatch' then a.opened_at end,
        case when a.reason='almost_full' then a.fill_level end desc,
        a.location_name,a.bin_code),'[]'::jsonb)
    from classified a where reason is not null
  );
end $$;
revoke all on function public.admin_dashboard_bin_alerts() from public,anon,authenticated,service_role;
grant execute on function public.admin_dashboard_bin_alerts() to authenticated;
comment on function public.admin_dashboard_bin_alerts() is
  'Admin dashboard, one row per non-archived bin needing attention or initial setup. Read only.';
notify pgrst,'reload schema';
commit;

