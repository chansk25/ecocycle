begin;

alter table smart_bin_private.device
  add column if not exists telemetry_distance_cm numeric
    check (telemetry_distance_cm between 2 and 400);

-- Keep the distance and computed fill percentage together under the same
-- device lock and sequence. Existing devices report only the percentage.
create or replace function public.smart_bin_device_telemetry(
  p_device_id uuid, p_device_secret text, p_sequence bigint,
  p_fill_level numeric, p_sampled_at timestamptz, p_distance_cm numeric
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  a jsonb;
  d smart_bin_private.device;
  v_now timestamptz;
  v_status text;
begin
  a := smart_bin_private.authenticate_device(p_device_id, p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  select * into d from smart_bin_private.device where device_id = p_device_id;
  if p_sequence is null or p_sequence not between 0 and 9007199254740991
    or p_fill_level is null or p_fill_level not between 0 and 100
    or p_sampled_at is null or p_distance_cm not between 2 and 400 then
    return jsonb_build_object('ok', false, 'code', 'invalid_telemetry');
  end if;
  if p_sequence = d.telemetry_sequence then
    if p_fill_level is distinct from d.telemetry_fill_level
      or p_sampled_at is distinct from d.telemetry_sampled_at
      or p_distance_cm is distinct from d.telemetry_distance_cm then
      return jsonb_build_object('ok', false, 'code', 'telemetry_conflict');
    end if;
    return jsonb_build_object('ok', true, 'replayed', true);
  end if;
  if p_sequence < d.telemetry_sequence then
    return jsonb_build_object('ok', false, 'code', 'stale_telemetry');
  end if;
  perform 1 from public.smart_bin where bin_code = d.bin_code for update;
  v_now := clock_timestamp();
  if p_sampled_at < v_now - interval '60 seconds' or p_sampled_at > v_now + interval '5 seconds'
    or p_sampled_at < d.telemetry_sampled_at then
    return jsonb_build_object('ok', false, 'code', 'stale_telemetry');
  end if;
  update public.smart_bin set fill_level = p_fill_level,
    status = case when status = 'unavailable' then 'unavailable'
      when p_fill_level >= 90 then 'full' when p_fill_level >= 70 then 'almost_full' else 'normal' end,
    last_updated = v_now where bin_code = d.bin_code returning status into v_status;
  update smart_bin_private.device set telemetry_sequence = p_sequence,
    telemetry_fill_level = p_fill_level, telemetry_sampled_at = p_sampled_at,
    telemetry_distance_cm = p_distance_cm, last_seen_at = v_now where device_id = p_device_id;
  return jsonb_build_object('ok', true, 'replayed', false, 'status', v_status, 'last_updated', v_now);
end $$;

create or replace function public.smart_bin_device_telemetry(
  p_device_id uuid, p_device_secret text, p_sequence bigint,
  p_fill_level numeric, p_sampled_at timestamptz
) returns jsonb language sql security definer set search_path = '' as $$
  select public.smart_bin_device_telemetry(p_device_id, p_device_secret, p_sequence,
    p_fill_level, p_sampled_at, null::numeric);
$$;

revoke all on function public.smart_bin_device_telemetry(uuid,text,bigint,numeric,timestamptz,numeric)
  from public, anon, authenticated;
grant execute on function public.smart_bin_device_telemetry(uuid,text,bigint,numeric,timestamptz,numeric)
  to service_role;

notify pgrst, 'reload schema';
commit;
