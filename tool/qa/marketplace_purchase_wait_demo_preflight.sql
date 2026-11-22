-- Read-only readiness. Does not enable demo access, change dates or release points.
select jsonb_build_object('checks',(select to_jsonb(checks) from (select
 exists(select 1 from pg_proc where oid=to_regprocedure('reward_private.settle_marketplace_purchase(uuid)') and md5(replace(prosrc,E'\r\n',E'\n'))='0bb02ad001ffb48db39803175cfb359f') as expected_settlement,
 exists(select 1 from pg_proc where oid=to_regprocedure('public.get_marketplace_purchase_points(uuid)') and md5(replace(prosrc,E'\r\n',E'\n'))='49c9063daa9b39a22fc9d18ea5501c00') as expected_read_rpc,
 exists(select 1 from pg_proc where oid=to_regprocedure('reward_private.guard_credited_purchase_return()') and md5(replace(prosrc,E'\r\n',E'\n'))='dd6b91bf39f29d32f98ed7660c372289') as credited_returns_guarded,
 to_regclass('smart_bin_demo_private.access') is not null as approved_accounts_present,
 to_regprocedure('private.demo_enabled()') is not null as demo_switch_present,
 to_regclass('public.audit_log') is not null as audit_present,
 (select count(*)=10 from information_schema.columns where table_schema='reward_private' and table_name='marketplace_purchase_reward') as original_receipt_attributes,
 not exists(select 1 from information_schema.columns where table_schema='reward_private' and table_name='marketplace_purchase_reward' and column_name='demo_wait_skipped_at') as new_field_unused,
 to_regprocedure('public.demo_skip_marketplace_purchase_wait(uuid)') is null as new_action_unused,
 to_regprocedure('reward_private.marketplace_purchase_demo_access(uuid)') is null as private_helper_unused,
 exists(select 1 from cron.job where jobname='ecocycle-marketplace-purchase-points' and schedule='* * * * *' and active) as normal_worker_active) checks),

-- Readiness of the owner's demonstrated order; no identifying profile data.
 'demonstrated_purchase',(select to_jsonb(purchase) from (select 'ORD-'||upper(left(o.order_id::text,8)) as order_reference,
 o.order_status, r.state as points_state, r.points,
 o.completed_at is not null as delivered,
 (select enabled from private.app_setting where setting_key='demo_arrival') as demo_switch_on,
 exists(select 1 from smart_bin_demo_private.access a where a.customer_id=o.customer_id and a.enabled) as account_already_approved,
 exists(select 1 from public.order_item i where i.order_id=o.order_id)
   and not exists(select 1 from public.order_item i left join public.marketplace_product p using(product_id)
     where i.order_id=o.order_id and (p.product_id is null or ltrim(p.product_name) not ilike '[DEMO]%')) as demo_products_only,
 exists(select 1 from public.return_request t where t.order_id=o.order_id and t.status in ('requested','approved','refunded')) as unresolved_return
from public.orders o join reward_private.marketplace_purchase_reward r using(order_id)
where left(o.order_id::text,8)='b380529d') purchase)) as preflight;
