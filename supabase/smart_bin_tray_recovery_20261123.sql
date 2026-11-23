-- Apply after smart_bin_mouse_review_20261122.sql.
begin;
set local lock_timeout='8s';

alter table smart_bin_private.station_command add column claim_block_reason text
  check (kind='open_tray' or claim_block_reason is null),
  add constraint sb_tray_claim_block_reason check
    (claim_block_reason in ('account_inactive','bin_full','bin_unavailable','bin_offline'));

-- Save the reason at the actual failed claim, while the original device/bin/session
-- locks are still held. A later fill reading should not rewrite this explanation.
alter function public.smart_bin_station_claim(uuid,text,uuid) set schema smart_bin_private;
revoke all on function smart_bin_private.smart_bin_station_claim(uuid,text,uuid) from public,anon,authenticated,service_role;
create function public.smart_bin_station_claim(p_device_id uuid,p_device_secret text,p_qr_session_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare response jsonb; block_reason text;
begin
  response:=smart_bin_private.smart_bin_station_claim(p_device_id,p_device_secret,p_qr_session_id);
  if response->>'code' in ('bin_unavailable','account_inactive') then
    select case when response->>'code'='account_inactive' then 'account_inactive'
      when b.status='full' or b.fill_level>=90 then 'bin_full'
      when b.status not in ('normal','almost_full') then 'bin_unavailable'
      else 'bin_offline' end into block_reason
      from public.smart_bin b join public.qr_code_session s using(bin_code) where s.qr_session_id=p_qr_session_id;
    update smart_bin_private.station_command set claim_block_reason=block_reason
      where qr_session_id=p_qr_session_id and kind='open_tray' and claimed_at is null
        and claim_block_reason is distinct from block_reason;
  end if;
  return response;
end $$;

alter table smart_bin_private.ai_recognition
  drop constraint ai_recognition_detected_item_check,
  add check (detected_item in ('computer_mouse','phone_charger')),
  drop constraint ai_recognition_pending_reason_check,
  add check (pending_reason in ('object_present','tray_uncertain','reward_unavailable','account_unavailable','tray_result_missing'));

alter function smart_bin_private.station_snapshot(public.qr_code_session,boolean) rename to station_snapshot_before_tray_recovery;
create function smart_bin_private.station_snapshot(s public.qr_code_session, include_photo boolean)
returns jsonb language plpgsql set search_path='' as $$
declare result jsonb; receipt jsonb; tray smart_bin_private.station_command; reason text;
begin
  result:=smart_bin_private.station_snapshot_before_tray_recovery(s,include_photo);
  if s.failure_reason='tray_not_received_ended' then
    return result || jsonb_build_object('stage','tray_attempt_ended');
  end if;
  if s.failure_reason='tray_result_review' and s.declared_category='phone_charger' then
    -- Physical chargers currently have no points award, including on manual approval.
    select jsonb_build_object('stage',case d.disposal_status when 'accepted' then 'review_approved'
        when 'rejected' then 'review_rejected' else 'review_pending' end,
      'points',0,'disposal_id',d.disposal_id,'pending_reason',r.pending_reason,'review_note',r.review_note)
      into receipt from public.disposal_record d join smart_bin_private.ai_recognition r using(disposal_id)
      where d.qr_session_id=s.qr_session_id;
    if found then return result||receipt; end if;
  end if;
  if result->>'stage'<>'tray_failed' then return result; end if;
  select * into tray from smart_bin_private.station_command where qr_session_id=s.qr_session_id and kind='open_tray';
  if tray.succeeded is not null or tray.expires_at>clock_timestamp() or
    (s.closed_at is not null and s.failure_reason is distinct from 'no_disposal_event') then return result; end if;
  if tray.claimed_at is not null then return result || jsonb_build_object('stage','tray_result_missing'); end if;
  reason:=tray.claim_block_reason;
  if reason is null and exists(select 1 from smart_bin_private.device d where d.device_id=s.verified_device_id
      and (d.revoked_at is not null or d.last_seen_at<tray.created_at and d.last_seen_at<clock_timestamp()-interval '90 seconds')) then
    reason:='bin_offline';
  end if;
  return result||jsonb_build_object('stage','tray_not_received','tray_block_reason',coalesce(reason,'command_not_received'));
end $$;

-- These attempts can outlive the QR countdown and the normal latest-session list.
-- Never return another customer's session, and load JPEGs only on demand.
create function public.my_smart_bin_tray_recoveries() returns jsonb language sql security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('qr_session_id',s.qr_session_id,'bin_code',s.bin_code,
    'declared_category',s.declared_category,'created_at',s.created_at,'stage',v.state->>'stage',
    'tray_block_reason',v.state->>'tray_block_reason') order by s.created_at desc,s.qr_session_id),'[]'::jsonb)
  from public.customer c join public.profiles p on p.id=c.user_id
    join public.qr_code_session s using(customer_id)
    join smart_bin_private.station_command t on t.qr_session_id=s.qr_session_id and t.kind='open_tray'
    cross join lateral (select smart_bin_private.station_snapshot(s,false) as state) v
  where c.user_id=auth.uid() and p.status='active' and p.deleted_at is null and p.role='customer' and c.customer_status='active'
    and s.session_status='used' and s.verified_device_id is not null and not s.is_demo
    and (s.closed_at is null or s.failure_reason='no_disposal_event')
    and t.expires_at<=clock_timestamp() and t.succeeded is null and v.state->>'stage' in ('tray_not_received','tray_result_missing')
