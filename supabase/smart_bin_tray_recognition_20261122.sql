-- Apply after smart_bin_qr_declared_category_20261122.sql.
begin;

alter table smart_bin_private.station_command add column recognition jsonb;
drop index smart_bin_private.sb_station_one_photo;

-- The prediction and JPEG belong to the same one-shot capture. NULL is valid
-- for historical photos and stations which have not yet installed the model.
create function smart_bin_private.valid_tray_recognition(r jsonb)
returns boolean language sql immutable strict set search_path='' as $$
  select case when jsonb_typeof(r)='object' then
    r ?& array['model_version','label','confidence']
    and (r - array['model_version','label','confidence']) = '{}'::jsonb
    and r->>'model_version' = 'bin_item_v2'
    and r->>'label' in ('computer_mouse','phone_charger','unknown')
    and case when jsonb_typeof(r->'confidence')='number' then
      (r->>'confidence')::numeric between 0 and 1 else false end
  else false end is true;
$$;
alter table smart_bin_private.station_command add constraint sb_station_capture_recognition
  check (recognition is null or (photo is not null and smart_bin_private.valid_tray_recognition(recognition)));

-- The station also rejects ambiguous and out-of-distribution photos. The
-- server enforces the approved model and its confidence floors independently.
create function smart_bin_private.tray_recognition_stage(declared text, r jsonb)
returns text language sql immutable set search_path='' as $$
  select case
    when declared is null then 'category_missing'
    when r is null or r->>'model_version' <> 'bin_item_v2' or r->>'label' = 'unknown'
      or (r->>'confidence')::numeric < case r->>'label'
        when 'computer_mouse' then 0.85 when 'phone_charger' then 0.80 else 2 end
      then 'item_uncertain'
    when r->>'label' = declared then 'item_matched'
    else 'item_mismatch' end;
$$;
revoke all on function smart_bin_private.valid_tray_recognition(jsonb),
  smart_bin_private.tray_recognition_stage(text,jsonb) from public,anon,authenticated,service_role;


create or replace function smart_bin_private.station_snapshot(s public.qr_code_session, include_photo boolean)
returns jsonb language plpgsql set search_path='' as $$
declare cap smart_bin_private.station_command; tray smart_bin_private.station_command;
  stage text; stamp timestamptz := clock_timestamp();
begin
  select * into cap from smart_bin_private.station_command
    where qr_session_id=s.qr_session_id and kind='capture' order by created_at desc, command_id desc limit 1;
  select * into tray from smart_bin_private.station_command
    where qr_session_id=s.qr_session_id and kind='open_tray';
  stage := case
    when tray.succeeded is true then 'tray_opened'
    when tray.succeeded is false or tray.expires_at<=stamp then 'tray_failed'
    when s.closed_at is not null or s.evidence_deadline<=stamp then 'expired'
    when s.declared_category is null then 'category_missing'
    when tray.claimed_at is not null then 'tray_opening'
    when tray.command_id is not null then 'tray_requested'
    when cap.succeeded is true then smart_bin_private.tray_recognition_stage(s.declared_category,cap.recognition)
    when cap.succeeded is false or cap.expires_at<=stamp then 'capture_failed'
    when cap.claimed_at is not null then 'capturing'
    when cap.command_id is not null then 'capture_requested'
    else 'ready' end;
  return jsonb_build_object('ok',true,'stage',stage,'capture_id',cap.command_id,
    'detected_item',cap.recognition->>'label','photo_base64',
    case when include_photo and cap.photo is not null then replace(encode(cap.photo,'base64'),chr(10),'') end);
end $$;

create or replace function public.smart_bin_station_request(p_qr_session_id uuid,p_kind text,p_request_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.qr_code_session; customer_key uuid; old smart_bin_private.station_command;
  view_state jsonb; stage text; stamp timestamptz;
begin
  if p_kind is null or p_kind not in ('capture','open_tray') or p_request_id is null then
    return jsonb_build_object('ok',false,'code','invalid_request');
  end if;
  select customer_id into customer_key from public.customer where user_id=auth.uid();
  perform smart_bin_private.lock_customer(customer_key);
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id
    and customer_id=customer_key and not is_demo and session_status='used' and verified_device_id is not null for update;
  if not found then return jsonb_build_object('ok',false,'code','session_unavailable'); end if;
  view_state := smart_bin_private.station_snapshot(s,false);
  stage := view_state->>'stage';
  select * into old from smart_bin_private.station_command where command_id=p_request_id;
  if found then
    if old.qr_session_id<>s.qr_session_id or old.kind<>p_kind then
      return jsonb_build_object('ok',false,'code','request_conflict');
    end if;
    return smart_bin_private.station_snapshot(s,true);
  end if;
  if (p_kind='capture' and stage not in ('ready','capture_failed','item_uncertain','item_mismatch')) or
     (p_kind='open_tray' and stage<>'item_matched') then
    return jsonb_build_object('ok',false,'code','invalid_stage','stage',stage);
  end if;
  stamp := clock_timestamp();
  if s.closed_at is not null or s.evidence_deadline<=stamp then
    return jsonb_build_object('ok',false,'code','session_closed');
  end if;
  insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at)
    values(p_request_id,s.qr_session_id,p_kind,stamp,least(stamp+interval '45 seconds',s.evidence_deadline))
    on conflict do nothing;
  if not found then return jsonb_build_object('ok',false,'code','request_conflict'); end if;
  return smart_bin_private.station_snapshot(s,true);
