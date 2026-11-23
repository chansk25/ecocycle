-- Apply after smart_bin_tray_recovery_20261123.sql. Existing sessions keep their protocol.
begin;
set local lock_timeout='8s';

create table smart_bin_private.intake_bin (
  bin_code text primary key references public.smart_bin(bin_code) on update cascade on delete cascade
);
alter table smart_bin_private.intake_bin enable row level security;
revoke all on smart_bin_private.intake_bin from public,anon,authenticated,service_role;
insert into smart_bin_private.intake_bin select bin_code from public.smart_bin where bin_code='SB-ABC-003';
alter table smart_bin_private.station_command drop constraint station_command_kind_check,
  add check (kind in ('open_intake','capture','open_tray','end_intake'));

alter function public.verify_smart_bin_qr_session(uuid,text,uuid,text,uuid) set schema smart_bin_private;
revoke all on function smart_bin_private.verify_smart_bin_qr_session(uuid,text,uuid,text,uuid)
  from public,anon,authenticated,service_role;
create function smart_bin_private.verify_intake_protocol(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_token text,p_request_id uuid, intake boolean) returns jsonb language plpgsql set search_path='' as $$
declare installed boolean; response jsonb; stamp timestamptz;
begin
  select exists(select 1 from smart_bin_private.device d join smart_bin_private.intake_bin b using(bin_code)
    where d.device_id=p_device_id) into installed;
  if installed<>intake then
    response:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
    if response->>'ok'<>'true' then return response; end if;
    return jsonb_build_object('ok',false,'code','station_protocol_mismatch');
  end if;
  response:=smart_bin_private.verify_smart_bin_qr_session(p_device_id,p_device_secret,p_qr_session_id,p_token,p_request_id);
  if intake and response->>'code'='verified' then
    -- Verification holds the device/bin/session locks. The physical command and token consumption commit together.
    stamp:=clock_timestamp();
    insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at)
      values(gen_random_uuid(),p_qr_session_id,'open_intake',stamp,least(stamp+interval '45 seconds',(response->>'evidence_deadline')::timestamptz));
  end if;
  return response;
end $$;
create function public.verify_smart_bin_qr_session(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_token text,p_request_id uuid) returns jsonb language sql security definer set search_path='' as $$
  select smart_bin_private.verify_intake_protocol(p_device_id,p_device_secret,p_qr_session_id,p_token,p_request_id,false) $$;
create function public.verify_smart_bin_intake_qr(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_token text,p_request_id uuid) returns jsonb language sql security definer set search_path='' as $$
  select smart_bin_private.verify_intake_protocol(p_device_id,p_device_secret,p_qr_session_id,p_token,p_request_id,true) $$;

alter function smart_bin_private.station_snapshot(public.qr_code_session,boolean) rename to station_snapshot_before_intake;
create function smart_bin_private.station_snapshot(s public.qr_code_session, include_photo boolean)
returns jsonb language plpgsql set search_path='' as $$
declare base jsonb; last_job smart_bin_private.station_command; stage text; retrieval boolean; stamp timestamptz:=clock_timestamp();
begin
  base:=smart_bin_private.station_snapshot_before_intake(s,false);
  if not exists(select 1 from smart_bin_private.station_command where qr_session_id=s.qr_session_id and kind='open_intake') then
    if include_photo then return smart_bin_private.station_snapshot_before_intake(s,true); end if;
    return base;
  end if;
  select * into last_job from smart_bin_private.station_command where qr_session_id=s.qr_session_id
    order by created_at desc,command_id desc limit 1;
  retrieval:=exists(select 1 from smart_bin_private.station_command where qr_session_id=s.qr_session_id and kind='open_tray');
  if s.failure_reason='intake_ended' then stage:='intake_ended';
  elsif last_job.kind='open_tray' then null; -- Existing receipt, photo, unresolved tray or admin recovery.
  elsif s.closed_at is not null or s.evidence_deadline<=stamp then
    if not retrieval then stage:='expired'; end if; -- Retain the unresolved tray in recovery after the removal window.
  elsif last_job.kind='open_intake' then
    stage:=case when last_job.succeeded then 'intake_open'
      when last_job.succeeded is false or last_job.expires_at<=stamp then 'intake_open_failed' else 'intake_opening' end;
  elsif last_job.kind='end_intake' then
    stage:=case when last_job.succeeded is false or last_job.expires_at<=stamp then 'intake_end_failed' else 'intake_ending' end;
  end if;
  if stage is not null then
    -- Invalidate the approval immediately on an open request, including a lost/failed physical result.
    return jsonb_build_object('ok',true,'stage',stage,'intake_enabled',true,'retrieval_only',retrieval,
      'capture_id',null,'detected_item',null,'photo_base64',null);
  end if;
  if include_photo then base:=smart_bin_private.station_snapshot_before_intake(s,true); end if;
  return base||jsonb_build_object('intake_enabled',true,'can_retrieve',base->>'stage'='tray_not_received'
    and s.closed_at is null and s.evidence_deadline>stamp);
end $$;

