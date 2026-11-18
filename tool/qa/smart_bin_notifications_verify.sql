-- Metadata and fingerprints only. Never emits a notification or runs a monitor.
begin;
set transaction read only;
do $$
declare job jsonb:='null'::jsonb; state jsonb:='null'::jsonb;
begin
  if to_regclass('cron.job') is not null then
    execute 'select coalesce(jsonb_agg(jsonb_build_object(''jobname'',jobname,''schedule'',schedule,''command'',command,''active'',active)),''[]'') from cron.job where jobname=''ecocycle-smart-bin-notifications''' into job;
  end if;
  if to_regclass('smart_bin_notification_private.runtime') is not null then
    execute 'select jsonb_build_object(''started_at'',started_at,''last_run_at'',last_run_at) from smart_bin_notification_private.runtime where singleton' into state;
  end if;
  perform set_config('ecocycle.notification.verify_job',job::text,true);
  perform set_config('ecocycle.notification.verify_runtime',state::text,true);
end $$;
select jsonb_build_object(
  'read_only',current_setting('transaction_read_only'),
  'notification_columns',(select jsonb_agg(jsonb_build_object('name',column_name,'type',data_type,'nullable',is_nullable) order by ordinal_position)
    from information_schema.columns where table_schema='public' and table_name='notification'),
  'notification_constraints',(select jsonb_object_agg(c.conname,pg_get_constraintdef(c.oid)) from pg_constraint c
    where c.conrelid in ('public.notification'::regclass,'public.notification_setting'::regclass)),
  'email_trigger',(select pg_get_triggerdef(oid) from pg_trigger where tgrelid='public.notification'::regclass and tgname='queue_notification_email'),
  'cron_supported',to_regprocedure('cron.schedule(text,text,text)') is not null,
  'monitor_job',current_setting('ecocycle.notification.verify_job')::jsonb,
  'runtime',current_setting('ecocycle.notification.verify_runtime')::jsonb,
  'new_settings',(select coalesce(jsonb_agg(jsonb_build_object('key',event_key,'category',category,'audience',audience,'enabled',enabled) order by event_key),'[]') from public.notification_setting where left(event_key,3) in ('sb_','rw_')),
  'new_functions',(select coalesce(jsonb_agg(jsonb_build_object('signature',p.oid::regprocedure::text,'body_md5',md5(replace(p.prosrc,E'\r\n',E'\n')),
    'security_definer',p.prosecdef,'config',p.proconfig,'anon_execute',has_function_privilege('anon',p.oid,'EXECUTE'),
    'authenticated_execute',has_function_privilege('authenticated',p.oid,'EXECUTE'),'service_execute',has_function_privilege('service_role',p.oid,'EXECUTE')) order by p.proname),'[]')
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='smart_bin_notification_private' or (n.nspname='public' and p.proname='sync_smart_bin_notifications')),
  'fingerprints',jsonb_build_object(
    'old_notifications',(select md5(coalesce(jsonb_agg(to_jsonb(n)-'related_code' order by notification_id)::text,'[]')) from public.notification n),
    'old_settings',(select md5(coalesce(jsonb_agg(to_jsonb(s) order by event_key)::text,'[]')) from public.notification_setting s where left(event_key,3) not in ('sb_','rw_')),
    'announcements',(select md5(coalesce(jsonb_agg(to_jsonb(a) order by announcement_id)::text,'[]')) from public.announcement a),
    'email_queue',(select md5(coalesce(jsonb_agg(to_jsonb(e) order by delivery_id)::text,'[]')) from public.notification_email_delivery e),
    'wallets',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by reward_account_id)::text,'[]')) from public.reward_account r),
    'ledger',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by reward_transaction_id)::text,'[]')) from public.reward_transaction r),
    'rules',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by rule_id)::text,'[]')) from public.reward_rule r),
    'offers',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by offer_id)::text,'[]')) from public.reward_offer r),
    'redemptions',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by redemption_id)::text,'[]')) from public.reward_redemption r),
    'bins',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by bin_code)::text,'[]')) from public.smart_bin r),
    'devices',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by device_id)::text,'[]')) from smart_bin_private.device r),
    'qr_sessions',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by qr_session_id)::text,'[]')) from public.qr_code_session r),
    'disposals',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by disposal_id)::text,'[]')) from public.disposal_record r),
    'audit',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by audit_id)::text,'[]')) from public.audit_log r),
    'old_functions',(select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,'')||coalesce(p.proconfig::text,'')||p.prosecdef::text,'|' order by p.oid::regprocedure::text))
      from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private','smart_bin_demo_private') and p.proname<>'sync_smart_bin_notifications')
  )
) as smart_bin_notification_verification;
rollback;
