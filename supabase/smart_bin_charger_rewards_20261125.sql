-- Apply after smart_bin_charger_history_20261124.sql.
-- Only a new accepted physical charger receipt can award points.
begin;
set local lock_timeout='8s';
set local statement_timeout='30s';

create or replace function smart_bin_private.record_confirmed_charger(p_tray_id uuid) returns uuid
language plpgsql set search_path='' as $$
declare s public.qr_code_session; tray smart_bin_private.station_command;
  capture smart_bin_private.station_command; existing public.disposal_record; receipt uuid; rate_at timestamptz;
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
  rate_at:=least(tray.finished_at,transaction_timestamp());
  if reward_private.eligible(s.customer_id) and exists(
    select 1 from public.reward_rule
    where source_type='smart_bin_disposal' and item_category='phone_charger'
      and is_active and effective_from<=rate_at
      and (effective_to is null or rate_at<effective_to)
  ) then
    perform reward_private.post_verified_earn(s.customer_id,'smart_bin_disposal',receipt,
      'phone_charger',rate_at,null,'smart-bin-charger:'||receipt);
  end if;
  return receipt;
end $$;

-- Keep the same Edge/device API. Authentication, late review handling, command
-- ownership, idempotency, and evidence validation run before recording history.
create or replace function public.smart_bin_station_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,p_command_id uuid,
  p_success boolean,p_photo_base64 text default null,p_recognition jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; receipt uuid; awarded integer;
begin
  -- Take the wallet lock before the station can lock the QR session.
  if p_success and p_photo_base64 is null and exists(
    select 1 from public.qr_code_session
    where qr_session_id=p_qr_session_id and declared_category='phone_charger' and not is_demo
  ) then
    perform pg_advisory_xact_lock(735031);
  end if;
  result:=smart_bin_private.station_result_before_charger_history(p_device_id,p_device_secret,p_qr_session_id,p_command_id,
                                                                   p_success,p_photo_base64,p_recognition);
  if result->>'ok'='true' and p_success and p_photo_base64 is null then
    receipt:=smart_bin_private.record_confirmed_charger(p_command_id);
    if receipt is not null then
      select points into awarded from public.reward_transaction
      where source_type='smart_bin_disposal' and source_id=receipt and transaction_type='earn';
      return result||jsonb_build_object('disposal_id',receipt,'points',coalesce(awarded,0));
    end if;
  end if;
  return result;
end $$;

create or replace function smart_bin_private.station_snapshot(s public.qr_code_session,include_photo boolean)
returns jsonb language plpgsql set search_path='' as $$
declare result jsonb; receipt uuid; awarded integer;
begin
  result:=smart_bin_private.station_snapshot_before_charger_history(s,include_photo);
  if s.declared_category='phone_charger' and result->>'stage'='tray_opened' then
    select d.disposal_id into receipt from public.disposal_record d
      where d.qr_session_id=s.qr_session_id and d.item_type='phone_charger' and not d.is_demo and d.disposal_status='accepted';
    if found then
      select points into awarded from public.reward_transaction
      where source_type='smart_bin_disposal' and source_id=receipt and transaction_type='earn';
      return result||jsonb_build_object('disposal_id',receipt,'points',coalesce(awarded,0));
    end if;
  end if;
  return result;
end $$;

notify pgrst,'reload schema';
commit;
