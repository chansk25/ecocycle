-- Allow immediate reassignment after the admin confirms the station has stopped.
begin;
set local lock_timeout='8s';
set local statement_timeout='30s';

do $$ begin
  if (select md5(replace(prosrc,E'\r\n',E'\n')) from pg_proc
      where oid=to_regprocedure('public.admin_assign_smart_bin_device(uuid,text,text)')) is distinct from '65340a0264335e96d2c7f59b74a7675f' then
    raise exception 'Unexpected device assignment function. Review before installing.';
  end if;
end $$;

create function public.admin_assign_smart_bin_device(p_device_id uuid,p_from_bin text,p_to_bin text,p_station_stopped boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid; d smart_bin_private.device; intake boolean;
begin
  actor:=smart_bin_private.admin_actor();
  if p_station_stopped is distinct from true then
    raise exception 'Confirm that the station has stopped before moving the device.' using errcode='22023';
  end if;
  if p_device_id is null or p_from_bin is null or p_to_bin is null or p_from_bin=p_to_bin then
    raise exception 'Choose a different destination bin.' using errcode='22023';
  end if;
  -- Serialize against registration, QR creation, telemetry and physical commands.
  -- Short-lived table locks also protect absent destination-device rows. Any
  -- concurrent lock cycle aborts rather than allowing a partially moved station.
  set local lock_timeout='5s';
  lock table smart_bin_private.device in share row exclusive mode;
  lock table public.smart_bin,public.qr_code_session,public.bin_clearance,
    smart_bin_private.station_command,smart_bin_private.clearance_door_command,
    smart_bin_private.door_boot_check,smart_bin_private.intake_bin in share row exclusive mode;
  select * into d from smart_bin_private.device where device_id=p_device_id for update;
  if not found or d.revoked_at is not null or d.bin_code<>p_from_bin then
    raise exception 'The device assignment changed. Refresh before trying again.' using errcode='40001';
  end if;
  if (select count(*) from public.smart_bin where bin_code in(p_from_bin,p_to_bin) and archived_at is null)<>2 then
    raise exception 'Choose two current bins. Archived bins cannot receive a device.' using errcode='55000';
  end if;
  if exists(select 1 from smart_bin_private.device where bin_code=p_to_bin and revoked_at is null) then
    raise exception 'The destination already has a device. Choose another bin.' using errcode='55000';
  end if;
  if exists(select 1 from public.qr_code_session where bin_code in(p_from_bin,p_to_bin) and
    ((session_status='active' and expired_at>clock_timestamp()) or (session_status='used' and closed_at is null))) then
    raise exception 'Finish the active disposal or close its session before moving the device.' using errcode='55000';
  end if;
  if exists(select 1 from public.bin_clearance where bin_code in(p_from_bin,p_to_bin)
    and status not in('completed','cancelled')) then
    raise exception 'Finish or cancel outstanding collections for both bins first.' using errcode='55000';
  end if;
  if exists(select 1 from smart_bin_private.station_command c join public.qr_code_session s using(qr_session_id)
    where s.bin_code in(p_from_bin,p_to_bin) and c.finished_at is null
      and (c.claimed_at is not null or c.expires_at>clock_timestamp()))
    or exists(select 1 from smart_bin_private.clearance_door_command c join public.bin_clearance t using(task_id)
      where t.bin_code in(p_from_bin,p_to_bin) and c.finished_at is null
        and (c.claimed_at is not null or c.expires_at>clock_timestamp()))
    or exists(select 1 from smart_bin_private.door_boot_check where bin_code in(p_from_bin,p_to_bin)
      and guard_until>clock_timestamp()) then
    raise exception 'A door or tray action is unresolved. Check and finish it before moving the device.' using errcode='55000';
  end if;
  select exists(select 1 from smart_bin_private.intake_bin where bin_code=p_from_bin) into intake;
  update smart_bin_private.device set bin_code=p_to_bin,last_seen_at=null,
    telemetry_fill_level=null,telemetry_sampled_at=null,telemetry_distance_cm=null where device_id=p_device_id;
  delete from smart_bin_private.intake_bin where bin_code in(p_from_bin,p_to_bin);
  if intake then insert into smart_bin_private.intake_bin(bin_code) values(p_to_bin); end if;
  -- Preserve readings/timestamps and factual history. No fabricated telemetry.
  update public.smart_bin set status='unavailable' where bin_code in(p_from_bin,p_to_bin);
  perform smart_bin_private.audit_management(actor,'smart_bin.device_assigned','smart_bin',p_to_bin,
    jsonb_build_object('device_id',p_device_id,'bin_code',p_from_bin,'label',d.label,'intake_enabled',intake),
    jsonb_build_object('device_id',p_device_id,'bin_code',p_to_bin,'label',d.label,'intake_enabled',
      exists(select 1 from smart_bin_private.intake_bin where bin_code=p_to_bin)));
  return jsonb_build_object('device_id',p_device_id,'from_bin',p_from_bin,'to_bin',p_to_bin);
end $$;

revoke all on function public.admin_assign_smart_bin_device(uuid,text,text,boolean)
  from public,anon,authenticated,service_role;
grant execute on function public.admin_assign_smart_bin_device(uuid,text,text,boolean)
  to authenticated;
drop function public.admin_assign_smart_bin_device(uuid,text,text);
notify pgrst,'reload schema';
commit;