end $$;

create or replace function public.smart_bin_station_claim(p_device_id uuid,p_device_secret text,p_qr_session_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a jsonb; s public.qr_code_session; job smart_bin_private.station_command; cap smart_bin_private.station_command; stamp timestamptz;
begin
  a := smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  -- Device -> bin -> session is the existing verify/record lock order.
  perform 1 from public.smart_bin where bin_code=a->>'bin_code' for update;
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id
    and bin_code=a->>'bin_code' and verified_device_id=p_device_id and not is_demo and session_status='used' for update;
  if not found then return jsonb_build_object('ok',false,'code','unverified_session'); end if;
  stamp := clock_timestamp();
  if s.closed_at is not null or s.evidence_deadline<=stamp then return jsonb_build_object('ok',false,'code','session_closed'); end if;
  select * into job from smart_bin_private.station_command
    where qr_session_id=s.qr_session_id and claimed_at is null and expires_at>stamp
    order by created_at,command_id limit 1;
  if not found then return jsonb_build_object('ok',true,'command',null); end if;
  if not exists(select 1 from public.customer c join public.profiles p on p.id=c.user_id
    where c.customer_id=s.customer_id and c.customer_status='active' and p.status='active' and p.role='customer') then
    return jsonb_build_object('ok',false,'code','account_inactive');
  end if;
  if job.kind='open_tray' then
    select * into cap from smart_bin_private.station_command where qr_session_id=s.qr_session_id and kind='capture'
      order by created_at desc,command_id desc limit 1;
    if cap.succeeded is not true or smart_bin_private.tray_recognition_stage(s.declared_category,cap.recognition)<>'item_matched' then
      -- An unclaimed command queued under the old photo-only policy must not reach the motor.
      return jsonb_build_object('ok',true,'command',null);
    end if;
    begin perform smart_bin_private.lock_available_bin(s.bin_code);
    exception when raise_exception then return jsonb_build_object('ok',false,'code','bin_unavailable'); end;
  end if;
  stamp := clock_timestamp();
  if stamp>=job.expires_at then return jsonb_build_object('ok',true,'command',null); end if;
  update smart_bin_private.station_command set claimed_at=stamp where command_id=job.command_id;
  -- Deliberately never reissue a claimed actuator command after a lost response.
  return jsonb_build_object('ok',true,'command',jsonb_build_object('id',job.command_id,'kind',job.kind,'expires_at',job.expires_at)
    || case when job.kind='open_tray' then jsonb_build_object('capture_id',cap.command_id) else '{}'::jsonb end);
end $$;


-- Reuse the existing authenticated result handler. It holds the verified session
-- lock through the recognition write, including when the reply is replayed.
alter function public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text) set schema smart_bin_private;
revoke all on function smart_bin_private.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text)
  from public,anon,authenticated,service_role;

create function public.smart_bin_station_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_command_id uuid,p_success boolean,p_photo_base64 text default null,p_recognition jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare response jsonb; previous jsonb;
begin
  if p_recognition is not null and (p_success is not true or p_photo_base64 is null
      or not smart_bin_private.valid_tray_recognition(p_recognition)) then
    return jsonb_build_object('ok',false,'code','invalid_recognition');
  end if;
  response := smart_bin_private.smart_bin_station_result(
    p_device_id,p_device_secret,p_qr_session_id,p_command_id,p_success,p_photo_base64);
  if response->>'ok' <> 'true' then return response; end if;
  if (response->>'replayed')::boolean then
    select recognition into previous from smart_bin_private.station_command where command_id=p_command_id;
    if previous is distinct from p_recognition then return jsonb_build_object('ok',false,'code','result_conflict'); end if;
  elsif p_recognition is not null then
    update smart_bin_private.station_command set recognition=p_recognition where command_id=p_command_id;
  end if;
  return response;
end $$;
revoke all on function public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) to service_role;
notify pgrst,'reload schema';
commit;
