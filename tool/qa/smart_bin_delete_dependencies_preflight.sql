-- Read-only metadata and counts; never executes the delete function.
select jsonb_build_object(
  'delete_function_md5', (select md5(replace(prosrc,E'\r\n',E'\n')) from pg_proc
    where oid=to_regprocedure('public.admin_delete_smart_bin(text,jsonb)')),
  'foreign_keys', (select jsonb_agg(jsonb_build_object(
    'table',c.conrelid::regclass::text,'constraint',c.conname,
    'definition',pg_get_constraintdef(c.oid),'validated',c.convalidated)
    order by c.conrelid::regclass::text,c.conname)
    from pg_constraint c where c.contype='f' and c.confrelid='public.smart_bin'::regclass),
  'target', (select jsonb_build_object('bin_code',b.bin_code,'status',b.status,
    'archived',b.archived_at is not null,
    'disposal_records',(select count(*) from public.disposal_record d where d.bin_code=b.bin_code),
    'qr_sessions',(select count(*) from public.qr_code_session s where s.bin_code=b.bin_code),
    'devices',(select count(*) from smart_bin_private.device d where d.bin_code=b.bin_code),
    'clearance_records',(select count(*) from public.bin_clearance c where c.bin_code=b.bin_code),
    'device_boot_records',(select count(*) from smart_bin_private.door_boot_check d where d.bin_code=b.bin_code),
    'mouse_reward_setup',(select count(*) from smart_bin_private.mouse_cycle_reward_bin m where m.bin_code=b.bin_code),
    'notification_checkpoints',(select count(*) from smart_bin_notification_private.bin_state n where n.bin_code=b.bin_code),
    'clearance_settings',(select count(*) from smart_bin_private.clearance_anytime_bin s where s.bin_code=b.bin_code),
    'intake_settings',(select count(*) from smart_bin_private.intake_bin s where s.bin_code=b.bin_code))
    from public.smart_bin b where b.bin_code='SB-MM-005')
) as delete_preflight;
