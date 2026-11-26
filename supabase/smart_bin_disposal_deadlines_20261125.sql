-- Enforce the existing disposal deadlines and provide an audited handover for
-- expired commands with an unknown result. Installation updates no business rows.
begin;
set local lock_timeout='8s';
set local statement_timeout='30s';

do $$ begin
  if (select md5(replace(prosrc,E'\r\n',E'\n')) from pg_proc
      where oid=to_regprocedure('smart_bin_private.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text)')) is distinct from 'a76edf2f18aac6fc7dff202a14171cc8' then
    raise exception 'Unexpected version of smart_bin_private.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text). Review before installing.';
  end if;
  if (select md5(replace(prosrc,E'\r\n',E'\n')) from pg_proc
      where oid=to_regprocedure('smart_bin_private.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text,boolean)')) is distinct from 'f7180dcc32db8b37824e252fcfe5c643' then
    raise exception 'Unexpected version of smart_bin_private.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text,boolean). Review before installing.';
  end if;
  if (select md5(replace(prosrc,E'\r\n',E'\n')) from pg_proc
      where oid=to_regprocedure('public.admin_assign_smart_bin_device(uuid,text,text,boolean)')) is distinct from 'c42cd68bc3fc7a21b34d420a2e8388d6' then
    raise exception 'Unexpected version of public.admin_assign_smart_bin_device(uuid,text,text,boolean). Review before installing.';
  end if;
end $$;


create or replace function smart_bin_private.smart_bin_station_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_command_id uuid,p_success boolean,p_photo_base64 text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a jsonb; s public.qr_code_session; job smart_bin_private.station_command; jpg bytea; stamp timestamptz;
begin
  a := smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id
    and bin_code=a->>'bin_code' and verified_device_id=p_device_id and not is_demo and session_status='used' for update;
  if not found then return jsonb_build_object('ok',false,'code','unverified_session'); end if;
  select * into job from smart_bin_private.station_command where command_id=p_command_id and qr_session_id=s.qr_session_id;
  if not found or job.claimed_at is null then return jsonb_build_object('ok',false,'code','unclaimed_command'); end if;
  if p_success is null or (p_photo_base64 is not null) <> (p_success and job.kind='capture') then
    return jsonb_build_object('ok',false,'code','invalid_result');
  end if;
  if p_photo_base64 is not null then
    if octet_length(p_photo_base64) not between 8 and 349528 then return jsonb_build_object('ok',false,'code','invalid_photo'); end if;
    begin jpg := decode(p_photo_base64,'base64');
    exception when data_exception then return jsonb_build_object('ok',false,'code','invalid_photo'); end;
    if octet_length(jpg) not between 4 and 262144 or substring(jpg from 1 for 3)<>decode('ffd8ff','hex')
      or substring(jpg from octet_length(jpg)-1 for 2)<>decode('ffd9','hex') then
      return jsonb_build_object('ok',false,'code','invalid_photo');
    end if;
  end if;
  if job.succeeded is not null then
    if job.succeeded is distinct from p_success or job.photo is distinct from jpg then
      return jsonb_build_object('ok',false,'code','result_conflict');
    end if;
    return jsonb_build_object('ok',true,'replayed',true);
  end if;
  stamp := clock_timestamp();
  if s.closed_at is not null or s.evidence_deadline<=stamp or job.expires_at<=stamp then
    return jsonb_build_object('ok',false,'code','session_closed');
  end if;
  update smart_bin_private.station_command set succeeded=p_success,photo=jpg,finished_at=stamp where command_id=job.command_id;
  if job.kind='open_tray' then
    -- An actuator acknowledgement (or uncertain failure) ends this attempt.
    -- It is not evidence of a fallen item and never creates a disposal or points.
    update public.qr_code_session set closed_at=stamp,
      failure_reason=case when not p_success then 'tray_command_failed' end where qr_session_id=s.qr_session_id;
  end if;
  return jsonb_build_object('ok',true,'replayed',false);
end $$;

create or replace function smart_bin_private.smart_bin_mouse_drop_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_command_id uuid,p_capture_id uuid,p_outcome text,p_photo_base64 text default null,p_cycle_confirmed boolean default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare authz jsonb; cust uuid; s public.qr_code_session; tray smart_bin_private.station_command;
  cap smart_bin_private.station_command; d public.disposal_record; prior smart_bin_private.ai_recognition;
  jpg bytea; reason text; stamp timestamptz; rate_at timestamptz; basis text;
