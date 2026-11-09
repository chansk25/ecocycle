-- Phase 2A: LOCAL IMPLEMENTATION; owner approval required before shared deployment.
-- Prerequisites: auth_setup.sql, profile_setup.sql, and the existing dictionary
-- bin_location / smart_bin tables. Does not run the legacy schema.sql or seed bins.
-- No reward tables, balances, acceptance functions, or hardware simulation hooks.
begin;

do $$ begin
  if to_regclass('public.bin_location') is null or to_regclass('public.smart_bin') is null then
    raise exception 'Install the dictionary bin_location and smart_bin tables first; do not substitute smart_bins.';
  end if;
end $$;

create schema if not exists smart_bin_private;
revoke all on schema smart_bin_private from public, anon, authenticated;

create table if not exists smart_bin_private.device (
  device_id uuid primary key default gen_random_uuid(),
  bin_id uuid not null references public.smart_bin(bin_id),
  label text not null check (length(label) between 1 and 80),
  secret_hash bytea not null check (octet_length(secret_hash) = 32),
  created_at timestamptz not null default now(),
  revoked_at timestamptz,
  last_seen_at timestamptz,
  window_started_at timestamptz not null default now(),
  request_count integer not null default 0 check (request_count >= 0)
);
alter table smart_bin_private.device add column if not exists telemetry_sequence bigint not null default -1;
alter table smart_bin_private.device add column if not exists telemetry_fill_level numeric;
alter table smart_bin_private.device add column if not exists telemetry_sampled_at timestamptz;
create unique index if not exists sb_one_device_per_bin
  on smart_bin_private.device(bin_id) where revoked_at is null;

create table if not exists public.qr_code_session (
  qr_session_id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customer(customer_id),
  bin_id uuid not null references public.smart_bin(bin_id),
  session_status varchar(30) not null default 'active'
    check (session_status in ('active','used','expired','failed')),
  expired_at timestamptz not null,
  created_at timestamptz not null default now(),
  verified_at timestamptz,
  verified_device_id uuid references smart_bin_private.device(device_id),
  verification_request_id uuid,
  evidence_deadline timestamptz,
  closed_at timestamptz,
  failure_reason text,
  unique(qr_session_id, customer_id, bin_id),
  unique(verified_device_id, verification_request_id),
  check (expired_at > created_at),
  check ((session_status = 'used') =
    (verified_at is not null and verified_device_id is not null
      and verification_request_id is not null and evidence_deadline is not null)),
  check (session_status = 'used' or (verified_at is null and verified_device_id is null
    and verification_request_id is null and evidence_deadline is null)),
  check (evidence_deadline is null or evidence_deadline > verified_at)
);
create unique index if not exists sb_one_active_qr_per_customer
  on public.qr_code_session(customer_id) where session_status = 'active';
create index if not exists sb_session_customer_history
  on public.qr_code_session(customer_id, created_at desc);
create index if not exists sb_session_bin_busy
  on public.qr_code_session(bin_id, evidence_deadline) where session_status = 'used' and closed_at is null;

create table if not exists smart_bin_private.session_secret (
  qr_session_id uuid primary key references public.qr_code_session(qr_session_id),
  token_hash bytea not null check (octet_length(token_hash) = 32)
);

create table if not exists public.disposal_record (
  disposal_id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customer(customer_id),
  bin_id uuid not null references public.smart_bin(bin_id),
  qr_session_id uuid not null unique,
  item_type varchar(100) not null default 'unclassified',
  disposal_status varchar(30) not null default 'pending'
    check (disposal_status in ('pending','accepted','rejected','reviewed')),
  disposed_at timestamptz not null default now(),
  recorded_by_device_id uuid not null references smart_bin_private.device(device_id),
  device_event_id uuid not null,
  verified_at timestamptz,
  unique(recorded_by_device_id, device_event_id),
  foreign key(qr_session_id, customer_id, bin_id)
    references public.qr_code_session(qr_session_id, customer_id, bin_id),
  check (length(trim(item_type)) > 0),
  check (disposal_status <> 'accepted' or (verified_at is not null and item_type <> 'unclassified')),
  check (disposal_status = 'accepted' or verified_at is null)
);
-- Tightening explicitly requested after review. Never fabricate sessions for
-- existing orphan rows: abort the transaction for owner-led reconciliation.
alter table public.disposal_record alter column qr_session_id set not null;
create index if not exists sb_disposal_customer_history
  on public.disposal_record(customer_id, disposed_at desc);
