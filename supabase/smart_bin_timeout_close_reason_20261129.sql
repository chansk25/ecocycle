-- Preserve the public timeout reason when the door closes during finishing grace.
begin;
set local lock_timeout = '8s';
set local statement_timeout = '30s';

create or replace function smart_bin_private.intake_closed_after_countdown(s public.qr_code_session)
returns boolean language sql stable set search_path='' as $$
  select s.failure_reason='intake_ended' and s.verified_at is not null
    and exists(
      select 1 from smart_bin_private.station_command c
      where c.qr_session_id=s.qr_session_id and c.kind='end_intake'
        and c.succeeded is true and c.finished_at=s.closed_at
        and c.created_at>=least(s.verified_at+interval '5 minutes',s.evidence_deadline)
    )
$$;

revoke all on function smart_bin_private.intake_closed_after_countdown(public.qr_code_session)
  from public,anon,authenticated,service_role;

create or replace function smart_bin_private.record_customer_ended_disposal() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if not exists(select 1 from smart_bin_private.station_command c
      where c.qr_session_id=new.qr_session_id and c.kind='open_tray' and c.claimed_at is not null) then
    insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,
        disposed_at,recorded_by_device_id,device_event_id)
      values(new.customer_id,new.bin_code,new.qr_session_id,coalesce(new.declared_category,'unclassified'),
        'rejected',new.closed_at,new.verified_device_id,new.qr_session_id)
      on conflict (qr_session_id) do nothing;

    -- The time of the user's close request distinguishes cancellation from
    -- cleanup after timeout, even if the station acknowledges it later.
    if smart_bin_private.intake_closed_after_countdown(new) then
      update public.qr_code_session set failure_reason='no_disposal_event'
        where qr_session_id=new.qr_session_id;
    end if;
  end if;
  return new;
end $$;

create or replace function smart_bin_private.station_snapshot(s public.qr_code_session,include_photo boolean)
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
        and kind='end_intake' and succeeded is true
        and (created_at>=s.closed_at or finished_at=s.closed_at)
      ) or exists(select 1 from smart_bin_private.event where qr_session_id=s.qr_session_id
        and event_type='intake.timeout_inspected') then 'intake_ended' else 'expired' end);
  end if;
  return smart_bin_private.station_snapshot_before_timeout(s,include_photo);
end $$;

create or replace function smart_bin_notification_private.qr_event()
returns trigger language plpgsql security definer set search_path='' as $$
declare person uuid;
begin
  if new.failure_reason is distinct from 'no_disposal_event'
     or old.failure_reason is not distinct from new.failure_reason
     or (old.failure_reason='intake_ended' and old.closed_at is not null) then return null; end if;
  select user_id into person from public.customer where customer_id=new.customer_id;
  perform smart_bin_notification_private.emit(person,'sb_deposit_missing',case when new.is_demo then 'Demo: deposit not detected' else 'Deposit not detected' end,
    'No deposit was recorded for your attempt at '||new.bin_code||'. Check your disposal activity before trying again.',
    'qr_session',new.qr_session_id,new.bin_code,'missing:'||new.qr_session_id);
  return null;
exception when others then raise warning 'Smart Bin QR notification unavailable.'; return null;
end $$;

-- Repair existing unsuccessful receipts with the same acknowledged command evidence.
update public.qr_code_session s set failure_reason='no_disposal_event'
where s.failure_reason='intake_ended' and s.session_status='used' and not s.is_demo
  and smart_bin_private.intake_closed_after_countdown(s)
  and exists(select 1 from public.disposal_record d where d.qr_session_id=s.qr_session_id
    and d.disposal_status='rejected' and d.device_event_id=s.qr_session_id)
  and not exists(select 1 from smart_bin_private.station_command c
    where c.qr_session_id=s.qr_session_id and c.kind='open_tray' and c.claimed_at is not null);

commit;
