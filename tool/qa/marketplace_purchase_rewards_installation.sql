-- Read-only initial deployment checks; do not use as a permanent rate assertion.
select
 (select count(*)=1 from public.reward_rule where rule_key='marketplace_purchase' and source_type='marketplace_order' and item_category='purchase' and is_active and deleted_at is null and base_points=1) as initial_rule_active_at_one_point,
 (select count(*) from reward_private.marketplace_purchase_reward) as captured_purchases,
 (select bool_and(active) from cron.job where jobname='ecocycle-marketplace-purchase-points') as job_active,
 (select bool_and(has_function_privilege(username,'reward_private.monitor_marketplace_purchases()','execute')) from cron.job where jobname='ecocycle-marketplace-purchase-points') as job_executor_authorized,
 (select d.status from cron.job_run_details d join cron.job j using(jobid) where j.jobname='ecocycle-marketplace-purchase-points' order by d.runid desc limit 1) as latest_job_status;