alter function public.smart_bin_station_request(uuid,text,uuid) set schema smart_bin_private;
revoke all on function smart_bin_private.smart_bin_station_request(uuid,text,uuid) from public,anon,authenticated,service_role;
create function public.smart_bin_station_request(p_qr_session_id uuid,p_kind text,p_request_id uuid,p_capture_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare cust uuid; s public.qr_code_session; old smart_bin_private.station_command; v jsonb; stage text; allowed boolean; stamp timestamptz;
begin
  select customer_id into cust from public.customer where user_id=auth.uid();
  perform smart_bin_private.lock_customer(cust);
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id and customer_id=cust
    and not is_demo and session_status='used' and verified_device_id is not null for update;
  if not found then return jsonb_build_object('ok',false,'code','session_unavailable'); end if;
  v:=smart_bin_private.station_snapshot(s,false); stage:=v->>'stage';
  if not (v ? 'intake_enabled') then return smart_bin_private.smart_bin_station_request(p_qr_session_id,p_kind,p_request_id); end if;
  if p_kind is null or p_kind not in ('open_intake','capture','open_tray','end_intake') or p_request_id is null then
    return jsonb_build_object('ok',false,'code','invalid_request');
  end if;
  select * into old from smart_bin_private.station_command where command_id=p_request_id;
  if found then
    if old.qr_session_id<>s.qr_session_id or old.kind<>p_kind then return jsonb_build_object('ok',false,'code','request_conflict'); end if;
    return smart_bin_private.station_snapshot(s,true);
  end if;
  allowed:=case p_kind
    when 'open_intake' then stage in ('item_uncertain','item_mismatch','item_matched','capture_failed','intake_open_failed','intake_end_failed')
      or (v->>'can_retrieve')::boolean is true
    when 'capture' then stage in ('intake_open','item_uncertain','item_mismatch','capture_failed') and (v->>'retrieval_only')::boolean is not true
    when 'end_intake' then stage in ('intake_open','intake_open_failed','intake_end_failed')
    when 'open_tray' then stage='item_matched' and p_capture_id is not null and p_capture_id=(v->>'capture_id')::uuid end;
  if allowed is not true then return jsonb_build_object('ok',false,'code','invalid_stage','stage',stage); end if;
  stamp:=clock_timestamp();
  if s.closed_at is not null or s.evidence_deadline<=stamp then return jsonb_build_object('ok',false,'code','session_closed'); end if;
  select greatest(stamp,max(created_at)+interval '1 microsecond') into stamp
    from smart_bin_private.station_command where qr_session_id=s.qr_session_id;
  insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at)
    values(p_request_id,s.qr_session_id,p_kind,stamp,least(stamp+interval '45 seconds',s.evidence_deadline)) on conflict do nothing;
  if not found then return jsonb_build_object('ok',false,'code','request_conflict'); end if;
  return smart_bin_private.station_snapshot(s,true);
end $$;

-- The current authenticated claim routine already claims every kind exactly once, on the verified device only.
-- Old firmware can never verify a new intake session. A superseded/late door ACK cannot end a newer visit.
alter function public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) set schema smart_bin_private;
alter function smart_bin_private.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) rename to station_result_before_intake;
revoke all on function smart_bin_private.station_result_before_intake(uuid,text,uuid,uuid,boolean,text,jsonb) from public,anon,authenticated,service_role;
create function public.smart_bin_station_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,p_command_id uuid,
  p_success boolean,p_photo_base64 text default null,p_recognition jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare response jsonb; job smart_bin_private.station_command; s public.qr_code_session; stamp timestamptz;
begin
  select * into job from smart_bin_private.station_command where command_id=p_command_id and qr_session_id=p_qr_session_id;
  if job.kind is null or job.kind not in ('open_intake','end_intake') then
    return smart_bin_private.station_result_before_intake(p_device_id,p_device_secret,p_qr_session_id,p_command_id,p_success,p_photo_base64,p_recognition);
  end if;
  response:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if response->>'ok'<>'true' then return response; end if;
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id and bin_code=response->>'bin_code'
    and verified_device_id=p_device_id and not is_demo and session_status='used' for update;
  if not found then return jsonb_build_object('ok',false,'code','unverified_session'); end if;
  select * into job from smart_bin_private.station_command where command_id=p_command_id;
  if job.claimed_at is null then return jsonb_build_object('ok',false,'code','unclaimed_command'); end if;
  if p_success is null or p_photo_base64 is not null or p_recognition is not null then return jsonb_build_object('ok',false,'code','invalid_result'); end if;
  if job.succeeded is not null then
    if job.succeeded<>p_success then return jsonb_build_object('ok',false,'code','result_conflict'); end if;
    return jsonb_build_object('ok',true,'replayed',true);
  end if;
  stamp:=clock_timestamp();
  if s.closed_at is not null or s.evidence_deadline<=stamp or job.expires_at<=stamp or exists(
    select 1 from smart_bin_private.station_command where qr_session_id=s.qr_session_id and (created_at,command_id)>(job.created_at,job.command_id))
  then return jsonb_build_object('ok',false,'code','session_closed'); end if;
  update smart_bin_private.station_command set succeeded=p_success,finished_at=stamp where command_id=p_command_id;
  if job.kind='end_intake' and p_success then
    update public.qr_code_session set closed_at=stamp,failure_reason='intake_ended' where qr_session_id=p_qr_session_id;
  end if;
  return jsonb_build_object('ok',true,'replayed',false);
end $$;

revoke all on function smart_bin_private.verify_intake_protocol(uuid,text,uuid,text,uuid,boolean),
  smart_bin_private.station_snapshot(public.qr_code_session,boolean),public.verify_smart_bin_qr_session(uuid,text,uuid,text,uuid),
  public.verify_smart_bin_intake_qr(uuid,text,uuid,text,uuid),public.smart_bin_station_request(uuid,text,uuid,uuid),
  public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.verify_smart_bin_qr_session(uuid,text,uuid,text,uuid),
  public.verify_smart_bin_intake_qr(uuid,text,uuid,text,uuid),public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) to service_role;
grant execute on function public.smart_bin_station_request(uuid,text,uuid,uuid) to authenticated;
notify pgrst,'reload schema';
commit;
