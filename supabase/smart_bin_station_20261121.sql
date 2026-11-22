-- Live customer-requested tray photos and one-shot tray commands. Run after
-- smart_bin_connected_demo_20261117.sql. All existing QR/device fields survive.
begin;

create table smart_bin_private.station_command (
  command_id uuid primary key,
  qr_session_id uuid not null references public.qr_code_session(qr_session_id) on delete cascade,
  kind text not null check (kind in ('capture','open_tray')),
  created_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz not null,
  claimed_at timestamptz,
  succeeded boolean,
  finished_at timestamptz,
  photo bytea,
  check ((succeeded is null) = (finished_at is null)),
  check (finished_at is null or claimed_at is not null),
  check ((photo is not null) = (kind='capture' and succeeded is true)),
  check (photo is null or octet_length(photo) between 4 and 262144)
);
create index sb_station_session_kind on smart_bin_private.station_command(qr_session_id,kind,created_at desc);
create unique index sb_station_one_tray on smart_bin_private.station_command(qr_session_id) where kind='open_tray';
create unique index sb_station_one_photo on smart_bin_private.station_command(qr_session_id) where photo is not null;
revoke all on smart_bin_private.station_command from public,anon,authenticated,service_role;
alter table smart_bin_private.station_command enable row level security;

-- Authorization and session locks are the caller's responsibility.
create function smart_bin_private.station_snapshot(s public.qr_code_session, include_photo boolean)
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
    when tray.claimed_at is not null then 'tray_opening'
    when tray.command_id is not null then 'tray_requested'
    when cap.succeeded is true then 'photo_ready'
    when cap.succeeded is false or cap.expires_at<=stamp then 'capture_failed'
    when cap.claimed_at is not null then 'capturing'
    when cap.command_id is not null then 'capture_requested'
    else 'ready' end;
  return jsonb_build_object('ok',true,'stage',stage,'photo_base64',
    case when include_photo and cap.photo is not null then replace(encode(cap.photo,'base64'),chr(10),'') end);
end $$;

create function public.smart_bin_station_state(p_qr_session_id uuid,p_include_photo boolean default true)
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
  return smart_bin_private.station_snapshot(s,p_include_photo);
end $$;

