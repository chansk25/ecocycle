-- Customer-declared e-waste category for real Smart Bin QR sessions.
-- Apply after smart_bin_station_20261121.sql.
begin;

alter table public.qr_code_session add column declared_category text
  constraint sb_qr_declared_category check (declared_category in ('computer_mouse', 'phone_charger'));

comment on column public.qr_code_session.declared_category is
  'Customer selection at hardware QR issue time. Historical and simulated sessions can have no declaration.';

create function smart_bin_private.guard_qr_declaration() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if not new.is_demo and new.declared_category is null then
      raise exception 'A new hardware QR must declare an item category.' using errcode = '23514';
    end if;
  elsif new.declared_category is distinct from old.declared_category then
    raise exception 'A QR declaration cannot change after issue.' using errcode = '23514';
  end if;
  return new;
end $$;

revoke all on function smart_bin_private.guard_qr_declaration() from public, anon, authenticated, service_role;
create trigger sb_guard_qr_declaration before insert or update of declared_category on public.qr_code_session
  for each row execute function smart_bin_private.guard_qr_declaration();

-- The previous app has no category picker. Existing issued QR codes keep working.
create or replace function public.create_smart_bin_qr_session(p_bin_code text) returns jsonb
language plpgsql set search_path = '' as $$
begin
  raise exception 'Update EcoCycle and choose an e-waste category before generating a QR.' using errcode = '22023';
end $$;

