-- One-time recovery. Run only after the owner checks the physical bin and approves.
begin;
set local lock_timeout='5s';
set local statement_timeout='15s';

do $$
declare
  target_session constant uuid := 'c24ca356-a27b-4436-af23-41b1385fe3f6';
  target_command constant uuid := 'da804677-8673-40ec-b763-005e81f623e3';
  old_command smart_bin_private.station_command;
  new_command smart_bin_private.station_command;
begin
  perform 1 from public.qr_code_session
    where qr_session_id=target_session and bin_code='SB-ABC-003'
      and not is_demo and session_status='used' and closed_at is not null
      and failure_reason='no_disposal_event' and evidence_deadline<=clock_timestamp()
    for update;
  if not found or exists(select 1 from public.disposal_record where qr_session_id=target_session) then
    raise exception 'Disposal session changed. Recheck before reconciling.';
  end if;

  select * into old_command from smart_bin_private.station_command
    where command_id=target_command and qr_session_id=target_session
      and kind='open_intake' and claimed_at is not null and expires_at<=clock_timestamp()
      and finished_at is null and succeeded is null for update;
  if not found then raise exception 'Intake command changed. Recheck before reconciling.'; end if;

  update smart_bin_private.station_command set succeeded=false,finished_at=clock_timestamp()
    where command_id=target_command returning * into new_command;
  if not found or new_command.succeeded is distinct from false or new_command.finished_at is null then
    raise exception 'Intake reconciliation did not complete.';
  end if;

  insert into public.audit_log(action,target_type,target_id,summary,details)
    values('smart_bin.intake_timeout_reconciled','smart_bin','SB-ABC-003',
      'Expired intake command closed after operator inspection',
      jsonb_build_object('qr_session_id',target_session,'command_id',target_command,
        'reason','expired_without_device_result','operator_confirmed_stopped_closed_and_empty',true,
        'claimed_at',old_command.claimed_at,'expired_at',old_command.expires_at,
        'reconciled_at',new_command.finished_at));
end $$;
commit;