create function public.smart_bin_station_request(p_qr_session_id uuid,p_kind text,p_request_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare s public.qr_code_session; customer_key uuid; old smart_bin_private.station_command;
  view_state jsonb; stage text; stamp timestamptz;
begin
  if p_kind is null or p_kind not in ('capture','open_tray') or p_request_id is null then
    return jsonb_build_object('ok',false,'code','invalid_request');
  end if;
  select customer_id into customer_key from public.customer where user_id=auth.uid();
  perform smart_bin_private.lock_customer(customer_key);
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id
    and customer_id=customer_key and not is_demo and session_status='used' and verified_device_id is not null for update;
  if not found then return jsonb_build_object('ok',false,'code','session_unavailable'); end if;
  view_state := smart_bin_private.station_snapshot(s,false);
  stage := view_state->>'stage';
  select * into old from smart_bin_private.station_command where command_id=p_request_id;
  if found then
    if old.qr_session_id<>s.qr_session_id or old.kind<>p_kind then
      return jsonb_build_object('ok',false,'code','request_conflict');
    end if;
    return smart_bin_private.station_snapshot(s,true);
  end if;
  if (p_kind='capture' and stage not in ('ready','capture_failed')) or
     (p_kind='open_tray' and stage<>'photo_ready') then
    return jsonb_build_object('ok',false,'code','invalid_stage','stage',stage);
  end if;
  stamp := clock_timestamp();
  if s.closed_at is not null or s.evidence_deadline<=stamp then
    return jsonb_build_object('ok',false,'code','session_closed');
  end if;
  insert into smart_bin_private.station_command(command_id,qr_session_id,kind,created_at,expires_at)
    values(p_request_id,s.qr_session_id,p_kind,stamp,least(stamp+interval '45 seconds',s.evidence_deadline))
    on conflict do nothing;
  if not found then return jsonb_build_object('ok',false,'code','request_conflict'); end if;
  return smart_bin_private.station_snapshot(s,true);
end $$;

create function public.smart_bin_station_claim(p_device_id uuid,p_device_secret text,p_qr_session_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a jsonb; s public.qr_code_session; job smart_bin_private.station_command; stamp timestamptz;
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
    begin perform smart_bin_private.lock_available_bin(s.bin_code);
    exception when raise_exception then return jsonb_build_object('ok',false,'code','bin_unavailable'); end;
  end if;
  stamp := clock_timestamp();
  if stamp>=job.expires_at then return jsonb_build_object('ok',true,'command',null); end if;
  update smart_bin_private.station_command set claimed_at=stamp where command_id=job.command_id;
  -- Deliberately never reissue a claimed actuator command after a lost response.
  return jsonb_build_object('ok',true,'command',jsonb_build_object('id',job.command_id,'kind',job.kind,'expires_at',job.expires_at));
end $$;

create function public.smart_bin_station_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_command_id uuid,p_success boolean,p_photo_base64 text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a jsonb; s public.qr_code_session; job smart_bin_private.station_command; jpg bytea; stamp timestamptz;
begin
  a := smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id
    and bin_code=a->>'bin_code' and verified_device_id=p_device_id and not is_demo and session_status='used' for update;
  if not found then return jsonb_build_object('ok',false,'code','unverified_session'); end if;
  select * into job from smart_bin_private.station_command where command_id=p_command_id and qr_session_id=s.qr_session_id;
  if not found or job.claimed_at is null then return jsonb_build_object('ok',false,'code','unclaimed_command'); end if;
  if p_success is null or (p_photo_base64 is not null) <> (p_success and job.kind='capture') then
    return jsonb_build_object('ok',false,'code','invalid_result');
  end if;
  if p_photo_base64 is not null then
    if octet_length(p_photo_base64) not between 8 and 349528 then return jsonb_build_object('ok',false,'code','invalid_photo'); end if;
    begin jpg := decode(p_photo_base64,'base64');
    exception when data_exception then return jsonb_build_object('ok',false,'code','invalid_photo'); end;
    if octet_length(jpg) not between 4 and 262144 or substring(jpg from 1 for 3)<>decode('ffd8ff','hex')
      or substring(jpg from octet_length(jpg)-1 for 2)<>decode('ffd9','hex') then
      return jsonb_build_object('ok',false,'code','invalid_photo');
    end if;
  end if;
  if job.succeeded is not null then
    if job.succeeded is distinct from p_success or job.photo is distinct from jpg then
      return jsonb_build_object('ok',false,'code','result_conflict');
    end if;
    return jsonb_build_object('ok',true,'replayed',true);
  end if;
  stamp := clock_timestamp();
  if s.closed_at is not null or (job.kind='capture' and job.expires_at<=stamp) then
    return jsonb_build_object('ok',false,'code','session_closed');
  end if;
  update smart_bin_private.station_command set succeeded=p_success,photo=jpg,finished_at=stamp where command_id=job.command_id;
  if job.kind='open_tray' then
    -- An actuator acknowledgement (or uncertain failure) ends this attempt.
    -- It is not evidence of a fallen item and never creates a disposal or points.
    update public.qr_code_session set closed_at=stamp,
      failure_reason=case when not p_success then 'tray_command_failed' end where qr_session_id=s.qr_session_id;
  end if;
  return jsonb_build_object('ok',true,'replayed',false);
end $$;

revoke all on function smart_bin_private.station_snapshot(public.qr_code_session,boolean) from public,anon,authenticated,service_role;
revoke all on function public.smart_bin_station_state(uuid,boolean),public.smart_bin_station_request(uuid,text,uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.smart_bin_station_state(uuid,boolean),public.smart_bin_station_request(uuid,text,uuid) to authenticated;
revoke all on function public.smart_bin_station_claim(uuid,text,uuid),public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text)
  from public,anon,authenticated,service_role;
grant execute on function public.smart_bin_station_claim(uuid,text,uuid),public.smart_bin_station_result(uuid,text,uuid,uuid,boolean,text)
  to service_role;
notify pgrst,'reload schema';
commit;
