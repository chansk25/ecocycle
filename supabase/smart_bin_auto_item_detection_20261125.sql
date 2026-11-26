-- Apply after the station intake, charger reward and recognition threshold updates.
begin;
set local lock_timeout='8s';

alter table public.qr_code_session
  add column auto_detect_item boolean not null default false,
  add constraint sb_auto_detect_real_qr check (not auto_detect_item or not is_demo);
comment on column public.qr_code_session.auto_detect_item is
  'True for a physical QR issued without a customer-declared item.';
comment on column public.qr_code_session.declared_category is
  'Legacy customer selection at issue, or the category bound to an automatic QR when its verified tray request is queued.';

create or replace function smart_bin_private.guard_qr_declaration() returns trigger
language plpgsql set search_path='' as $$
begin
  if tg_op='INSERT' then
    if not new.is_demo and (new.declared_category is null)<>new.auto_detect_item then
      raise exception 'A hardware QR must have a declaration or use automatic detection.' using errcode='23514';
    end if;
  elsif new.auto_detect_item is distinct from old.auto_detect_item or
        (new.declared_category is distinct from old.declared_category and not
          (old.auto_detect_item and old.declared_category is null and new.declared_category is not null
           and old.session_status='used' and old.verified_device_id is not null
           and old.closed_at is null)) then
    raise exception 'A QR item cannot change after it is set.' using errcode='23514';
  end if;
  return new;
end $$;

create trigger sb_guard_auto_qr_mode before update of auto_detect_item on public.qr_code_session
  for each row execute function smart_bin_private.guard_qr_declaration();