create or replace function public.create_smart_bin_qr_session(p_bin_code text, p_declared_category text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_customer uuid; v_secret text; s public.qr_code_session; v_now timestamptz;
begin
  select customer_id into v_customer from public.customer where user_id = auth.uid();
  perform smart_bin_private.lock_customer(v_customer);
  if p_declared_category is null or p_declared_category not in ('computer_mouse', 'phone_charger') then
    raise exception 'Choose Computer mouse or Phone charger before generating a QR.' using errcode = '22023';
  end if;
  perform smart_bin_private.lock_available_bin(p_bin_code);
  v_now := clock_timestamp();
  if exists (select 1 from public.qr_code_session where customer_id = v_customer
      and created_at > v_now - interval '5 seconds') or
    (select count(*) from public.qr_code_session where customer_id = v_customer
      and created_at > v_now - interval '1 hour') >= 30 then
    raise exception 'QR creation rate limit reached. Try again later.';
  end if;
  if exists (select 1 from public.qr_code_session where session_status = 'used'
      and closed_at is null and evidence_deadline > v_now
      and (customer_id = v_customer or bin_code = p_bin_code)) then
    raise exception 'A disposal is already in progress.';
  end if;
  update public.qr_code_session set session_status = case when expired_at <= v_now then 'expired' else 'failed' end,
    closed_at = v_now, failure_reason = case when expired_at <= v_now then 'expired' else 'replaced' end
    where customer_id = v_customer and session_status = 'active';
  v_secret := smart_bin_private.new_secret();
  insert into public.qr_code_session(customer_id, bin_code, created_at, expired_at, declared_category)
    values(v_customer, p_bin_code, v_now, v_now + interval '120 seconds', p_declared_category) returning * into s;
  insert into smart_bin_private.session_secret values(s.qr_session_id, smart_bin_private.hash_secret(v_secret));
  insert into smart_bin_private.event(event_type, qr_session_id, actor_id)
    values('qr.created', s.qr_session_id, auth.uid());
  return jsonb_build_object('qr_session_id', s.qr_session_id, 'bin_code', s.bin_code,
    'declared_category', s.declared_category, 'session_status', s.session_status, 'created_at', s.created_at, 'expired_at', s.expired_at,
    'server_time', v_now, 'qr_payload', 'ecocycle:disposal:v1:' || s.qr_session_id || ':' || v_secret);
end $$;

create or replace function public.verify_smart_bin_qr_session(
  p_device_id uuid, p_device_secret text, p_qr_session_id uuid, p_token text, p_request_id uuid
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare a jsonb; s public.qr_code_session; v_bin text; v_customer uuid; v_now timestamptz;
begin
  a := smart_bin_private.authenticate_device(p_device_id, p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  v_bin := (a->>'bin_code');
  if p_request_id is null or p_token is null or p_token !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('ok', false, 'code', 'invalid_qr');
  end if;
  -- Authenticate the bearer token before disclosing any session state.
  select s0.customer_id into v_customer from public.qr_code_session s0
    join smart_bin_private.session_secret k using(qr_session_id)
    where s0.qr_session_id = p_qr_session_id and s0.bin_code = v_bin
      and k.token_hash = smart_bin_private.hash_secret(p_token);
  if not found then
    insert into smart_bin_private.event(event_type, device_id) values('qr.invalid', p_device_id);
    return jsonb_build_object('ok', false, 'code', 'invalid_qr');
  end if;
  begin
    perform smart_bin_private.lock_customer(v_customer);
    perform smart_bin_private.lock_available_bin(v_bin);
  exception when sqlstate '42501' then return jsonb_build_object('ok', false, 'code', 'account_inactive');
    when raise_exception then return jsonb_build_object('ok', false, 'code', 'bin_unavailable');
  end;
  select * into s from public.qr_code_session where qr_session_id = p_qr_session_id for update;
  -- now() is transaction-start time; it can predate a wait for a row lock.
  v_now := clock_timestamp();
  if s.session_status = 'used' then
    if s.verified_device_id = p_device_id and s.verification_request_id = p_request_id then
      if s.closed_at is not null or s.evidence_deadline <= v_now then
        return jsonb_build_object('ok', false, 'code', 'session_closed');
      end if;
      return jsonb_build_object('ok', true, 'code', 'already_verified', 'qr_session_id', s.qr_session_id,
        'declared_category', s.declared_category, 'actuate', false, 'replayed', true, 'recovery_action', 'abort_then_new_qr', 'evidence_deadline', s.evidence_deadline);
    end if;
    return jsonb_build_object('ok', false, 'code', 'already_used');
  end if;
  if s.session_status <> 'active' then return jsonb_build_object('ok', false, 'code', 'session_unavailable'); end if;
  if s.expired_at <= v_now then
    update public.qr_code_session set session_status = 'expired', closed_at = v_now, failure_reason = 'expired'
      where qr_session_id = p_qr_session_id;
    return jsonb_build_object('ok', false, 'code', 'expired');
  end if;
  if exists(select 1 from public.qr_code_session where verified_device_id = p_device_id
      and verification_request_id = p_request_id) then
    return jsonb_build_object('ok', false, 'code', 'request_conflict');
  end if;
  if exists(select 1 from public.qr_code_session where session_status = 'used'
      and closed_at is null and evidence_deadline > v_now and (bin_code = v_bin or customer_id = v_customer)) then
    return jsonb_build_object('ok', false, 'code', 'busy');
  end if;
  update public.qr_code_session set session_status = 'used', verified_at = v_now,
    verified_device_id = p_device_id, verification_request_id = p_request_id,
    evidence_deadline = v_now + interval '5 minutes' where qr_session_id = p_qr_session_id;
  insert into smart_bin_private.event(event_type, qr_session_id, device_id)
    values('qr.verified', p_qr_session_id, p_device_id);
  return jsonb_build_object('ok', true, 'code', 'verified', 'qr_session_id', p_qr_session_id,
    'declared_category', s.declared_category, 'actuate', true, 'replayed', false, 'evidence_deadline', v_now + interval '5 minutes');
end $$;

-- Changing an existing function preserves its grants. Limit the new issue signature as well.
revoke all on function public.create_smart_bin_qr_session(text,text) from public, anon, authenticated, service_role;
grant execute on function public.create_smart_bin_qr_session(text,text) to authenticated;

notify pgrst, 'reload schema';
commit;
