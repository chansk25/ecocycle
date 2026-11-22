-- Read only: prerequisites and existing extension names, no user data or secrets.
select
  to_regprocedure('public.current_app_role()') is not null as role_guard,
  to_regprocedure('private.check_report_period(date,date)') is not null as period_guard,
  to_regclass('public.smart_bin') is not null as smart_bins,
  to_regclass('smart_bin_private.device') is not null as private_devices,
  to_regclass('public.qr_code_session') is not null as qr_activity,
  to_regclass('public.disposal_record') is not null as disposals,
  to_regclass('public.reward_account') is not null as wallets,
  to_regclass('public.reward_transaction') is not null as ledger,
  to_regclass('public.reward_offer') is not null as offers,
  to_regclass('public.reward_redemption') is not null as vouchers,
  (select count(*)=2 from information_schema.columns where table_schema='public'
    and table_name in ('disposal_record','qr_code_session') and column_name='is_demo') as demo_origin,
  (select count(*)=1 from information_schema.columns where table_schema='public'
    and table_name='smart_bin' and column_name='archived_at') as bin_archive,
  to_regprocedure('public.admin_smart_bin_report_summary(date,date)') is not null as summary_already_installed,
  to_regprocedure('public.admin_smart_bin_report_rows(text,date,date,text)') is not null as export_already_installed;