create index if not exists sb_disposal_review_queue
  on public.disposal_record(disposal_status, disposed_at);

-- Private, transactional security history: never stores QR tokens/device secrets.
create table if not exists smart_bin_private.event (
  event_id bigint generated always as identity primary key,
  event_type text not null,
  qr_session_id uuid,
  device_id uuid,
  actor_id uuid,
  occurred_at timestamptz not null default now()
);

alter table public.qr_code_session enable row level security;
alter table public.disposal_record enable row level security;
alter table smart_bin_private.device enable row level security;
alter table smart_bin_private.session_secret enable row level security;
alter table smart_bin_private.event enable row level security;
revoke all on public.qr_code_session, public.disposal_record from public, anon, authenticated;
revoke all on all tables in schema smart_bin_private from public, anon, authenticated;
revoke all on all sequences in schema smart_bin_private from public, anon, authenticated;
grant select on public.qr_code_session, public.disposal_record to authenticated;

drop policy if exists sb_session_read on public.qr_code_session;
create policy sb_session_read on public.qr_code_session for select to authenticated using (
  public.current_app_role() = 'admin' or
  (public.current_app_role() = 'customer' and exists (
    select 1 from public.customer c where c.customer_id = qr_code_session.customer_id
      and c.user_id = auth.uid() and c.customer_status = 'active'))
);
drop policy if exists sb_disposal_read on public.disposal_record;
create policy sb_disposal_read on public.disposal_record for select to authenticated using (
  public.current_app_role() = 'admin' or
  (public.current_app_role() = 'customer' and exists (
    select 1 from public.customer c where c.customer_id = disposal_record.customer_id
      and c.user_id = auth.uid() and c.customer_status = 'active'))
);

-- Two CSPRNG UUIDs supply 244 random bits, returned as 64 lowercase hex chars.
-- Built-in functions avoid depending on the installation schema of pgcrypto.
create or replace function smart_bin_private.new_secret() returns text
language sql volatile set search_path = '' as $$
  select replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
$$;
create or replace function smart_bin_private.hash_secret(p_secret text) returns bytea
language sql immutable strict set search_path = '' as $$
  select sha256(convert_to(p_secret, 'UTF8'));
$$;

-- Locks the profile before customer, matching existing account-management order.
create or replace function smart_bin_private.lock_customer(p_customer_id uuid) returns void
language plpgsql set search_path = '' as $$
declare v_user uuid;
begin
  select user_id into v_user from public.customer where customer_id = p_customer_id;
  perform 1 from public.profiles where id = v_user and role = 'customer' and status = 'active' for update;
  if not found then raise exception 'Active customer required.' using errcode = '42501'; end if;
  perform 1 from public.customer where customer_id = p_customer_id and customer_status = 'active' for update;
  if not found then raise exception 'Active customer required.' using errcode = '42501'; end if;
end $$;

-- Availability is checked at issuance and again when the scanner claims the QR.
-- Device heartbeat is independent of the user's manually tested fill updates.
create or replace function smart_bin_private.lock_available_bin(p_bin_id uuid) returns void
language plpgsql set search_path = '' as $$
declare b public.smart_bin; v_operating text;
begin
  select * into b from public.smart_bin where bin_id = p_bin_id for update;
  if not found then raise exception 'Bin unavailable.'; end if;
  select operating_status into v_operating from public.bin_location
    where location_id = b.location_id for share;
  if v_operating is distinct from 'active' or b.status not in ('normal','almost_full')
    or b.fill_level >= 90 or b.last_updated < clock_timestamp() - interval '5 minutes'
    or b.last_updated > clock_timestamp() + interval '5 seconds' then
    raise exception 'Bin unavailable or monitoring is stale.';
  end if;
  if not exists (select 1 from smart_bin_private.device where bin_id = p_bin_id
      and revoked_at is null and last_seen_at >= clock_timestamp() - interval '90 seconds'
      and telemetry_sequence >= 0 and telemetry_sampled_at >= clock_timestamp() - interval '5 minutes') then
    raise exception 'Bin device is offline.';
  end if;