$$;

create function smart_bin_private.recover_tray(target uuid, submit_review boolean) returns jsonb
language plpgsql set search_path='' as $$
declare cust uuid; s public.qr_code_session; cap smart_bin_private.station_command; tray smart_bin_private.station_command;
  state jsonb; d public.disposal_record;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    return jsonb_build_object('ok',false,'code','session_unavailable'); end if;
  if submit_review then perform pg_advisory_xact_lock(735031); end if;
  select customer_id into cust from public.customer where user_id=auth.uid();
  perform smart_bin_private.lock_customer(cust);
  select * into s from public.qr_code_session where qr_session_id=target and customer_id=cust
    and not is_demo and session_status='used' and verified_device_id is not null for update;
  if not found then return jsonb_build_object('ok',false,'code','session_unavailable'); end if;
  state:=smart_bin_private.station_snapshot(s,false);
  if submit_review and state->>'stage' in ('mouse_pending','mouse_rewarded','mouse_rejected','review_pending','review_approved','review_rejected','tray_opened') then
    return state; -- a late device result or an earlier submission already completed it
  elsif not submit_review and state->>'stage'='tray_attempt_ended' then return state;
  elsif (submit_review and state->>'stage'<>'tray_result_missing')
    or (not submit_review and state->>'stage'<>'tray_not_received') then
    return jsonb_build_object('ok',false,'code','invalid_stage','stage',state->>'stage');
  end if;
  if submit_review then
    select * into tray from smart_bin_private.station_command where qr_session_id=target and kind='open_tray';
    select * into cap from smart_bin_private.station_command where qr_session_id=target and kind='capture'
      order by created_at desc,command_id desc limit 1;
    if cap.succeeded is not true or cap.finished_at>tray.created_at or
      smart_bin_private.tray_recognition_stage(s.declared_category,cap.recognition) is distinct from 'item_matched' then
      return jsonb_build_object('ok',false,'code','invalid_stage'); end if;
    insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,
        disposed_at,recorded_by_device_id,device_event_id)
      values(cust,s.bin_code,target,s.declared_category,'pending',tray.claimed_at,s.verified_device_id,tray.command_id)
      returning * into d;
    insert into smart_bin_private.ai_recognition(disposal_id,detected_item,confidence_score,recognition_status,
        pending_reason,recognized_at,capture_command_id,after_outcome)
      values(d.disposal_id,s.declared_category,round(100*(cap.recognition->>'confidence')::numeric,2),
        'manual_review','tray_result_missing',cap.finished_at,cap.command_id,'uncertain');
  end if;
  update public.qr_code_session set closed_at=coalesce(closed_at,clock_timestamp()),failure_reason=
    case when submit_review then 'tray_result_review' else 'tray_not_received_ended' end
    where qr_session_id=target returning * into s;
  return smart_bin_private.station_snapshot(s,false);
end $$;
create function public.end_unreceived_tray_attempt(p_qr_session_id uuid) returns jsonb
language sql security definer set search_path='' as $$ select smart_bin_private.recover_tray(p_qr_session_id,false) $$;
create function public.submit_tray_result_review(p_qr_session_id uuid) returns jsonb
language sql security definer set search_path='' as $$ select smart_bin_private.recover_tray(p_qr_session_id,true) $$;

-- Reuse the station's full validation, including device authentication, command
-- identity, JPEG bounds and the reward -> device -> customer -> QR lock order.
-- A late valid result can complete the evidence on a customer-submitted case.
-- It cannot change the review decision or credit the wallet.
alter function public.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text,boolean) set schema smart_bin_private;
revoke all on function smart_bin_private.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text,boolean)
  from public,anon,authenticated,service_role;
