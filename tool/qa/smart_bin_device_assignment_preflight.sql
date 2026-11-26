-- Read only. No device secrets, tokens or hashes are returned.
select jsonb_build_object(
  'functions', (select jsonb_agg(jsonb_build_object('signature',p.oid::regprocedure::text,
    'body_md5',md5(replace(prosrc,E'\r\n',E'\n')),'acl',p.proacl::text))
    from pg_proc p where p.oid in (
      to_regprocedure('smart_bin_private.authenticate_device(uuid,text)'),
      to_regprocedure('smart_bin_private.admin_actor()'),
      to_regprocedure('smart_bin_private.audit_management(uuid,text,text,text,jsonb,jsonb)'))),
  'prerequisites', (select jsonb_object_agg(t,to_regclass(t) is not null) from unnest(array[
    'public.smart_bin','public.qr_code_session','public.bin_clearance','smart_bin_private.device',
    'smart_bin_private.station_command','smart_bin_private.clearance_door_command',
    'smart_bin_private.door_boot_check','smart_bin_private.intake_bin']) t),
  'existing_endpoints',jsonb_build_array(to_regprocedure('public.admin_smart_bin_device(text,text,integer)')::text,
    to_regprocedure('public.admin_assign_smart_bin_device(uuid,text,text)')::text),
  'device_bin_unique', (select indexdef from pg_indexes where schemaname='smart_bin_private' and indexname='sb_one_device_per_bin'),
  'devices', (select jsonb_agg(jsonb_build_object('bin_code',d.bin_code,'location_name',b.location_name,
    'label',d.label,'revoked',d.revoked_at is not null,'last_seen_at',d.last_seen_at,
    'intake_enabled',exists(select 1 from smart_bin_private.intake_bin i where i.bin_code=d.bin_code)))
    from smart_bin_private.device d join public.smart_bin b using(bin_code) where d.revoked_at is null)
) as assignment_preflight;
