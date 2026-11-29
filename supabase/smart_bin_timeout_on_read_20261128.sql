-- Let the owner's status check close just that session at its evidence deadline.
-- The scheduled cleanup uses the same expiry rules for unattended sessions.
begin;
set local lock_timeout='8s';
set local statement_timeout='30s';

create or replace function smart_bin_private.expire_smart_bin_sessions(p_qr_session_id uuid)
returns void language plpgsql set search_path='' as $$
declare s public.qr_code_session; tray smart_bin_private.station_command;
  cap smart_bin_private.station_command; receipt uuid;
begin
  if p_qr_session_id is null then
    update public.qr_code_session
      set session_status='expired',closed_at=clock_timestamp(),failure_reason='expired'
      where session_status='active' and expired_at<=clock_timestamp();
  end if;
  for s in select * from public.qr_code_session
    where session_status='used' and closed_at is null and evidence_deadline<=clock_timestamp()
      and (p_qr_session_id is null or qr_session_id=p_qr_session_id)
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
revoke all on function smart_bin_private.expire_smart_bin_sessions(uuid) from public,anon,authenticated,service_role;

create or replace function public.expire_smart_bin_sessions() returns void
language sql security definer set search_path='' as $$
  select smart_bin_private.expire_smart_bin_sessions(null::uuid);
$$;

create or replace function smart_bin_private.station_state_before_timeout(p_qr_session_id uuid,p_include_photo boolean default true)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.qr_code_session;
begin
  select q.* into s from public.qr_code_session q
    join public.customer c on c.customer_id=q.customer_id
    join public.profiles p on p.id=c.user_id
    where q.qr_session_id=p_qr_session_id and c.user_id=auth.uid()
      and c.customer_status='active' and p.status='active' and p.role='customer'
      and not q.is_demo and q.session_status='used' and q.verified_device_id is not null;
  if not found then return jsonb_build_object('ok',false,'code','session_unavailable'); end if;
  if s.closed_at is null and s.evidence_deadline<=clock_timestamp() then
    perform smart_bin_private.expire_smart_bin_sessions(s.qr_session_id);
    select q.* into s from public.qr_code_session q
      where q.qr_session_id=p_qr_session_id and q.customer_id=s.customer_id;
    if not found then return jsonb_build_object('ok',false,'code','session_unavailable'); end if;
  end if;
  return smart_bin_private.station_snapshot(s,p_include_photo);
end $$;

commit;
