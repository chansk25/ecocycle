-- Read-only deployment review. Run only with CLI db query --remote --read-only.
-- Schema metadata and fingerprints only; no credentials, profile identities or
-- raw device/session/ledger rows are returned.
select jsonb_build_object(
  'checked_at',clock_timestamp(),
  'columns',(select jsonb_agg(to_jsonb(x)) from (
    select table_schema,table_name,column_name,data_type,is_nullable,column_default
    from information_schema.columns where
      (table_schema='public' and table_name in ('smart_bin','bin_location','qr_code_session','disposal_record','audit_log'))
      or (table_schema='smart_bin_private' and table_name='device')
    order by table_schema,table_name,ordinal_position
  ) x),
  'constraints',(select jsonb_agg(to_jsonb(x)) from (
    select c.conrelid::regclass::text as relation,c.conname,c.contype,pg_get_constraintdef(c.oid) as definition
    from pg_constraint c where c.conrelid in (
      to_regclass('public.smart_bin'),to_regclass('public.bin_location'),
      to_regclass('public.qr_code_session'),to_regclass('public.disposal_record'),to_regclass('smart_bin_private.device'))
      or c.confrelid in (to_regclass('public.smart_bin'),to_regclass('public.bin_location'))
    order by c.conrelid::regclass::text,c.conname
  ) x),
  'custom_triggers',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
    select t.tgrelid::regclass::text as relation,t.tgname,t.tgenabled,
      t.tgfoid::regprocedure::text as function,md5(p.prosrc) as source_md5
    from pg_trigger t join pg_proc p on p.oid=t.tgfoid where not t.tgisinternal and t.tgrelid in (
      to_regclass('public.smart_bin'),to_regclass('public.bin_location'),
      to_regclass('public.qr_code_session'),to_regclass('public.disposal_record'),to_regclass('smart_bin_private.device'))
    order by relation,t.tgname
  ) x),
  'bin_consumers',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
    select n.nspname as schema,p.oid::regprocedure::text as signature,
      md5(p.prosrc) as source_md5,
      md5(regexp_replace(p.prosrc,'\s+','','g')) as compact_source_md5,
      p.prosecdef as security_definer,coalesce('search_path=""'=any(p.proconfig),false) as empty_search_path
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where
      n.nspname not in ('pg_catalog','information_schema') and n.nspname not like 'pg_toast%'
      and (n.nspname='smart_bin_private' or p.prosrc ~ '\m(bin_id|bin_location|operating_status)\M'
        or p.proname in ('current_app_role','create_smart_bin_qr_session','provision_smart_bin_device'))
    order by n.nspname,p.oid::regprocedure::text
  ) x),
  'publication',(select coalesce(jsonb_agg(tablename order by tablename),'[]'::jsonb)
    from pg_publication_tables where pubname='supabase_realtime' and schemaname='public'
      and tablename in ('bin_location','smart_bin','qr_code_session','disposal_record')),
  'unrelated_functions_fingerprint',(select md5(string_agg(
    p.oid::regprocedure::text||coalesce(p.prosrc,'')||coalesce(p.proacl::text,''),'|' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private')
      and p.proname not in ('create_smart_bin_qr_session','provision_smart_bin_device','smart_bin_device_telemetry',
        'verify_smart_bin_qr_session','abort_smart_bin_session','record_smart_bin_disposal','admin_save_smart_bin','admin_save_smart_bin_location'))
) as preflight;
