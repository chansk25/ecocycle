-- Apply after automatic item detection, disposal deadlines and session expiry.
begin;
set local lock_timeout = '8s';

insert into public.notification_setting(event_key,category,audience,label)
values('sb_intake_timeout','smart_bin','admin','Smart Bin: timed-out deposit door needs attention')
on conflict(event_key) do nothing;

-- The existing missing-deposit notification already covers these timeout
-- receipts. Exclude them from the separate item-decision notification.
drop trigger smart_bin_disposal_notification on public.disposal_record;
create trigger smart_bin_disposal_notification after insert or update of disposal_status on public.disposal_record
for each row when (new.device_event_id is distinct from new.qr_session_id or new.disposal_status<>'rejected')
execute function smart_bin_notification_private.disposal_event();

-- The public countdown is five minutes from verification. Extend the evidence
-- window only for a claimed scan near the deadline or a deposit in progress.
create function smart_bin_private.extend_disposal_evidence() returns trigger
language plpgsql set search_path = '' as $$
declare s public.qr_code_session; base timestamptz; stamp timestamptz; until timestamptz;
begin
  if old.claimed_at is not null or new.claimed_at is null
     or new.kind not in ('capture','open_tray') then return new; end if;
  select * into s from public.qr_code_session where qr_session_id=new.qr_session_id for update;
  stamp:=new.claimed_at;
  if s.closed_at is not null or s.verified_at is null or stamp>=s.evidence_deadline then
    return new;
  end if;
  base:=s.verified_at+interval '5 minutes';
  if new.kind='capture' and stamp>=base then return null; end if;
  if new.kind='capture' and stamp<base and stamp>=base-interval '45 seconds' then
    until:=base+interval '60 seconds';
    new.expires_at:=least(until,greatest(new.expires_at,stamp+interval '35 seconds'));
  elsif new.kind='open_tray' then
    until:=least(base+interval '95 seconds',stamp+interval '35 seconds');
    new.expires_at:=greatest(new.expires_at,until);
  else
    return new;
  end if;
  update public.qr_code_session set evidence_deadline=greatest(evidence_deadline,until)
    where qr_session_id=s.qr_session_id and evidence_deadline<until;
  return new;
end $$;
create trigger sb_extend_disposal_evidence before update of claimed_at
  on smart_bin_private.station_command for each row
  execute function smart_bin_private.extend_disposal_evidence();

alter function public.smart_bin_station_claim(uuid,text,uuid) rename to station_claim_before_timeout;
alter function public.station_claim_before_timeout(uuid,text,uuid) set schema smart_bin_private;
revoke all on function smart_bin_private.station_claim_before_timeout(uuid,text,uuid)
  from public,anon,authenticated,service_role;

