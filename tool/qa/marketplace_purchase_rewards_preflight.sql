-- Read-only install readiness. No historic orders are enrolled.
select exists(select 1 from pg_proc where oid=to_regprocedure('public.customer_request_return(uuid,text,text)') and md5(replace(prosrc,E'\r\n',E'\n'))='5eca5eb4c3efda8c121774b4d96a5303') as expected_seven_day_return_policy,
 to_regprocedure('cron.schedule(text,text,text)') is not null as scheduler_present,
 to_regprocedure('reward_private.apply_movement()') is not null as ledger_present,
 to_regprocedure('smart_bin_notification_private.reward_event()') is not null as reward_notifications_present,
 to_regclass('reward_private.marketplace_purchase_reward') is null as receipt_name_unused,
 to_regprocedure('public.get_marketplace_purchase_points(uuid)') is null as rpc_name_unused,
 not exists(select 1 from public.reward_rule where rule_key='marketplace_purchase' or (source_type='marketplace_order' and item_category='purchase')) as program_name_unused,
 exists(select 1 from public.profiles where role='admin' and status='active' and deleted_at is null) as active_admin_present,
 not exists(select 1 from cron.job where jobname='ecocycle-marketplace-purchase-points') as job_name_unused;
