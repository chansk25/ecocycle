-- Read-only deployment verification; never reads SMTP keys or Vault values.
select jsonb_build_object(
  'owner', (select jsonb_build_object('email',p.email,'role',p.role,'status',p.status,
    'admin_role',a.admin_role,'permission_level',a.permission_level)
    from public.admin a join public.profiles p on p.id=a.user_id where a.admin_role='owner'),
  'wipe_fields', (select count(*) from information_schema.columns
    where table_schema='public' and table_name='data_wipe_consent'
      and column_name in ('wipe_started_at','wipe_started_by','wipe_completed_at','wipe_note')),
  'notification_delivery_table', to_regclass('public.notification_email_delivery') is not null,
  'email_delivery_totals', (select coalesce(jsonb_object_agg(delivery_status,total),'{}')
    from (select delivery_status,count(*) total from public.notification_email_delivery group by delivery_status) s),
  'email_schedule', (select jsonb_build_object('active',active,'schedule',schedule)
    from cron.job where jobname='ecocycle-business-email'),
  'owner_test', (select jsonb_build_object('delivery_status',d.delivery_status,
    'attempt_count',d.attempt_count,'sent_at',d.sent_at,'last_error',d.last_error)
    from public.notification_email_delivery d join public.notification n using(notification_id)
    where n.event_key='email_test' order by d.created_at desc limit 1),
  'resale_index', exists(select 1 from pg_indexes where indexname='order_item_active_inventory_idx')
) as deployment;
