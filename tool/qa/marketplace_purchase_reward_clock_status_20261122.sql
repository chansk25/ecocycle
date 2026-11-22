-- Read-only status check for the purchase shown by the owner. No dates or balances change.
select jsonb_build_object(
  'schedule', (select jsonb_build_object('active',j.active,'schedule',j.schedule)
    from cron.job j where j.jobname='ecocycle-marketplace-purchase-points'),
  'recent_worker_runs', (select coalesce(jsonb_agg(to_jsonb(r)),'[]'::jsonb) from (
    select d.status,d.start_time,d.end_time
    from cron.job_run_details d join cron.job j using(jobid)
    where j.jobname='ecocycle-marketplace-purchase-points'
    order by d.start_time desc limit 3) r),
  'purchase', (select jsonb_build_object(
    'order_reference','ORD-'||upper(left(o.order_id::text,8)),
    'order_status',o.order_status,'delivered_at',o.completed_at,
    'pending_points',r.points,'points_state',r.state,'eligible_at',r.eligible_at,
    'credited_transaction_exists',r.transaction_id is not null,
    'unresolved_return',exists(select 1 from public.return_request t where t.order_id=o.order_id and t.status in ('requested','approved','refunded')))
    from public.orders o left join reward_private.marketplace_purchase_reward r using(order_id)
    where left(o.order_id::text,8)='b380529d')
) as status;