end $$;

create or replace function public.create_smart_bin_qr_session(p_bin_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_customer uuid; v_secret text; s public.qr_code_session; v_now timestamptz;
begin
  select customer_id into v_customer from public.customer where user_id = auth.uid();
  perform smart_bin_private.lock_customer(v_customer);
  perform smart_bin_private.lock_available_bin(p_bin_id);
  v_now := clock_timestamp();
  if exists (select 1 from public.qr_code_session where customer_id = v_customer
      and created_at > v_now - interval '5 seconds') or
    (select count(*) from public.qr_code_session where customer_id = v_customer
      and created_at > v_now - interval '1 hour') >= 30 then
    raise exception 'QR creation rate limit reached. Try again later.';
  end if;
  if exists (select 1 from public.qr_code_session where session_status = 'used'
      and closed_at is null and evidence_deadline > v_now
      and (customer_id = v_customer or bin_id = p_bin_id)) then
    raise exception 'A disposal is already in progress.';
  end if;
  update public.qr_code_session set session_status = case when expired_at <= v_now then 'expired' else 'failed' end,
    closed_at = v_now, failure_reason = case when expired_at <= v_now then 'expired' else 'replaced' end
    where customer_id = v_customer and session_status = 'active';
  v_secret := smart_bin_private.new_secret();
  insert into public.qr_code_session(customer_id, bin_id, created_at, expired_at)
    values(v_customer, p_bin_id, v_now, v_now + interval '120 seconds') returning * into s;
  insert into smart_bin_private.session_secret values(s.qr_session_id, smart_bin_private.hash_secret(v_secret));
  insert into smart_bin_private.event(event_type, qr_session_id, actor_id)
    values('qr.created', s.qr_session_id, auth.uid());
  return jsonb_build_object('qr_session_id', s.qr_session_id, 'bin_id', s.bin_id,
    'session_status', s.session_status, 'created_at', s.created_at, 'expired_at', s.expired_at,
    'server_time', v_now, 'qr_payload', 'ecocycle:disposal:v1:' || s.qr_session_id || ':' || v_secret);
end $$;

create or replace function public.cancel_smart_bin_qr_session(p_qr_session_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare v_customer uuid;
begin
  select customer_id into v_customer from public.customer where user_id = auth.uid();
  perform smart_bin_private.lock_customer(v_customer);
  update public.qr_code_session set session_status = 'failed', closed_at = now(), failure_reason = 'cancelled'
    where qr_session_id = p_qr_session_id and customer_id = v_customer and session_status = 'active';
  if not found then raise exception 'No cancellable session.'; end if;
  insert into smart_bin_private.event(event_type, qr_session_id, actor_id)
    values('qr.cancelled', p_qr_session_id, auth.uid());
end $$;

-- Privileged provisioning only. Never exposed through the device HTTP handler.
-- Returned credential is shown once; rotation revokes the previous device identity.
create or replace function public.provision_smart_bin_device(p_bin_id uuid, p_label text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_secret text := smart_bin_private.new_secret(); v_device uuid;
begin
  -- Serialize provisioners, then lock devices before bins like device RPCs.
  perform pg_advisory_xact_lock(hashtextextended(p_bin_id::text, 7412));
  perform 1 from public.smart_bin where bin_id = p_bin_id;
  if not found then raise exception 'Bin not found.'; end if;
  update smart_bin_private.device set revoked_at = now() where bin_id = p_bin_id and revoked_at is null;
  insert into smart_bin_private.device(bin_id, label, secret_hash)
    values(p_bin_id, trim(p_label), smart_bin_private.hash_secret(v_secret)) returning device_id into v_device;
  insert into smart_bin_private.event(event_type, device_id) values('device.provisioned', v_device);
  return jsonb_build_object('device_id', v_device, 'device_secret', v_secret, 'bin_id', p_bin_id);
end $$;

create or replace function public.revoke_smart_bin_device(p_device_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update smart_bin_private.device set revoked_at = coalesce(revoked_at, now()) where device_id = p_device_id;
  if not found then raise exception 'Device not found.'; end if;
  insert into smart_bin_private.event(event_type, device_id) values('device.revoked', p_device_id);
end $$;

-- Mutating RPCs return expected denials as values so rate-limit/expiry writes
-- commit. Raising and catching at HTTP level would roll those writes back.
create or replace function smart_bin_private.authenticate_device(p_device_id uuid, p_secret text) returns jsonb
language plpgsql set search_path = '' as $$
declare d smart_bin_private.device;
begin
  if p_secret is null or p_secret !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('ok', false, 'code', 'unauthorized');
  end if;
  select * into d from smart_bin_private.device where device_id = p_device_id for update;
  if not found or d.revoked_at is not null or d.secret_hash <> smart_bin_private.hash_secret(p_secret) then
    return jsonb_build_object('ok', false, 'code', 'unauthorized');
  end if;
  if d.window_started_at <= clock_timestamp() - interval '1 minute' then
    update smart_bin_private.device set window_started_at = clock_timestamp(), request_count = 0 where device_id = p_device_id;
    d.request_count := 0;
  end if;
  if d.request_count >= 60 then return jsonb_build_object('ok', false, 'code', 'rate_limited'); end if;
  update smart_bin_private.device set request_count = request_count + 1 where device_id = p_device_id;
  return jsonb_build_object('ok', true, 'bin_id', d.bin_id);
end $$;

create or replace function public.smart_bin_device_heartbeat(p_device_id uuid, p_device_secret text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a jsonb;
begin
  a := smart_bin_private.authenticate_device(p_device_id, p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  update smart_bin_private.device set last_seen_at = clock_timestamp() where device_id = p_device_id;
  return jsonb_build_object('ok', true, 'server_time', clock_timestamp());
end $$;

-- Firmware sends calibrated fill %, UTC sample time, and an NVS-persisted
-- increasing sequence. Reprovision after losing the sequence; do not reset it.
create or replace function public.smart_bin_device_telemetry(
  p_device_id uuid, p_device_secret text, p_sequence bigint,
  p_fill_level numeric, p_sampled_at timestamptz
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare a jsonb; d smart_bin_private.device; v_now timestamptz; v_status text;
begin
  a := smart_bin_private.authenticate_device(p_device_id, p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  select * into d from smart_bin_private.device where device_id = p_device_id;
  if p_sequence is null or p_sequence not between 0 and 9007199254740991
    or p_fill_level is null or not (p_fill_level between 0 and 100) or p_sampled_at is null then
    return jsonb_build_object('ok', false, 'code', 'invalid_telemetry');
  end if;
  if p_sequence = d.telemetry_sequence then
    if p_fill_level is distinct from d.telemetry_fill_level or p_sampled_at is distinct from d.telemetry_sampled_at then
      return jsonb_build_object('ok', false, 'code', 'telemetry_conflict');
    end if;
    return jsonb_build_object('ok', true, 'replayed', true);
  end if;
  if p_sequence < d.telemetry_sequence then return jsonb_build_object('ok', false, 'code', 'stale_telemetry'); end if;
  perform 1 from public.smart_bin where bin_id = d.bin_id for update;
  v_now := clock_timestamp();
  if p_sampled_at < v_now - interval '60 seconds' or p_sampled_at > v_now + interval '5 seconds'
    or p_sampled_at < d.telemetry_sampled_at then
    return jsonb_build_object('ok', false, 'code', 'stale_telemetry');
  end if;
  update public.smart_bin set fill_level = p_fill_level,
    status = case when status = 'maintenance' then 'maintenance'
      when p_fill_level >= 90 then 'full' when p_fill_level >= 70 then 'almost_full' else 'normal' end,
    last_updated = v_now where bin_id = d.bin_id returning status into v_status;
  update smart_bin_private.device set telemetry_sequence = p_sequence,
    telemetry_fill_level = p_fill_level, telemetry_sampled_at = p_sampled_at,
    last_seen_at = v_now where device_id = p_device_id;
  return jsonb_build_object('ok', true, 'replayed', false, 'status', v_status, 'last_updated', v_now);
end $$;

create or replace function public.verify_smart_bin_qr_session(
  p_device_id uuid, p_device_secret text, p_qr_session_id uuid, p_token text, p_request_id uuid
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare a jsonb; s public.qr_code_session; v_bin uuid; v_customer uuid; v_now timestamptz;
begin
  a := smart_bin_private.authenticate_device(p_device_id, p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  v_bin := (a->>'bin_id')::uuid;
  if p_request_id is null or p_token is null or p_token !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('ok', false, 'code', 'invalid_qr');
  end if;
  -- Authenticate the bearer token before disclosing any session state.
  select s0.customer_id into v_customer from public.qr_code_session s0
    join smart_bin_private.session_secret k using(qr_session_id)
    where s0.qr_session_id = p_qr_session_id and s0.bin_id = v_bin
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
        'actuate', false, 'replayed', true, 'recovery_action', 'abort_then_new_qr', 'evidence_deadline', s.evidence_deadline);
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
      and closed_at is null and evidence_deadline > v_now and (bin_id = v_bin or customer_id = v_customer)) then
    return jsonb_build_object('ok', false, 'code', 'busy');
  end if;
  update public.qr_code_session set session_status = 'used', verified_at = v_now,
    verified_device_id = p_device_id, verification_request_id = p_request_id,
    evidence_deadline = v_now + interval '5 minutes' where qr_session_id = p_qr_session_id;
  insert into smart_bin_private.event(event_type, qr_session_id, device_id)
    values('qr.verified', p_qr_session_id, p_device_id);
  return jsonb_build_object('ok', true, 'code', 'verified', 'qr_session_id', p_qr_session_id,
    'actuate', true, 'replayed', false, 'evidence_deadline', v_now + interval '5 minutes');
end $$;

-- Recovery is closure, never a second open command. Firmware must reconcile
-- its physical state first; if a deposit occurred it must record it instead.
create or replace function public.abort_smart_bin_session(
  p_device_id uuid, p_device_secret text, p_qr_session_id uuid, p_request_id uuid
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare a jsonb; s public.qr_code_session;
begin
  a := smart_bin_private.authenticate_device(p_device_id, p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  perform 1 from public.smart_bin where bin_id = (a->>'bin_id')::uuid for update;
  select * into s from public.qr_code_session where qr_session_id = p_qr_session_id for update;
  if not found or s.bin_id <> (a->>'bin_id')::uuid or s.session_status <> 'used'
    or s.verified_device_id is distinct from p_device_id or p_request_id is null
    or s.verification_request_id is distinct from p_request_id then
    return jsonb_build_object('ok', false, 'code', 'unverified_session');
  end if;
  if exists(select 1 from public.disposal_record where qr_session_id = p_qr_session_id) then
    return jsonb_build_object('ok', false, 'code', 'disposal_already_recorded');
  end if;
  if s.closed_at is not null then return jsonb_build_object('ok', true, 'replayed', true, 'actuate', false); end if;
  update public.qr_code_session set closed_at = clock_timestamp(), failure_reason = 'device_aborted'
    where qr_session_id = p_qr_session_id;
  insert into smart_bin_private.event(event_type, qr_session_id, device_id)
    values('qr.aborted', p_qr_session_id, p_device_id);
  return jsonb_build_object('ok', true, 'replayed', false, 'actuate', false);
end $$;

create or replace function public.record_smart_bin_disposal(
  p_device_id uuid, p_device_secret text, p_qr_session_id uuid, p_event_id uuid
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare a jsonb; s public.qr_code_session; d public.disposal_record; v_bin uuid;
begin
  a := smart_bin_private.authenticate_device(p_device_id, p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  v_bin := (a->>'bin_id')::uuid;
  if p_event_id is null then return jsonb_build_object('ok', false, 'code', 'invalid_event'); end if;
  -- The authenticated device can finish an already-authorized physical deposit
  -- even if a bin becomes full/account closes meanwhile. It earns no points.
  perform 1 from public.smart_bin where bin_id = v_bin for update;
  select * into s from public.qr_code_session where qr_session_id = p_qr_session_id for update;
  if not found or s.bin_id <> v_bin or s.session_status <> 'used'
      or s.verified_device_id is distinct from p_device_id then
    return jsonb_build_object('ok', false, 'code', 'unverified_session');
  end if;
  select * into d from public.disposal_record where qr_session_id = p_qr_session_id;
  if found then
    if d.device_event_id <> p_event_id then return jsonb_build_object('ok', false, 'code', 'event_conflict'); end if;
    return jsonb_build_object('ok', true, 'disposal_id', d.disposal_id, 'disposal_status', d.disposal_status, 'replayed', true);
  end if;
  if s.closed_at is not null or s.evidence_deadline <= clock_timestamp() then
    return jsonb_build_object('ok', false, 'code', 'evidence_window_closed');
  end if;
  if exists(select 1 from public.disposal_record where recorded_by_device_id = p_device_id and device_event_id = p_event_id) then
    return jsonb_build_object('ok', false, 'code', 'event_conflict');
  end if;
  insert into public.disposal_record(customer_id, bin_id, qr_session_id, recorded_by_device_id, device_event_id, disposed_at)
    values(s.customer_id, s.bin_id, s.qr_session_id, p_device_id, p_event_id, clock_timestamp()) returning * into d;
  update public.qr_code_session set closed_at = clock_timestamp() where qr_session_id = p_qr_session_id;
  insert into smart_bin_private.event(event_type, qr_session_id, device_id)
    values('disposal.pending', p_qr_session_id, p_device_id);
  return jsonb_build_object('ok', true, 'disposal_id', d.disposal_id, 'disposal_status', 'pending', 'replayed', false);
end $$;

-- Optional maintenance RPC: expiry is checked synchronously even without a job.
create or replace function public.expire_smart_bin_sessions() returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.qr_code_session set session_status = 'expired', closed_at = clock_timestamp(), failure_reason = 'expired'
    where session_status = 'active' and expired_at <= clock_timestamp();
  update public.qr_code_session set closed_at = clock_timestamp(), failure_reason = 'no_disposal_event'
    where session_status = 'used' and closed_at is null and evidence_deadline <= clock_timestamp();
end $$;

-- Default EXECUTE grants must not make provisioning or device RPCs user-callable.
revoke all on all functions in schema smart_bin_private from public, anon, authenticated;
revoke all on function public.create_smart_bin_qr_session(uuid), public.cancel_smart_bin_qr_session(uuid)
  from public, anon, authenticated;
grant execute on function public.create_smart_bin_qr_session(uuid), public.cancel_smart_bin_qr_session(uuid) to authenticated;
revoke all on function public.provision_smart_bin_device(uuid,text), public.revoke_smart_bin_device(uuid),
  public.smart_bin_device_telemetry(uuid,text,bigint,numeric,timestamptz), public.abort_smart_bin_session(uuid,text,uuid,uuid),
  public.smart_bin_device_heartbeat(uuid,text), public.verify_smart_bin_qr_session(uuid,text,uuid,text,uuid),
  public.record_smart_bin_disposal(uuid,text,uuid,uuid), public.expire_smart_bin_sessions()
  from public, anon, authenticated;
grant execute on function public.provision_smart_bin_device(uuid,text), public.revoke_smart_bin_device(uuid),
  public.smart_bin_device_telemetry(uuid,text,bigint,numeric,timestamptz), public.abort_smart_bin_session(uuid,text,uuid,uuid),
  public.smart_bin_device_heartbeat(uuid,text), public.verify_smart_bin_qr_session(uuid,text,uuid,text,uuid),
  public.record_smart_bin_disposal(uuid,text,uuid,uuid), public.expire_smart_bin_sessions() to service_role;

do $$ declare t text; begin
  if exists(select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['qr_code_session','disposal_record'] loop
      if not exists(select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;
notify pgrst, 'reload schema';
commit;