create function public.smart_bin_station_claim(p_device_id uuid,p_device_secret text,p_qr_session_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; expires timestamptz; until timestamptz;
begin
  result:=smart_bin_private.station_claim_before_timeout(p_device_id,p_device_secret,p_qr_session_id);
  if result->'command'->>'id' is null then return result; end if;
  select c.expires_at,s.evidence_deadline into expires,until
    from smart_bin_private.station_command c join public.qr_code_session s using(qr_session_id)
    where c.command_id=(result->'command'->>'id')::uuid and c.claimed_at is not null;
  if not found then return jsonb_build_object('ok',true,'command',null); end if;
  return result||jsonb_build_object('command',result->'command'||jsonb_build_object('expires_at',expires),
    'evidence_deadline',until);
end $$;

-- A timeout receipt uses its session ID as the idempotent device-event key.
-- It represents an abandoned attempt and has no recognition or wallet entry.
create function smart_bin_private.timeout_receipt(s public.qr_code_session) returns boolean
language sql set search_path='' as $$
  select exists(select 1 from public.disposal_record d where d.qr_session_id=s.qr_session_id
    and d.disposal_status='rejected' and d.device_event_id=s.qr_session_id)
$$;

create function smart_bin_private.timeout_holds_bin(s public.qr_code_session) returns boolean
language sql set search_path='' as $$
  select not s.is_demo and s.session_status='used' and s.verified_device_id is not null
    and s.evidence_deadline<=clock_timestamp()
    and (s.closed_at is null or (s.failure_reason='no_disposal_event' and smart_bin_private.timeout_receipt(s)))
    and exists(select 1 from smart_bin_private.station_command
      where qr_session_id=s.qr_session_id and kind='open_intake' and claimed_at is not null)
    and not exists(select 1 from smart_bin_private.station_command
      where qr_session_id=s.qr_session_id and
        ((kind='open_tray' and claimed_at is not null) or (kind='end_intake' and succeeded is true)))
    and not exists(select 1 from smart_bin_private.event
      where qr_session_id=s.qr_session_id and event_type='intake.timeout_inspected')
$$;

create or replace function smart_bin_private.lock_available_bin(p_bin_code text) returns void
language plpgsql set search_path='' as $$
declare b public.smart_bin;
begin
  select * into b from public.smart_bin where bin_code=p_bin_code for update;
  if not found or b.status not in ('normal','almost_full') or b.fill_level>=90 then
    raise exception 'Bin unavailable.';
  end if;
  if exists(select 1 from public.qr_code_session s where s.bin_code=p_bin_code
      and smart_bin_private.timeout_holds_bin(s)) then
    raise exception 'Bin unavailable while a timed-out disposal is being cleared.';
  end if;
  begin
    perform smart_bin_private.require_fresh_monitoring(b);
  exception when sqlstate '22023' then raise exception 'Bin unavailable or monitoring is stale.';
  end;
end $$;

-- Recheck under the bin lock if a previous visit expires between the
-- availability read and the QR consumption in the verifier.
create function smart_bin_private.guard_verify_during_intake_timeout() returns trigger
language plpgsql set search_path='' as $$
begin
  if old.session_status='active' and new.session_status='used' and not new.is_demo and exists(
    select 1 from public.qr_code_session s where s.bin_code=new.bin_code
      and s.qr_session_id<>new.qr_session_id and smart_bin_private.timeout_holds_bin(s)) then
    raise exception 'Bin unavailable while a timed-out disposal is being cleared.' using errcode='55000';
  end if;
  return new;
end $$;
create trigger sb_verify_timeout_hold before update of session_status on public.qr_code_session
  for each row execute function smart_bin_private.guard_verify_during_intake_timeout();

create or replace function public.expire_smart_bin_sessions() returns void
language plpgsql security definer set search_path='' as $$
declare s public.qr_code_session; tray smart_bin_private.station_command;
  cap smart_bin_private.station_command; receipt uuid;
begin
  update public.qr_code_session set session_status='expired',closed_at=clock_timestamp(),failure_reason='expired'
    where session_status='active' and expired_at<=clock_timestamp();
  for s in select * from public.qr_code_session where session_status='used'
    and closed_at is null and evidence_deadline<=clock_timestamp()
    order by evidence_deadline for update skip locked
  loop
    select * into tray from smart_bin_private.station_command where qr_session_id=s.qr_session_id
      and kind='open_tray' and claimed_at is not null;
    if tray.command_id is not null and tray.finished_at is null and not s.is_demo then
      select * into cap from smart_bin_private.station_command where qr_session_id=s.qr_session_id
        and kind='capture' and finished_at<=tray.created_at
        order by created_at desc,command_id desc limit 1;
      if cap.succeeded is true and smart_bin_private.tray_recognition_stage(s.declared_category,cap.recognition)='item_matched'
        and s.declared_category in ('computer_mouse','phone_charger') then
        insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,
          disposed_at,recorded_by_device_id,device_event_id)
          values(s.customer_id,s.bin_code,s.qr_session_id,s.declared_category,'pending',
            tray.claimed_at,s.verified_device_id,tray.command_id)
          on conflict (qr_session_id) do nothing returning disposal_id into receipt;
        if receipt is not null then
          insert into smart_bin_private.ai_recognition(disposal_id,detected_item,confidence_score,recognition_status,
            pending_reason,recognized_at,capture_command_id,after_outcome)
            values(receipt,s.declared_category,round(100*(cap.recognition->>'confidence')::numeric,2),
              'manual_review','tray_result_missing',cap.finished_at,cap.command_id,'uncertain');
          update public.qr_code_session set closed_at=clock_timestamp(),failure_reason='tray_result_review'
            where qr_session_id=s.qr_session_id;
          continue;
        end if;
      end if;
    elsif tray.command_id is null and not s.is_demo and s.verified_device_id is not null then
      insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,
        disposed_at,recorded_by_device_id,device_event_id)
        values(s.customer_id,s.bin_code,s.qr_session_id,coalesce(s.declared_category,'unclassified'),
          'rejected',s.evidence_deadline,s.verified_device_id,s.qr_session_id)
        on conflict (qr_session_id) do nothing;
    end if;
    update public.qr_code_session set closed_at=clock_timestamp(),failure_reason='no_disposal_event'
      where qr_session_id=s.qr_session_id returning * into s;
    if smart_bin_private.timeout_holds_bin(s) then
      perform smart_bin_notification_private.admins('sb_intake_timeout','Deposit door needs attention',
        'A disposal at '||s.bin_code||' timed out. New disposals are blocked until the door is closed.',
        'smart_bin',s.qr_session_id,s.bin_code,'intake-timeout:'||s.qr_session_id);
    end if;
  end loop;
