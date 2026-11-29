-- Apply after the intake-door protocol migration.
begin;
set local lock_timeout = '8s';

create unique index if not exists sb_cancelled_qr_scan_once
  on smart_bin_private.event(qr_session_id)
  where event_type = 'qr.cancelled_scan';

create or replace function smart_bin_private.verify_intake_protocol(
  p_device_id uuid, p_device_secret text, p_qr_session_id uuid,
  p_token text, p_request_id uuid, intake boolean
) returns jsonb language plpgsql set search_path = '' as $$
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
  elsif response->>'code'='session_unavailable' then
    -- This response follows verification of the station, QR secret and assigned bin.
    insert into smart_bin_private.event(event_type, qr_session_id, device_id)
      select 'qr.cancelled_scan', s.qr_session_id, p_device_id
      from public.qr_code_session s
      where s.qr_session_id=p_qr_session_id and not s.is_demo
        and s.session_status='failed' and s.failure_reason='cancelled'
      on conflict (qr_session_id) where event_type='qr.cancelled_scan' do nothing;
  end if;
  return response;
end $$;

create or replace function public.my_cancelled_smart_bin_qr_scanned(p_qr_session_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.qr_code_session s
    join public.customer c using (customer_id)
    join smart_bin_private.event e using (qr_session_id)
    where s.qr_session_id=p_qr_session_id and not s.is_demo
      and s.session_status='failed' and s.failure_reason='cancelled'
      and c.user_id=auth.uid() and c.customer_status='active'
      and public.current_app_role()='customer'
      and e.event_type='qr.cancelled_scan'
  );
$$;
revoke all on function public.my_cancelled_smart_bin_qr_scanned(uuid) from public,anon,authenticated,service_role;
grant execute on function public.my_cancelled_smart_bin_qr_scanned(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;