create or replace function public.create_smart_bin_qr_session(p_bin_code text, p_declared_category text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_customer uuid; v_secret text; s public.qr_code_session; v_now timestamptz;
begin
  select customer_id into v_customer from public.customer where user_id = auth.uid();
  perform smart_bin_private.lock_customer(v_customer);
  if p_declared_category not in ('computer_mouse', 'phone_charger') then
    raise exception 'Unsupported e-waste category.' using errcode = '22023';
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
  insert into public.qr_code_session(customer_id, bin_code, created_at, expired_at, declared_category, auto_detect_item)
    values(v_customer, p_bin_code, v_now, v_now + interval '120 seconds', p_declared_category, p_declared_category is null) returning * into s;
  insert into smart_bin_private.session_secret values(s.qr_session_id, smart_bin_private.hash_secret(v_secret));
  insert into smart_bin_private.event(event_type, qr_session_id, actor_id)
    values('qr.created', s.qr_session_id, auth.uid());
  return jsonb_build_object('qr_session_id', s.qr_session_id, 'bin_code', s.bin_code,
    'declared_category', s.declared_category, 'auto_detect_item', s.auto_detect_item,
    'session_status', s.session_status, 'created_at', s.created_at, 'expired_at', s.expired_at,
    'server_time', v_now, 'qr_payload', 'ecocycle:disposal:v1:' || s.qr_session_id || ':' || v_secret);
end $$;

create or replace function smart_bin_private.station_snapshot_before_mouse_reward(s public.qr_code_session, include_photo boolean)
returns jsonb language plpgsql set search_path='' as $$
declare cap smart_bin_private.station_command; tray smart_bin_private.station_command;
  stage text; stamp timestamptz := clock_timestamp();
begin
  select * into cap from smart_bin_private.station_command
    where qr_session_id=s.qr_session_id and kind='capture' order by created_at desc, command_id desc limit 1;
  select * into tray from smart_bin_private.station_command
    where qr_session_id=s.qr_session_id and kind='open_tray';
  stage := case
    when tray.succeeded is true then 'tray_opened'
    when tray.succeeded is false or tray.expires_at<=stamp then 'tray_failed'
    when s.closed_at is not null or s.evidence_deadline<=stamp then 'expired'
    when s.declared_category is null and not s.auto_detect_item then 'category_missing'
    when tray.claimed_at is not null then 'tray_opening'
    when tray.command_id is not null then 'tray_requested'
    when cap.succeeded is true then smart_bin_private.tray_recognition_stage(
      coalesce(s.declared_category,cap.recognition->>'label','unknown'),cap.recognition)
    when cap.succeeded is false or cap.expires_at<=stamp then 'capture_failed'
    when cap.claimed_at is not null then 'capturing'
    when cap.command_id is not null then 'capture_requested'
    else 'ready' end;
  return jsonb_build_object('ok',true,'stage',stage,'capture_id',cap.command_id,
    'detected_item',cap.recognition->>'label','photo_base64',
    case when include_photo and cap.photo is not null then replace(encode(cap.photo,'base64'),chr(10),'') end);
end $$;

create or replace function smart_bin_private.smart_bin_station_claim(p_device_id uuid,p_device_secret text,p_qr_session_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a jsonb; s public.qr_code_session; job smart_bin_private.station_command; cap smart_bin_private.station_command; stamp timestamptz;
begin
  a := smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  -- Device -> bin -> session is the existing verify/record lock order.
  perform 1 from public.smart_bin where bin_code=a->>'bin_code' for update;
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id
    and bin_code=a->>'bin_code' and verified_device_id=p_device_id and not is_demo and session_status='used' for update;
  if not found then return jsonb_build_object('ok',false,'code','unverified_session'); end if;
  stamp := clock_timestamp();
  if s.closed_at is not null or s.evidence_deadline<=stamp then return jsonb_build_object('ok',false,'code','session_closed'); end if;
  select * into job from smart_bin_private.station_command
    where qr_session_id=s.qr_session_id and claimed_at is null and expires_at>stamp
    order by created_at,command_id limit 1;
  if not found then return jsonb_build_object('ok',true,'command',null); end if;
  if not exists(select 1 from public.customer c join public.profiles p on p.id=c.user_id
    where c.customer_id=s.customer_id and c.customer_status='active' and p.status='active' and p.role='customer') then
    return jsonb_build_object('ok',false,'code','account_inactive');
  end if;
  if job.kind='open_tray' then
    select * into cap from smart_bin_private.station_command where qr_session_id=s.qr_session_id and kind='capture'
      order by created_at desc,command_id desc limit 1;
    if cap.succeeded is not true or smart_bin_private.tray_recognition_stage(s.declared_category,cap.recognition)<>'item_matched' then
      -- An unclaimed command queued under the old photo-only policy must not reach the motor.
      return jsonb_build_object('ok',true,'command',null);
    end if;
    begin perform smart_bin_private.lock_available_bin(s.bin_code);
    exception when raise_exception then return jsonb_build_object('ok',false,'code','bin_unavailable'); end;
  end if;
  stamp := clock_timestamp();
  if stamp>=job.expires_at then return jsonb_build_object('ok',true,'command',null); end if;
  update smart_bin_private.station_command set claimed_at=stamp where command_id=job.command_id;
  -- Deliberately never reissue a claimed actuator command after a lost response.
  return jsonb_build_object('ok',true,'command',jsonb_build_object('id',job.command_id,'kind',job.kind,'expires_at',job.expires_at)
    || case when job.kind='open_tray' then jsonb_build_object('capture_id',cap.command_id) else '{}'::jsonb end
    || case when job.kind='open_tray' and s.auto_detect_item
      then jsonb_build_object('detected_category',s.declared_category) else '{}'::jsonb end);
end $$;

alter function public.smart_bin_station_request(uuid,text,uuid,uuid) set schema smart_bin_private;
alter function smart_bin_private.smart_bin_station_request(uuid,text,uuid,uuid)
  rename to station_request_before_auto_item;
revoke all on function smart_bin_private.station_request_before_auto_item(uuid,text,uuid,uuid)
  from public,anon,authenticated,service_role;

create function public.smart_bin_station_request(p_qr_session_id uuid,p_kind text,p_request_id uuid,p_capture_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare cust uuid; s public.qr_code_session; current_state jsonb; response jsonb;
begin
  if p_kind='open_tray' and exists(select 1 from public.qr_code_session
      where qr_session_id=p_qr_session_id and auto_detect_item) then
    select customer_id into cust from public.customer where user_id=auth.uid();
    perform smart_bin_private.lock_customer(cust);
    select * into s from public.qr_code_session
      where qr_session_id=p_qr_session_id and customer_id=cust and session_status='used'
        and verified_device_id is not null for update;
    if not found then return jsonb_build_object('ok',false,'code','session_unavailable'); end if;

    if s.declared_category is null then
      current_state:=smart_bin_private.station_snapshot(s,false);
      if current_state->>'stage' is distinct from 'item_matched' or p_capture_id is null
        or p_capture_id is distinct from (current_state->>'capture_id')::uuid then
        return jsonb_build_object('ok',false,'code','invalid_stage','stage',current_state->>'stage');
      end if;
      response:=smart_bin_private.station_request_before_auto_item(p_qr_session_id,p_kind,p_request_id,p_capture_id);
      if response->>'ok'='true' and response->>'stage'='tray_requested' then
        update public.qr_code_session set declared_category=current_state->>'detected_item'
          where qr_session_id=s.qr_session_id returning * into s;
      end if;
      return response;
    end if;
  end if;
  return smart_bin_private.station_request_before_auto_item(p_qr_session_id,p_kind,p_request_id,p_capture_id);
end $$;

revoke all on function public.smart_bin_station_request(uuid,text,uuid,uuid) from public,anon,authenticated,service_role;
grant execute on function public.smart_bin_station_request(uuid,text,uuid,uuid) to authenticated;
notify pgrst,'reload schema';
commit;