end $$;

create function smart_bin_private.timeout_door_stage(s public.qr_code_session) returns text
language plpgsql set search_path='' as $$
declare job smart_bin_private.station_command;
begin
  if s.closed_at is null or not smart_bin_private.timeout_holds_bin(s) then return null; end if;
  select * into job from smart_bin_private.station_command where qr_session_id=s.qr_session_id
    and (claimed_at is not null or created_at>=s.closed_at)
    order by created_at desc,command_id desc limit 1;
  if job.created_at>=s.closed_at and job.finished_at is null and job.expires_at>clock_timestamp() then
    return case job.kind when 'open_intake' then 'timeout_opening' else 'timeout_closing' end;
  end if;
  if job.kind='open_intake' and job.succeeded then return 'timeout_end'; end if;
  -- Closing for a capture can leave an item inaccessible. Open on request,
  -- then require a separate confirmation to close after the item is removed.
  if not exists(select 1 from smart_bin_private.station_command
      where qr_session_id=s.qr_session_id and kind='open_intake' and succeeded is true
        and created_at>=s.closed_at)
     and (job.kind='capture' or exists(select 1 from smart_bin_private.station_command
        where qr_session_id=s.qr_session_id and kind='capture' and claimed_at is not null)) then
    return 'timeout_retrieve';
  end if;
  return 'timeout_end';
end $$;

alter function smart_bin_private.station_snapshot(public.qr_code_session,boolean) rename to station_snapshot_before_timeout;
create function smart_bin_private.station_snapshot(s public.qr_code_session,include_photo boolean)
returns jsonb language plpgsql set search_path='' as $$
declare stage text;
begin
  stage:=smart_bin_private.timeout_door_stage(s);
  if stage is not null then
    return jsonb_build_object('ok',true,'stage',stage,'intake_enabled',true);
  end if;
  if s.failure_reason='no_disposal_event' and smart_bin_private.timeout_receipt(s) then
    return jsonb_build_object('ok',true,'stage',case when exists(
      select 1 from smart_bin_private.station_command where qr_session_id=s.qr_session_id
        and kind='end_intake' and succeeded is true and created_at>=s.closed_at
      ) or exists(select 1 from smart_bin_private.event where qr_session_id=s.qr_session_id
        and event_type='intake.timeout_inspected') then 'intake_ended' else 'expired' end);
  end if;
  return smart_bin_private.station_snapshot_before_timeout(s,include_photo);
end $$;

-- Older installed apps continue to receive only the station stages they know.
alter function public.smart_bin_station_state(uuid,boolean) rename to station_state_before_timeout;
alter function public.station_state_before_timeout(uuid,boolean) set schema smart_bin_private;
revoke all on function smart_bin_private.station_state_before_timeout(uuid,boolean)
  from public,anon,authenticated,service_role;