create function public.smart_bin_mouse_drop_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_command_id uuid,p_capture_id uuid,p_outcome text,p_photo_base64 text default null,p_cycle_confirmed boolean default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; s public.qr_code_session; d_id uuid;
begin
  result:=smart_bin_private.smart_bin_mouse_drop_result(p_device_id,p_device_secret,p_qr_session_id,
    p_command_id,p_capture_id,p_outcome,p_photo_base64,p_cycle_confirmed);
  if result->>'code' is distinct from 'result_conflict' and (result->>'replayed') is distinct from 'true' then return result; end if;
  select q.* into s from public.qr_code_session q where q.qr_session_id=p_qr_session_id and
    q.verified_device_id=p_device_id and q.failure_reason='tray_result_review' and q.declared_category='computer_mouse';
  if not found then return result; end if;
  select d.disposal_id into d_id from public.disposal_record d join smart_bin_private.ai_recognition r using(disposal_id)
    where d.qr_session_id=s.qr_session_id and d.device_event_id=p_command_id
      and d.recorded_by_device_id=p_device_id and r.capture_command_id=p_capture_id;
  if not found then return result; end if;
  update smart_bin_private.station_command set succeeded=coalesce(p_cycle_confirmed,p_photo_base64 is not null),
    finished_at=clock_timestamp() where command_id=p_command_id and qr_session_id=s.qr_session_id
      and kind='open_tray' and claimed_at is not null and finished_at is null;
  if not found then return result; end if;
  update smart_bin_private.ai_recognition set after_photo=decode(p_photo_base64,'base64'),
    after_outcome=p_outcome,cycle_confirmed=p_cycle_confirmed where disposal_id=d_id;
  return smart_bin_private.station_snapshot(s,false)||jsonb_build_object('replayed',false);
end $$;

-- New-format non-mouse hardware reports only a boolean ACK. Preserve it on
-- the review case without converting a physical acknowledgement into a reward.
alter function public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) set schema smart_bin_private;
revoke all on function smart_bin_private.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb)
  from public,anon,authenticated,service_role;
alter function smart_bin_private.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) rename to station_result_with_recognition;
create function public.smart_bin_station_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_command_id uuid,p_success boolean,p_photo_base64 text default null,p_recognition jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare response jsonb; d_id uuid;
begin
  response:=smart_bin_private.station_result_with_recognition(p_device_id,p_device_secret,p_qr_session_id,
    p_command_id,p_success,p_photo_base64,p_recognition);
  if response->>'code' is distinct from 'session_closed' or p_photo_base64 is not null or p_recognition is not null then return response; end if;
  select d.disposal_id into d_id from public.disposal_record d join public.qr_code_session s using(qr_session_id)
    where s.qr_session_id=p_qr_session_id and s.verified_device_id=p_device_id and d.recorded_by_device_id=p_device_id
    and d.device_event_id=p_command_id and s.failure_reason='tray_result_review' and s.declared_category='phone_charger';
  if not found then return response; end if;
  update smart_bin_private.station_command set finished_at=clock_timestamp(),succeeded=p_success
    where command_id=p_command_id and qr_session_id=p_qr_session_id and kind='open_tray' and claimed_at is not null and finished_at is null;
  if not found then return response; end if;
  update smart_bin_private.ai_recognition set cycle_confirmed=p_success where disposal_id=d_id;
  return jsonb_build_object('ok',true,'replayed',false);
end $$;

alter table smart_bin_private.ai_recognition drop constraint sb_mouse_credit_evidence;
alter table smart_bin_private.ai_recognition add constraint sb_mouse_credit_evidence check(
  (recognition_status='accepted' and detected_item='computer_mouse')=(credited_basis is not null)
  and (credited_basis is distinct from 'tray_empty' or after_outcome='empty')
  and (credited_basis is distinct from 'demo_cycle' or cycle_confirmed is true)
  and (credited_basis is distinct from 'admin_review' or reviewed_by is not null)
  and (recognition_status<>'accepted' or (pending_reason is null and (detected_item='computer_mouse' or reviewed_by is not null))));