begin
  -- The score, customer, bin and reward rule are derived from device-bound records.
  if p_outcome is null or p_outcome not in ('empty','occupied','uncertain')
    or (p_cycle_confirmed is false and (p_outcome<>'uncertain' or p_photo_base64 is not null))
    or p_command_id is null or p_capture_id is null or (p_outcome<>'uncertain' and p_photo_base64 is null) then
    return jsonb_build_object('ok',false,'code','invalid_result');
  end if;
  if p_photo_base64 is not null then
    if octet_length(p_photo_base64) not between 8 and 349528 then return jsonb_build_object('ok',false,'code','invalid_photo'); end if;
    begin jpg:=decode(p_photo_base64,'base64');
    exception when data_exception then return jsonb_build_object('ok',false,'code','invalid_photo'); end;
    if octet_length(jpg) not between 4 and 262144 or substring(jpg from 1 for 3)<>decode('ffd8ff','hex')
       or substring(jpg from octet_length(jpg)-1 for 2)<>decode('ffd9','hex') then
      return jsonb_build_object('ok',false,'code','invalid_photo');
    end if;
  end if;

  -- Follow both existing lock orders: reward global -> profile -> customer,
  -- and the bin's authentication path device -> profile -> customer -> session.
  perform pg_advisory_xact_lock(735031);
  authz:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (authz->>'ok')::boolean then return authz; end if;
  select customer_id into cust from public.qr_code_session where qr_session_id=p_qr_session_id
    and not is_demo and bin_code=authz->>'bin_code' and verified_device_id=p_device_id
    and session_status='used' and declared_category='computer_mouse';
  if not found then return jsonb_build_object('ok',false,'code','unverified_session'); end if;
  perform 1 from public.profiles p join public.customer c on c.user_id=p.id where c.customer_id=cust for update of p;
  perform 1 from public.customer where customer_id=cust for update;
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id for update;
  select * into tray from smart_bin_private.station_command where qr_session_id=s.qr_session_id
    and command_id=p_command_id and kind='open_tray' and claimed_at is not null;
  if not found then return jsonb_build_object('ok',false,'code','unclaimed_command'); end if;
  select * into cap from smart_bin_private.station_command where qr_session_id=s.qr_session_id and kind='capture'
    order by created_at desc,command_id desc limit 1;
  if cap.command_id is distinct from p_capture_id or cap.succeeded is not true or cap.finished_at>tray.created_at
      or smart_bin_private.tray_recognition_stage(s.declared_category,cap.recognition) is distinct from 'item_matched' then
    return jsonb_build_object('ok',false,'code','invalid_result');
  end if;

  select * into d from public.disposal_record where qr_session_id=s.qr_session_id;
  if found then
    select * into prior from smart_bin_private.ai_recognition where disposal_id=d.disposal_id;
    if not found or d.recorded_by_device_id<>p_device_id or d.device_event_id<>tray.command_id
        or prior.cycle_confirmed is distinct from p_cycle_confirmed or prior.capture_command_id<>p_capture_id or prior.after_outcome<>p_outcome or prior.after_photo is distinct from jpg then
      return jsonb_build_object('ok',false,'code','result_conflict');
    end if;
    return smart_bin_private.station_snapshot(s,false)||jsonb_build_object('replayed',true);
  end if;
  -- Existing receipts can replay above. A new outcome needs timely evidence.
  stamp:=clock_timestamp();
  if tray.succeeded is not null or s.closed_at is not null
      or s.evidence_deadline<=stamp or tray.expires_at<=stamp then
    return jsonb_build_object('ok',false,'code','session_closed');
  end if;
  if exists(select 1 from public.disposal_record where recorded_by_device_id=p_device_id and device_event_id=p_command_id) then
    return jsonb_build_object('ok',false,'code','result_conflict');
  end if;
  -- Use the original authorized movement time for the reward rate.
  rate_at:=least(tray.claimed_at,transaction_timestamp());
  if p_cycle_confirmed is true and exists(select 1 from smart_bin_private.mouse_cycle_reward_bin
      where bin_code=s.bin_code and enabled and enabled_since<=tray.claimed_at) then
    basis:='demo_cycle';
  elsif p_outcome='empty' and jpg is distinct from cap.photo and p_cycle_confirmed is not false then
    basis:='tray_empty';
  end if;
  reason:=case when basis is null and p_outcome='occupied' then 'object_present'
    when basis is null then 'tray_uncertain' when not reward_private.eligible(cust) then 'account_unavailable' end;
  insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,
      disposed_at,recorded_by_device_id,device_event_id)
    values(cust,s.bin_code,s.qr_session_id,'computer_mouse','pending',tray.claimed_at,p_device_id,tray.command_id)
    returning * into d;
  if reason is null then
    if not smart_bin_private.credit_mouse_hundred(d,rate_at) then reason:='reward_unavailable'; end if;
  end if;
  if reason is null then
    update public.disposal_record set disposal_status='accepted',verified_at=stamp where disposal_id=d.disposal_id;
  end if;
  insert into smart_bin_private.ai_recognition(disposal_id,detected_item,confidence_score,recognition_status,
    pending_reason,recognized_at,capture_command_id,after_outcome,after_photo,cycle_confirmed,credited_basis)
    values(d.disposal_id,'computer_mouse',round(100*(cap.recognition->>'confidence')::numeric,2),
      case when reason is null then 'accepted' else 'manual_review' end,reason,stamp,cap.command_id,p_outcome,jpg,p_cycle_confirmed,case when reason is null then basis end);
  update smart_bin_private.station_command set succeeded=coalesce(p_cycle_confirmed,jpg is not null),finished_at=stamp where command_id=tray.command_id;
  update public.qr_code_session set closed_at=stamp,failure_reason=null where qr_session_id=s.qr_session_id;
  return smart_bin_private.station_snapshot(s,false)||jsonb_build_object('replayed',false);