create function public.smart_bin_station_state(p_qr_session_id uuid,p_include_photo boolean,p_include_timeout boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare state jsonb;
begin
  state:=smart_bin_private.station_state_before_timeout(p_qr_session_id,p_include_photo);
  if p_include_timeout is distinct from true and state->>'stage' like 'timeout_%' then
    return jsonb_build_object('ok',true,'stage','expired');
  end if;
  return state;
end $$;
create function public.smart_bin_station_state(p_qr_session_id uuid,p_include_photo boolean default true)
returns jsonb language sql security definer set search_path='' as $$
  select public.smart_bin_station_state(p_qr_session_id,p_include_photo,false)
$$;

create function public.my_smart_bin_tray_recoveries(p_include_timeout boolean) returns jsonb
language sql security definer set search_path='' as $$
  select public.my_smart_bin_tray_recoveries() ||
    coalesce((select jsonb_agg(jsonb_build_object('qr_session_id',s.qr_session_id,'bin_code',s.bin_code,
      'declared_category',s.declared_category,'created_at',s.created_at,'stage',v.stage)
      order by s.created_at desc)
    from public.qr_code_session s join public.customer c using(customer_id)
    cross join lateral (select smart_bin_private.timeout_door_stage(s) as stage) v
    where p_include_timeout is true and c.user_id=auth.uid() and public.current_app_role()='customer'
      and c.customer_status='active' and v.stage is not null),'[]'::jsonb)
$$;

alter function public.smart_bin_station_request(uuid,text,uuid,uuid) rename to station_request_before_timeout;
alter function public.station_request_before_timeout(uuid,text,uuid,uuid) set schema smart_bin_private;
revoke all on function smart_bin_private.station_request_before_timeout(uuid,text,uuid,uuid)
  from public,anon,authenticated,service_role;
create function public.smart_bin_station_request(p_qr_session_id uuid,p_kind text,p_request_id uuid,p_capture_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.qr_code_session; recent smart_bin_private.station_command; stage text; stamp timestamptz; cust uuid;
begin
  select customer_id into cust from public.customer where user_id=auth.uid();
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id and customer_id=cust
    and session_status='used' and not is_demo;
  if not found or clock_timestamp()<s.verified_at+interval '5 minutes' then
    return smart_bin_private.station_request_before_timeout(p_qr_session_id,p_kind,p_request_id,p_capture_id);
  end if;
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    return jsonb_build_object('ok',false,'code','session_unavailable');
  end if;
  perform smart_bin_private.lock_customer(cust);
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id for update;
  if s.closed_at is null and s.evidence_deadline>clock_timestamp() then
    if p_kind in ('open_tray','end_intake','open_intake') then
      return smart_bin_private.station_request_before_timeout(p_qr_session_id,p_kind,p_request_id,p_capture_id);
    end if;
    return jsonb_build_object('ok',false,'code','session_closed');
  end if;
  stage:=smart_bin_private.timeout_door_stage(s);
  if stage is null or p_request_id is null then return jsonb_build_object('ok',false,'code','session_closed'); end if;
  select * into recent from smart_bin_private.station_command where command_id=p_request_id;
  if found then
    if recent.qr_session_id=s.qr_session_id and recent.kind=p_kind and recent.created_at>=s.closed_at then
      return smart_bin_private.station_snapshot(s,false);
    end if;
    return jsonb_build_object('ok',false,'code','request_conflict');
  end if;
  if not coalesce((stage='timeout_retrieve' and p_kind='open_intake')
      or (stage='timeout_end' and p_kind='end_intake'),false) then
    return jsonb_build_object('ok',false,'code','invalid_stage','stage',stage);
  end if;
  stamp:=clock_timestamp();
  insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at)
    values(p_request_id,s.qr_session_id,p_kind,stamp,stamp+interval '15 seconds')
    on conflict do nothing;
  if not found then return jsonb_build_object('ok',false,'code','request_conflict'); end if;
  return smart_bin_private.station_snapshot(s,false);
end $$;

-- Only the device originally assigned to this verified attempt can claim and
-- acknowledge a customer-requested recovery movement. Expiry itself queues none.
create function public.smart_bin_intake_recovery_claim(p_device_id uuid,p_device_secret text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare authz jsonb; s public.qr_code_session; job smart_bin_private.station_command; stamp timestamptz;
begin
  authz:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if authz->>'ok' is distinct from 'true' then return authz; end if;
  perform 1 from public.smart_bin where bin_code=authz->>'bin_code' for update;
  select q.* into s from public.qr_code_session q join smart_bin_private.station_command c using(qr_session_id)
    where q.bin_code=authz->>'bin_code' and q.verified_device_id=p_device_id
      and c.kind in ('open_intake','end_intake') and c.created_at>=q.closed_at
      and c.expires_at>clock_timestamp() and c.claimed_at is null
      and smart_bin_private.timeout_holds_bin(q)
    order by c.created_at,c.command_id limit 1 for update of q;
  if not found then return jsonb_build_object('ok',true,'command',null); end if;
  stamp:=clock_timestamp();
  update smart_bin_private.station_command set claimed_at=stamp
    where qr_session_id=s.qr_session_id and command_id=(select command_id
      from smart_bin_private.station_command where qr_session_id=s.qr_session_id
        order by created_at desc,command_id desc limit 1)
      and kind in ('open_intake','end_intake') and claimed_at is null
      and created_at>=s.closed_at and expires_at>stamp+interval '5 seconds'
    returning * into job;
  if not found then return jsonb_build_object('ok',true,'command',null); end if;
  return jsonb_build_object('ok',true,'qr_session_id',s.qr_session_id,'command',
    jsonb_build_object('id',job.command_id,'kind',job.kind,'expires_at',job.expires_at));
end $$;

alter function public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) rename to station_result_before_timeout;
alter function public.station_result_before_timeout(uuid,text,uuid,uuid,boolean,text,jsonb) set schema smart_bin_private;
revoke all on function smart_bin_private.station_result_before_timeout(uuid,text,uuid,uuid,boolean,text,jsonb)
  from public,anon,authenticated,service_role;
create function public.smart_bin_station_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_command_id uuid,p_success boolean,p_photo_base64 text default null,p_recognition jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare authz jsonb; s public.qr_code_session; job smart_bin_private.station_command;
begin
  if not exists(select 1 from smart_bin_private.station_command c join public.qr_code_session q using(qr_session_id)
    where c.qr_session_id=p_qr_session_id and c.command_id=p_command_id and c.kind in ('open_intake','end_intake')
      and c.created_at>=q.closed_at and smart_bin_private.timeout_receipt(q)) then
    return smart_bin_private.station_result_before_timeout(p_device_id,p_device_secret,p_qr_session_id,
      p_command_id,p_success,p_photo_base64,p_recognition);
  end if;
  authz:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if authz->>'ok' is distinct from 'true' then return authz; end if;
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id and verified_device_id=p_device_id
    and bin_code=authz->>'bin_code' and failure_reason='no_disposal_event' for update;
  if not found then return jsonb_build_object('ok',false,'code','unverified_session'); end if;
  select * into job from smart_bin_private.station_command where command_id=p_command_id and qr_session_id=p_qr_session_id;
  if job.claimed_at is null then return jsonb_build_object('ok',false,'code','unclaimed_command'); end if;
  if p_success is null or p_photo_base64 is not null or p_recognition is not null then
    return jsonb_build_object('ok',false,'code','invalid_result');
  end if;
  if job.finished_at is not null then
    if job.succeeded is distinct from p_success then return jsonb_build_object('ok',false,'code','result_conflict'); end if;
    return jsonb_build_object('ok',true,'replayed',true);
  end if;
  if exists(select 1 from smart_bin_private.station_command where qr_session_id=s.qr_session_id
    and (created_at,command_id)>(job.created_at,job.command_id)) then
    return jsonb_build_object('ok',false,'code','command_closed');
  end if;
  update smart_bin_private.station_command set succeeded=p_success,finished_at=clock_timestamp()
    where command_id=p_command_id;
  return jsonb_build_object('ok',true,'replayed',false);
end $$;

alter function public.admin_smart_bin_device(text,text,integer) rename to admin_device_before_timeout;
alter function public.admin_device_before_timeout(text,text,integer) set schema smart_bin_private;
revoke all on function smart_bin_private.admin_device_before_timeout(text,text,integer)
  from public,anon,authenticated,service_role;
create function public.admin_smart_bin_device(p_bin_code text,p_search text default '',p_offset integer default 0)
returns jsonb language plpgsql security definer set search_path='' as $$
declare detail jsonb; recovery uuid;
begin
  detail:=smart_bin_private.admin_device_before_timeout(p_bin_code,p_search,p_offset);
  select s.qr_session_id into recovery from public.qr_code_session s
    where s.bin_code=p_bin_code and s.closed_at is not null and smart_bin_private.timeout_holds_bin(s)
    order by s.closed_at,s.qr_session_id limit 1;
  return detail||jsonb_build_object('intake_recovery_session_id',recovery);
end $$;

create function public.admin_resolve_smart_bin_intake_timeout(p_bin_code text,p_qr_session_id uuid,p_door_checked boolean)
returns void language plpgsql security definer set search_path='' as $$
declare actor uuid; s public.qr_code_session;
begin
  actor:=smart_bin_private.admin_actor();
  if p_door_checked is distinct from true then
    raise exception 'Confirm the tray is empty and the deposit door is closed at the bin.' using errcode='22023';
  end if;
  perform 1 from public.smart_bin where bin_code=p_bin_code and archived_at is null for update;
  if not found then raise exception 'Choose a current Smart Bin.' using errcode='22023'; end if;
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id
    and bin_code=p_bin_code and closed_at is not null for update;
  if not found or not smart_bin_private.timeout_receipt(s) then
    raise exception 'The recovery attempt changed. Reload device details.' using errcode='55000';
  end if;
  if not smart_bin_private.timeout_holds_bin(s) then return; end if;
  if exists(select 1 from smart_bin_private.station_command where qr_session_id=s.qr_session_id
    and created_at>=s.closed_at and finished_at is null and expires_at>clock_timestamp()) then
    raise exception 'A door command is still active. Wait for the station and check the door again.' using errcode='55000';
  end if;
  insert into smart_bin_private.event(event_type,qr_session_id,device_id,actor_id)
    values('intake.timeout_inspected',s.qr_session_id,s.verified_device_id,actor);
  perform smart_bin_private.audit_management(actor,'smart_bin.timeout_door_inspected','smart_bin',p_bin_code,
    jsonb_build_object('qr_session_id',s.qr_session_id),jsonb_build_object('door_closed_and_tray_empty',true));
end $$;

create function smart_bin_private.guard_move_during_intake_timeout() returns trigger
language plpgsql set search_path='' as $$
begin
  if new.bin_code is distinct from old.bin_code and exists(
    select 1 from public.qr_code_session s where s.bin_code in (old.bin_code,new.bin_code)
      and smart_bin_private.timeout_holds_bin(s)) then
    raise exception 'Check and clear the timed-out deposit door before moving the station.' using errcode='55000';
  end if;
  return new;
end $$;
create trigger sb_device_move_timeout_hold before update of bin_code
  on smart_bin_private.device for each row execute function smart_bin_private.guard_move_during_intake_timeout();

revoke all on function smart_bin_private.extend_disposal_evidence(),
  smart_bin_private.timeout_receipt(public.qr_code_session),smart_bin_private.timeout_holds_bin(public.qr_code_session),
  smart_bin_private.timeout_door_stage(public.qr_code_session),smart_bin_private.station_snapshot(public.qr_code_session,boolean),
  public.my_smart_bin_tray_recoveries(boolean),public.smart_bin_station_request(uuid,text,uuid,uuid),
  public.smart_bin_station_state(uuid,boolean),public.smart_bin_station_state(uuid,boolean,boolean),
  public.smart_bin_station_claim(uuid,text,uuid),public.smart_bin_intake_recovery_claim(uuid,text),
  public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb),
  public.admin_smart_bin_device(text,text,integer),public.admin_resolve_smart_bin_intake_timeout(text,uuid,boolean),
  smart_bin_private.guard_move_during_intake_timeout(),smart_bin_private.guard_verify_during_intake_timeout()
  from public,anon,authenticated,service_role;
grant execute on function public.my_smart_bin_tray_recoveries(boolean),public.smart_bin_station_request(uuid,text,uuid,uuid),
  public.smart_bin_station_state(uuid,boolean),public.smart_bin_station_state(uuid,boolean,boolean) to authenticated;
grant execute on function public.admin_smart_bin_device(text,text,integer),
  public.admin_resolve_smart_bin_intake_timeout(text,uuid,boolean) to authenticated;
grant execute on function public.smart_bin_station_claim(uuid,text,uuid),public.smart_bin_intake_recovery_claim(uuid,text),
  public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) to service_role;
notify pgrst,'reload schema';
commit;
