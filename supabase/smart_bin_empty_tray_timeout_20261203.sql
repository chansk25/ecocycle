-- A successful empty scan already closed the intake for this attempt.
begin;
set local lock_timeout = '8s';
set local statement_timeout = '30s';

create or replace function smart_bin_private.latest_intake_capture_is_empty(p_session_id uuid)
returns boolean language sql stable set search_path='' as $$
  select coalesce((
    select c.kind='capture' and c.claimed_at is not null and c.finished_at is not null
      and c.succeeded is true and c.recognition->>'label'='empty_tray'
    from smart_bin_private.station_command c
    where c.qr_session_id=p_session_id
    order by c.created_at desc,c.command_id desc limit 1
  ),false)
  and exists (
    select 1 from smart_bin_private.station_command c
    where c.qr_session_id=p_session_id and c.kind='open_intake'
      and c.claimed_at is not null and c.succeeded is true
  )
$$;

create or replace function smart_bin_private.end_empty_capture_grace()
returns trigger language plpgsql set search_path='' as $$
begin
  -- Keep time to add an item before the public deadline. If a scan finished
  -- during grace, let the existing expiry path end the session on its next read.
  update public.qr_code_session q
    set evidence_deadline=greatest(q.verified_at+interval '5 minutes',new.finished_at)
    where q.qr_session_id=new.qr_session_id and q.session_status='used'
      and q.closed_at is null and not q.is_demo and q.verified_device_id is not null
      and q.evidence_deadline>greatest(q.verified_at+interval '5 minutes',new.finished_at)
      and smart_bin_private.latest_intake_capture_is_empty(q.qr_session_id);
  return new;
end $$;

drop trigger if exists end_empty_capture_grace on smart_bin_private.station_command;
create trigger end_empty_capture_grace
  after update of recognition on smart_bin_private.station_command
  for each row
  when (new.kind='capture' and new.recognition->>'label'='empty_tray'
    and old.recognition is distinct from new.recognition)
  execute function smart_bin_private.end_empty_capture_grace();

create or replace function smart_bin_private.timeout_holds_bin(s public.qr_code_session)
returns boolean language sql set search_path='' as $$
  select not s.is_demo and s.session_status='used' and s.verified_device_id is not null
    and s.evidence_deadline<=clock_timestamp()
    and (s.closed_at is null or (s.failure_reason='no_disposal_event' and smart_bin_private.timeout_receipt(s)))
    and exists(select 1 from smart_bin_private.station_command
      where qr_session_id=s.qr_session_id and kind='open_intake' and claimed_at is not null)
    and not smart_bin_private.latest_intake_capture_is_empty(s.qr_session_id)
    and not exists(select 1 from smart_bin_private.station_command
      where qr_session_id=s.qr_session_id and
        ((kind='open_tray' and claimed_at is not null) or (kind='end_intake' and succeeded is true)))
    and not exists(select 1 from smart_bin_private.event
      where qr_session_id=s.qr_session_id and event_type='intake.timeout_inspected')
$$;

revoke all on function smart_bin_private.latest_intake_capture_is_empty(uuid),
  smart_bin_private.end_empty_capture_grace() from public,anon,authenticated,service_role;

commit;