create or replace function public.admin_mouse_review_detail(p_disposal_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501';
  end if;
  select jsonb_build_object('disposal_id',d.disposal_id,'item_type',d.item_type,'disposal_status',d.disposal_status,
    'pending_reason',r.pending_reason,'review_note',r.review_note,'reviewed_at',r.reviewed_at,'reviewed_by',r.reviewed_by,
    'after_outcome',r.after_outcome,'cycle_confirmed',r.cycle_confirmed,'credited_basis',r.credited_basis,
    'before_photo_base64',replace(encode(c.photo,'base64'),chr(10),''),
    'after_photo_base64',replace(encode(r.after_photo,'base64'),chr(10),''),
    'recheck_photo_base64',replace(encode(re.photo,'base64'),chr(10),''),
    'points',coalesce(t.points,0))
  into result from public.disposal_record d join smart_bin_private.ai_recognition r using(disposal_id)
    join smart_bin_private.station_command c on c.command_id=r.capture_command_id
    left join smart_bin_private.mouse_rephoto re using(disposal_id)
    left join public.reward_transaction t on t.source_type='smart_bin_disposal' and t.source_id=d.disposal_id and t.transaction_type='earn'
  where d.disposal_id=p_disposal_id and not d.is_demo and d.item_type in ('computer_mouse','phone_charger');
  if not found then raise exception 'Disposal review not found.' using errcode='P0002'; end if;
  return result;
end $$;

create or replace function public.admin_decide_mouse_review(p_disposal_id uuid,p_decision text,p_reason text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare admin_id uuid:=auth.uid(); d public.disposal_record; r smart_bin_private.ai_recognition;
  note text:=nullif(btrim(p_reason,E' \t\n\r'),''); stamp timestamptz;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501'; end if;
  if p_decision is null or p_decision not in ('approve','reject') or length(note)>500 or (p_decision='reject' and note is null) then
    raise exception 'Rejection requires a reason of 1 to 500 characters.' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(735031);
  perform 1 from public.profiles where id=admin_id and role='admin' and status='active' and deleted_at is null for share;
  if not found then raise exception 'Active administrator required.' using errcode='42501'; end if;
  select * into d from public.disposal_record where disposal_id=p_disposal_id and item_type in ('computer_mouse','phone_charger') and not is_demo for update;
  select * into r from smart_bin_private.ai_recognition where disposal_id=d.disposal_id for update;
  if not found then raise exception 'Disposal review not found.' using errcode='P0002'; end if;
  if r.reviewed_at is not null then
    if ((p_decision='approve' and d.disposal_status='accepted') or (p_decision='reject' and d.disposal_status='rejected'))
        and r.review_note is not distinct from note then return public.admin_mouse_review_detail(d.disposal_id); end if;
    raise exception 'A decision has already been recorded. Reload the review.' using errcode='40001';
  end if;
  if d.disposal_status<>'pending' or r.recognition_status<>'manual_review' then
    raise exception 'Only a pending disposal can be reviewed.' using errcode='55000'; end if;
  stamp:=clock_timestamp();
  if p_decision='approve' then
    if d.item_type='computer_mouse' and not smart_bin_private.credit_mouse_hundred(d,least(d.disposed_at,transaction_timestamp())) then
      raise exception 'The account or its 100-point mouse reward rule is unavailable. The disposal remains pending.' using errcode='55000';
    end if;
    update public.disposal_record set disposal_status='accepted', verified_at=stamp where disposal_id=d.disposal_id;
  else
    update public.disposal_record set disposal_status='rejected',verified_at=null where disposal_id=d.disposal_id;
  end if;
  update smart_bin_private.ai_recognition set reviewed_by=admin_id,reviewed_at=stamp,review_note=note,
    recognition_status=case when p_decision='approve' then 'accepted' else 'rejected' end,
    credited_basis=case when p_decision='approve' and d.item_type='computer_mouse' then 'admin_review' end,pending_reason=null where disposal_id=d.disposal_id;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
    values(admin_id,'admin',case d.item_type when 'computer_mouse' then 'smart_bin.mouse_review' else 'smart_bin.tray_review' end,
      'disposal_record',d.disposal_id::text,'Decided Smart Bin disposal review',
      jsonb_build_object('decision',p_decision,'previous_reason',r.pending_reason,'reason',note,
        'points',case when p_decision='approve' and d.item_type='computer_mouse' then 100 else 0 end));
  return public.admin_mouse_review_detail(d.disposal_id);
end $$;


revoke all on function smart_bin_private.station_snapshot(public.qr_code_session,boolean),
  smart_bin_private.recover_tray(uuid,boolean) from public,anon,authenticated,service_role;
revoke all on function public.smart_bin_station_claim(uuid,text,uuid),
  public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb),
  public.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text,boolean),
  public.my_smart_bin_tray_recoveries(), public.end_unreceived_tray_attempt(uuid),public.submit_tray_result_review(uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.smart_bin_station_claim(uuid,text,uuid),
  public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb),
  public.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text,boolean) to service_role;
grant execute on function public.my_smart_bin_tray_recoveries(), public.end_unreceived_tray_attempt(uuid),
  public.submit_tray_result_review(uuid) to authenticated;
notify pgrst,'reload schema';
commit;