end $$;

create function public.admin_assign_smart_bin_device(p_device_id uuid,p_from_bin text,p_to_bin text,p_station_stopped boolean,p_hardware_checked boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid; d smart_bin_private.device; intake boolean; timed_out_commands uuid[];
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
    ((session_status='active' and expired_at>clock_timestamp()) or (session_status='used' and closed_at is null and evidence_deadline>clock_timestamp()))) then
    raise exception 'Finish the active disposal or close its session before moving the device.' using errcode='55000';
  end if;
  if exists(select 1 from public.bin_clearance where bin_code in(p_from_bin,p_to_bin)
    and status not in('completed','cancelled')) then
    raise exception 'Finish or cancel outstanding collections for both bins first.' using errcode='55000';
  end if;
  if exists(select 1 from smart_bin_private.station_command c join public.qr_code_session s using(qr_session_id)
    where s.bin_code in(p_from_bin,p_to_bin) and c.finished_at is null
      and c.expires_at>clock_timestamp())
    or exists(select 1 from smart_bin_private.clearance_door_command c join public.bin_clearance t using(task_id)
      where t.bin_code in(p_from_bin,p_to_bin) and c.finished_at is null
        and (c.claimed_at is not null or c.expires_at>clock_timestamp()))
    or exists(select 1 from smart_bin_private.door_boot_check where bin_code in(p_from_bin,p_to_bin)
      and guard_until>clock_timestamp()) then
    raise exception 'A door or tray action is unresolved. Check and finish it before moving the device.' using errcode='55000';
  end if;
  -- Expiry closes the software action. It does not prove a door position.
  select array_agg(c.command_id order by c.command_id) into timed_out_commands
    from smart_bin_private.station_command c join public.qr_code_session s using(qr_session_id)
    where s.bin_code in(p_from_bin,p_to_bin) and c.finished_at is null
      and c.claimed_at is not null and c.expires_at<=clock_timestamp();
  if timed_out_commands is not null and p_hardware_checked is distinct from true then
    raise exception 'A disposal action timed out. Check that the doors are closed and the tray is empty before moving the device.' using errcode='55000';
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
      exists(select 1 from smart_bin_private.intake_bin where bin_code=p_to_bin),
      'inspected_timeout_commands',coalesce(to_jsonb(timed_out_commands),'[]'::jsonb)));
  return jsonb_build_object('device_id',p_device_id,'from_bin',p_from_bin,'to_bin',p_to_bin);
end $$;


revoke all on function public.admin_assign_smart_bin_device(uuid,text,text,boolean,boolean)
  from public,anon,authenticated,service_role;
grant execute on function public.admin_assign_smart_bin_device(uuid,text,text,boolean,boolean)
  to authenticated;

-- Older clients can still transfer idle hardware. They cannot confirm inspection.
create or replace function public.admin_assign_smart_bin_device(
  p_device_id uuid,p_from_bin text,p_to_bin text,p_station_stopped boolean
) returns jsonb language sql set search_path='' as $$
  select public.admin_assign_smart_bin_device(p_device_id,p_from_bin,p_to_bin,p_station_stopped,false)
$$;

notify pgrst,'reload schema';
commit;
