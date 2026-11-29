-- Apply after the disposal timeout and finishing-window updates.
begin;
set local lock_timeout = '8s';
set local statement_timeout = '30s';

-- Timeout and manual-end records both use the session ID as their event key.
-- Only a timeout can enter timeout-door recovery.
create or replace function smart_bin_private.timeout_receipt(s public.qr_code_session) returns boolean
language sql set search_path='' as $$
  select s.failure_reason is not distinct from 'no_disposal_event'
    and exists(select 1 from public.disposal_record d where d.qr_session_id=s.qr_session_id
      and d.disposal_status='rejected' and d.device_event_id=s.qr_session_id)
$$;

create or replace function smart_bin_private.record_customer_ended_disposal() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  -- A claimed deposit must keep its device result or review outcome.
  if not exists(select 1 from smart_bin_private.station_command c
      where c.qr_session_id=new.qr_session_id and c.kind='open_tray' and c.claimed_at is not null) then
    insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,
        disposed_at,recorded_by_device_id,device_event_id)
      values(new.customer_id,new.bin_code,new.qr_session_id,coalesce(new.declared_category,'unclassified'),
        'rejected',new.closed_at,new.verified_device_id,new.qr_session_id)
      on conflict (qr_session_id) do nothing;
  end if;
  return new;
end $$;

revoke all on function smart_bin_private.record_customer_ended_disposal()
  from public,anon,authenticated,service_role;

drop trigger if exists sb_record_customer_ended_disposal on public.qr_code_session;
create trigger sb_record_customer_ended_disposal after update of failure_reason on public.qr_code_session
  for each row when (old.failure_reason is distinct from new.failure_reason
    and new.failure_reason in ('intake_ended','tray_not_received_ended')
    and new.session_status='used' and not new.is_demo and new.closed_at is not null
    and new.verified_at is not null and new.verified_device_id is not null)
  execute function smart_bin_private.record_customer_ended_disposal();

commit;
