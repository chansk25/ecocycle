-- Read-only demo status. Does not release points or change delivery dates.
select jsonb_build_object(
 'demo_releases',(select count(*) from reward_private.marketplace_purchase_reward where demo_wait_skipped_at is not null),
 'demo_audit_events',(select count(*) from public.audit_log where action='marketplace.purchase_wait_skipped'),
 'purchase',(select jsonb_build_object(
   'order_reference','ORD-'||upper(left(o.order_id::text,8)),
   'order_status',o.order_status,'points_state',r.state,'points',r.points,
   'delivered_at',o.completed_at,'eligible_at',r.eligible_at,
   'demo_wait_skipped_at',r.demo_wait_skipped_at,'transaction_id',r.transaction_id)
   from public.orders o join reward_private.marketplace_purchase_reward r using(order_id)
   where left(o.order_id::text,8)='b380529d')
) as demo_status;
