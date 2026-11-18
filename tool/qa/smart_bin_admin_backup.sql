-- Read-only PUBLIC DIRECTORY recovery snapshot, not a full-project backup.
-- No device/session/disposal rows, credentials, hashes or customer identifiers.
-- Save the result outside Git. Counts describe data not included in this export.
select jsonb_build_object(
  'format','ecocycle-public-bin-directory-v1',
  'captured_at',clock_timestamp(),
  'data',jsonb_build_object(
    'public.bin_location',(select coalesce(jsonb_agg(to_jsonb(r) order by r.location_id),'[]'::jsonb) from public.bin_location r),
    'public.smart_bin',(select coalesce(jsonb_agg(to_jsonb(r) order by r.bin_id),'[]'::jsonb) from public.smart_bin r)),
  'excluded_table_counts',jsonb_build_object(
    'qr_sessions',(select count(*) from public.qr_code_session),
    'disposals',(select count(*) from public.disposal_record),
    'devices',(select count(*) from smart_bin_private.device)),
  'columns',(select jsonb_agg(to_jsonb(x)) from (
    select n.nspname,c.relname,a.attname,a.attnum,format_type(a.atttypid,a.atttypmod) as type,
      a.attnotnull,pg_get_expr(d.adbin,d.adrelid) as default_expression
    from pg_attribute a join pg_class c on c.oid=a.attrelid join pg_namespace n on n.oid=c.relnamespace
      left join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum
    where a.attnum>0 and not a.attisdropped and c.oid in ('public.bin_location'::regclass,'public.smart_bin'::regclass,
      'public.qr_code_session'::regclass,'public.disposal_record'::regclass,'smart_bin_private.device'::regclass)
    order by n.nspname,c.relname,a.attnum
  ) x),
  'constraints',(select jsonb_agg(to_jsonb(x)) from (
    select c.conrelid::regclass::text as relation,c.conname,pg_get_constraintdef(c.oid) as definition
    from pg_constraint c where c.conrelid in ('public.bin_location'::regclass,'public.smart_bin'::regclass,
      'public.qr_code_session'::regclass,'public.disposal_record'::regclass,'smart_bin_private.device'::regclass)
    order by relation,c.conname
  ) x),
  'indexes',(select jsonb_agg(to_jsonb(x)) from (
    select i.indrelid::regclass::text as relation,pg_get_indexdef(i.indexrelid) as definition
    from pg_index i where i.indrelid in ('public.bin_location'::regclass,'public.smart_bin'::regclass,
      'public.qr_code_session'::regclass,'public.disposal_record'::regclass,'smart_bin_private.device'::regclass)
    order by relation,i.indexrelid::regclass::text
  ) x),
  'table_access',(select jsonb_agg(to_jsonb(x)) from (
    select c.oid::regclass::text as relation,c.relrowsecurity,c.relforcerowsecurity,
      c.relacl,pg_get_userbyid(c.relowner) as owner
    from pg_class c where c.oid in ('public.bin_location'::regclass,'public.smart_bin'::regclass,
      'public.qr_code_session'::regclass,'public.disposal_record'::regclass,'smart_bin_private.device'::regclass)
    order by relation
  ) x),
  'policies',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
    select * from pg_policies where schemaname='public' and tablename in ('bin_location','smart_bin','qr_code_session','disposal_record')
      or schemaname='smart_bin_private' and tablename='device' order by schemaname,tablename,policyname
  ) x),
  'functions',(select jsonb_agg(to_jsonb(x)) from (
    select p.oid::regprocedure::text as signature,md5(p.prosrc) as source_md5,p.proacl,
      pg_get_userbyid(p.proowner) as owner
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='smart_bin_private' or n.nspname='public' and p.proname in
      ('create_smart_bin_qr_session','cancel_smart_bin_qr_session','provision_smart_bin_device','revoke_smart_bin_device',
       'smart_bin_device_heartbeat','smart_bin_device_telemetry','verify_smart_bin_qr_session','abort_smart_bin_session',
       'record_smart_bin_disposal','expire_smart_bin_sessions')
    order by signature
  ) x),
  'publication',(select jsonb_agg(to_jsonb(x)) from (
    select * from pg_publication_tables where pubname='supabase_realtime' and schemaname='public'
      and tablename in ('bin_location','smart_bin','qr_code_session','disposal_record') order by tablename
  ) x)
) as rollback_snapshot;
