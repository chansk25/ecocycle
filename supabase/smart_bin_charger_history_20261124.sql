-- Apply after smart_bin_intake_door_20261123.sql.
begin;
set local lock_timeout='8s';

alter table smart_bin_private.ai_recognition drop constraint sb_mouse_credit_evidence;
alter table smart_bin_private.ai_recognition add constraint sb_mouse_credit_evidence check (
  (recognition_status='accepted' and detected_item='computer_mouse')=(credited_basis is not null)
  and (credited_basis is distinct from 'tray_empty' or after_outcome='empty')
  and (credited_basis is distinct from 'demo_cycle' or cycle_confirmed is true)
  and (credited_basis is distinct from 'admin_review' or reviewed_by is not null)
  and (recognition_status<>'accepted' or (pending_reason is null and
    (detected_item='computer_mouse' or reviewed_by is not null or (detected_item='phone_charger' and cycle_confirmed is true)))));

-- Also usable by the database owner for a specific historical command. All
-- ownership, dates and evidence come from the original authenticated visit.
create function smart_bin_private.record_confirmed_charger(p_tray_id uuid) returns uuid
language plpgsql set search_path='' as $$
declare s public.qr_code_session; tray smart_bin_private.station_command;
  capture smart_bin_private.station_command; existing public.disposal_record; receipt uuid;
begin
  select q.* into s from public.qr_code_session q
    join smart_bin_private.station_command t using(qr_session_id)
    where t.command_id=p_tray_id and t.kind='open_tray' and t.succeeded is true
      and q.session_status='used' and not q.is_demo and q.declared_category='phone_charger'
      and q.verified_device_id is not null and q.failure_reason is null
      and q.closed_at=t.finished_at and q.verified_at<=t.claimed_at
    for update of q;
  if not found then return null; end if;
  select * into strict tray from smart_bin_private.station_command where command_id=p_tray_id;
  -- An intake reopening (even one with a lost ACK) invalidates the old image.
  select * into capture from smart_bin_private.station_command c where c.qr_session_id=s.qr_session_id
    and (c.created_at,c.command_id)<(tray.created_at,tray.command_id)
    order by c.created_at desc,c.command_id desc limit 1;
  if not found or capture.kind<>'capture' or capture.succeeded is not true or capture.photo is null
    or capture.finished_at>tray.created_at
    or smart_bin_private.tray_recognition_stage(s.declared_category,capture.recognition) is distinct from 'item_matched'
  then return null; end if;

  select * into existing from public.disposal_record where qr_session_id=s.qr_session_id;
  if found then
    select existing.disposal_id into receipt from smart_bin_private.ai_recognition r
      where r.disposal_id=existing.disposal_id and r.capture_command_id=capture.command_id
        and existing.device_event_id=tray.command_id and existing.disposal_status='accepted'
        and r.detected_item='phone_charger' and r.cycle_confirmed is true and r.reviewed_by is null;
    return receipt;
  end if;
  insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,
                                    disposed_at,verified_at,recorded_by_device_id,device_event_id)
    values(s.customer_id,s.bin_code,s.qr_session_id,'phone_charger','accepted',
           tray.claimed_at,tray.finished_at,s.verified_device_id,tray.command_id) returning disposal_id into receipt;
  insert into smart_bin_private.ai_recognition(disposal_id,detected_item,confidence_score,recognition_status,
                                              recognized_at,capture_command_id,after_outcome,cycle_confirmed)
    values(receipt,'phone_charger',round(100*(capture.recognition->>'confidence')::numeric,2),'accepted',
           capture.finished_at,capture.command_id,'uncertain',true);
  return receipt;
end $$;

-- Keep the same Edge/device API. Authentication, late review handling, command
-- ownership, idempotency, and evidence validation run before recording history.
alter function public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) set schema smart_bin_private;
alter function smart_bin_private.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb)
  rename to station_result_before_charger_history;
create function public.smart_bin_station_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,p_command_id uuid,
  p_success boolean,p_photo_base64 text default null,p_recognition jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; receipt uuid;
begin
  result:=smart_bin_private.station_result_before_charger_history(p_device_id,p_device_secret,p_qr_session_id,p_command_id,
                                                                   p_success,p_photo_base64,p_recognition);
  if result->>'ok'='true' and p_success and p_photo_base64 is null then
    receipt:=smart_bin_private.record_confirmed_charger(p_command_id);
    if receipt is not null then return result||jsonb_build_object('disposal_id',receipt,'points',0); end if;
  end if;
  return result;
end $$;

alter function smart_bin_private.station_snapshot(public.qr_code_session,boolean) rename to station_snapshot_before_charger_history;
create function smart_bin_private.station_snapshot(s public.qr_code_session,include_photo boolean)
returns jsonb language plpgsql set search_path='' as $$
declare result jsonb; receipt uuid;
begin
  result:=smart_bin_private.station_snapshot_before_charger_history(s,include_photo);
  if s.declared_category='phone_charger' and result->>'stage'='tray_opened' then
    select d.disposal_id into receipt from public.disposal_record d
      where d.qr_session_id=s.qr_session_id and d.item_type='phone_charger' and not d.is_demo and d.disposal_status='accepted';
    if found then return result||jsonb_build_object('disposal_id',receipt,'points',0); end if;
  end if;
  return result;
end $$;

revoke all on function smart_bin_private.record_confirmed_charger(uuid),
  smart_bin_private.station_result_before_charger_history(uuid,text,uuid,uuid,boolean,text,jsonb),
  smart_bin_private.station_snapshot(public.qr_code_session,boolean),
  public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text,jsonb) to service_role;
notify pgrst,'reload schema';
commit;
