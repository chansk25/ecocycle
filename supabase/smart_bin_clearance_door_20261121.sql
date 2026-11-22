-- Requires bin_dispatch_20261118.sql and a provisioned Smart Bin for live access.
begin;
set local lock_timeout = '10s';

alter table public.bin_clearance add column rfid_managed boolean not null default false;

create table smart_bin_private.badge_key (
  singleton boolean primary key default true check(singleton),
  pepper text not null default smart_bin_private.new_secret()
);
insert into smart_bin_private.badge_key default values;
create table smart_bin_private.collector_badge (
  collector_id uuid primary key references public.collector(collector_id) on delete cascade,
  binding_id uuid not null unique default gen_random_uuid(),
  fingerprint bytea not null unique, last_four text not null
);
create table smart_bin_private.badge_change (
  change_id uuid primary key default gen_random_uuid(), changed_at timestamptz not null default clock_timestamp(),
  collector_id uuid not null, binding_id uuid, prior_binding_id uuid,
  source text not null check(source in ('app_admin','database_owner')),
  actor_user uuid, db_actor text not null
);
create table smart_bin_private.clearance_scan (
  device_id uuid not null references smart_bin_private.device(device_id),
  request_id uuid not null, scanned_at timestamptz not null default clock_timestamp(),
  fingerprint bytea not null, authorized boolean not null,
  task_id uuid references public.bin_clearance(task_id), binding_id uuid,
  primary key(device_id,request_id)
);
create table smart_bin_private.clearance_door_command (
  command_id uuid primary key default gen_random_uuid(), request_id uuid not null,
  task_id uuid not null references public.bin_clearance(task_id), device_id uuid not null references smart_bin_private.device(device_id),
  collector_id uuid not null references public.collector(collector_id), binding_id uuid,
  kind text not null check(kind in ('open_door','close_door')),
  created_at timestamptz not null default clock_timestamp(), expires_at timestamptz not null,
  claim_request_id uuid, claimed_at timestamptz, finished_at timestamptz, succeeded boolean,
  check ((succeeded is null) = (finished_at is null)),
  check (finished_at is null or claimed_at is not null),
  check (kind<>'open_door' or binding_id is not null), unique(task_id,request_id),unique(device_id,claim_request_id)
);
create index clearance_door_task_order on smart_bin_private.clearance_door_command(task_id,created_at desc);
revoke all on smart_bin_private.badge_key,smart_bin_private.collector_badge,smart_bin_private.badge_change,
  smart_bin_private.clearance_scan,smart_bin_private.clearance_door_command from public,anon,authenticated,service_role;
alter table smart_bin_private.badge_key enable row level security;
alter table smart_bin_private.collector_badge enable row level security;
alter table smart_bin_private.badge_change enable row level security;
alter table smart_bin_private.clearance_scan enable row level security;
alter table smart_bin_private.clearance_door_command enable row level security;

create function smart_bin_private.badge_fingerprint(uid text) returns bytea
language sql stable strict set search_path='' as $$
  select smart_bin_private.hash_secret(pepper || uid) from smart_bin_private.badge_key;
$$;
create function smart_bin_private.set_collector_badge(p_collector_id uuid,p_uid text,p_source text,p_actor uuid)
returns jsonb language plpgsql set search_path='' as $$
declare v_uid text:=upper(btrim(p_uid)); prior smart_bin_private.collector_badge; fingerprint_new bytea; binding uuid;
begin
  perform 1 from public.collector c join public.profiles p on p.id=c.user_id
    where c.collector_id=p_collector_id and (p_uid is null or (p.role='collector' and p.status='active' and p.deleted_at is null))
    for no key update of c;
  if not found then raise exception 'Collector unavailable.'; end if;
  select * into prior from smart_bin_private.collector_badge where collector_id=p_collector_id for update;
  if v_uid is null then
    delete from smart_bin_private.collector_badge where collector_id=p_collector_id;
  else
    if v_uid !~ '^([0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$' then raise exception 'Invalid RFID UID.'; end if;
    fingerprint_new:=smart_bin_private.badge_fingerprint(v_uid);
    if fingerprint_new=prior.fingerprint then
      return jsonb_build_object('ok',true,'bound',true,'last_four',prior.last_four);
    end if;
    begin
      insert into smart_bin_private.collector_badge(collector_id,fingerprint,last_four)
        values(p_collector_id,fingerprint_new,right(v_uid,4))
        on conflict(collector_id) do update set fingerprint=excluded.fingerprint,
          last_four=excluded.last_four,binding_id=gen_random_uuid() returning binding_id into binding;
    exception when unique_violation then raise exception 'This RFID card is already assigned.';
    end;
  end if;
  if binding is not null or prior.binding_id is not null then
    insert into smart_bin_private.badge_change(collector_id,binding_id,prior_binding_id,source,actor_user,db_actor)
      values(p_collector_id,binding,prior.binding_id,p_source,p_actor,session_user);
  end if;
  return jsonb_build_object('ok',true,'bound',binding is not null,'last_four',right(v_uid,4));
end $$;
create function smart_bin_private.owner_set_collector_badge(p_collector_id uuid,p_uid text)
returns jsonb language sql security definer set search_path='' as $$
  select smart_bin_private.set_collector_badge(p_collector_id,p_uid,'database_owner',null);
$$;
create function public.admin_set_collector_badge(p_collector_id uuid,p_uid text)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Admin access required.'; end if;
  return smart_bin_private.set_collector_badge(p_collector_id,p_uid,'app_admin',auth.uid());
end $$;
create function public.admin_collector_badge(p_collector_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare suffix text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Admin access required.'; end if;
  select last_four into suffix from smart_bin_private.collector_badge where collector_id=p_collector_id;
  return jsonb_build_object('ok',true,'bound',suffix is not null,'last_four',suffix);
end $$;

-- Once a live device participates, revoking it must not silently enable manual reporting.
create function smart_bin_private.mark_clearance_managed() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_table_name='device' then
    if new.revoked_at is null then
      update public.bin_clearance set rfid_managed=true where bin_code=new.bin_code
        and not rfid_managed and status in ('queued','assigned','en_route','arrived');
    end if;
    return new;
  end if;
  new.rfid_managed:=exists(select 1 from smart_bin_private.device d where d.bin_code=new.bin_code and d.revoked_at is null);
  return new;
end $$;
create trigger mark_live_clearance before insert on public.bin_clearance
  for each row execute function smart_bin_private.mark_clearance_managed();
create trigger mark_current_clearance after insert on smart_bin_private.device
  for each row execute function smart_bin_private.mark_clearance_managed();
update public.bin_clearance t set rfid_managed=true
  where t.status in ('queued','assigned','en_route','arrived') and exists
  (select 1 from smart_bin_private.device d where d.bin_code=t.bin_code and d.revoked_at is null);

create function smart_bin_private.door_snapshot(t public.bin_clearance) returns jsonb
language plpgsql stable set search_path='' as $$
declare cmd smart_bin_private.clearance_door_command; stage text;
begin
  select * into cmd from smart_bin_private.clearance_door_command where task_id=t.task_id
    order by created_at desc,command_id desc limit 1;
  stage:=case when cmd.command_id is null then 'awaiting_card'
    when cmd.succeeded is true then case cmd.kind when 'open_door' then 'door_open' else 'door_closed' end
    when cmd.kind='open_door' and cmd.claimed_at is not null and cmd.succeeded is null
      and cmd.expires_at<=clock_timestamp() then 'open_unconfirmed'
    when cmd.succeeded is false or cmd.expires_at<=clock_timestamp()
      then case cmd.kind when 'open_door' then 'open_failed' else 'close_failed' end
    when cmd.claimed_at is not null then case cmd.kind when 'open_door' then 'opening' else 'closing' end
    else case cmd.kind when 'open_door' then 'open_requested' else 'close_requested' end end;
  return jsonb_build_object('ok',true,'managed',t.rfid_managed,'stage',stage,'proof_path',t.proof_path);
end $$;
create function smart_bin_private.clearance_collector(t public.bin_clearance) returns uuid
language sql stable set search_path='' as $$
  select c.collector_id from public.collector_schedule s join public.collector c using(collector_id)
    join public.profiles p on p.id=c.user_id where s.schedule_id=t.schedule_id
    and p.role='collector' and p.status='active' and p.deleted_at is null;
$$;
create function public.bin_clearance_door_state(p_task uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare t public.bin_clearance; actor_role public.app_role:=public.current_app_role();
begin
  select * into t from public.bin_clearance where task_id=p_task;
  if not found or (actor_role is distinct from 'admin'::public.app_role and
      (actor_role is distinct from 'collector'::public.app_role or not exists(select 1 from public.collector
       where user_id=auth.uid() and collector_id=smart_bin_private.clearance_collector(t)))) then
    raise exception 'Assigned collector or admin required.';
  end if;
  return smart_bin_private.door_snapshot(t);
end $$;

-- Existing Storage policies call this function for both legacy and RFID-equipped bins.
create or replace function private.clearance_photo_access(path text,writing boolean) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.bin_clearance t join public.collector_schedule s using(schedule_id)
    join public.collector c using(collector_id) where split_part(path,'/',1)=t.task_id::text
    and path ~ '^[0-9a-f-]+/[A-Za-z0-9_-]+\.(jpg|jpeg|png|webp)$'
    and ((public.current_app_role()='collector' and c.user_id=auth.uid()) or (not writing and public.current_app_role()='admin'))
    and (not writing or (t.status='arrived' and
      (not t.rfid_managed or smart_bin_private.door_snapshot(t)->>'stage' in ('door_open','open_unconfirmed')))));
$$;
create function smart_bin_private.guard_clearance_report() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if old.rfid_managed and old.reported_at is null and new.reported_at is not null
    and (old.proof_path is null or new.proof_path is distinct from old.proof_path
      or smart_bin_private.door_snapshot(old)->>'stage' <> 'door_closed') then
    raise exception 'Save the clearance photo and confirm the close command first.';
  end if;
  return new;
end $$;
create trigger require_clearance_close before update of reported_at on public.bin_clearance
  for each row execute function smart_bin_private.guard_clearance_report();

create function smart_bin_private.guard_clearance_journey() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if old.rfid_managed and old.status='arrived' and exists
      (select 1 from smart_bin_private.clearance_door_command where task_id=old.task_id)
    and (new.schedule_id is distinct from old.schedule_id or not new.rfid_managed
      or (new.status<>'arrived' and not (new.status='awaiting_reading'
        and new.reported_at is not null and smart_bin_private.door_snapshot(old)->>'stage'='door_closed'))) then
    raise exception 'Finish the assigned RFID clearance before changing the task.';
  end if;
  return new;
end $$;
create trigger protect_live_clearance before update of status,schedule_id,rfid_managed on public.bin_clearance
  for each row execute function smart_bin_private.guard_clearance_journey();
create or replace function private.verify_bin_clearance() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.revoked_at is null and new.telemetry_sequence>old.telemetry_sequence and new.telemetry_fill_level<70 then
    update public.bin_clearance set status='completed',verified_at=new.telemetry_sampled_at,
      verified_fill=new.telemetry_fill_level,revision=revision+1
    where bin_code=new.bin_code and status='awaiting_reading'
      and new.telemetry_sampled_at>=case when rfid_managed then reported_at else arrived_at end;
  end if;
  return null;
end $$;

create function smart_bin_private.collector_door_task(p_task uuid) returns public.bin_clearance
language plpgsql set search_path='' as $$
declare t public.bin_clearance;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then raise exception 'Collector access required.'; end if;
  select * into t from public.bin_clearance where task_id=p_task for update;
  if not found or not t.rfid_managed or not exists(select 1 from public.collector where
    user_id=auth.uid() and collector_id=smart_bin_private.clearance_collector(t)) then raise exception 'Assigned collector required.'; end if;
  return t;
end $$;
create function public.save_bin_clearance_photo(p_task uuid,p_photo text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t public.bin_clearance;
begin
  t:=smart_bin_private.collector_door_task(p_task);
  if p_photo is not null and t.proof_path=p_photo then return smart_bin_private.door_snapshot(t); end if;
  if p_photo is null or split_part(p_photo,'/',1)<>p_task::text or not private.clearance_photo_access(p_photo,true)
    or not exists(select 1 from storage.objects where bucket_id='bin-clearance-proof' and name=p_photo)
    then raise exception 'Upload a photo of this emptied bin after opening the door.'; end if;
  update public.bin_clearance set proof_path=p_photo where task_id=p_task returning * into t;
  return smart_bin_private.door_snapshot(t);
end $$;
create function public.request_bin_clearance_close(p_task uuid,p_request_id uuid,p_photo text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t public.bin_clearance; stage text; unit_id uuid; previous smart_bin_private.clearance_door_command;
begin
  -- Device RPCs lock device -> task. Take the same order before the command's
  -- device foreign key check, including when the bridge polls during this tap.
  select d.device_id into unit_id from smart_bin_private.device d
    join public.bin_clearance j on j.bin_code=d.bin_code join public.collector_schedule s using(schedule_id)
    join public.collector c using(collector_id) where j.task_id=p_task and d.revoked_at is null
      and c.user_id=auth.uid() and public.current_app_role()='collector' for share of d;
  t:=smart_bin_private.collector_door_task(p_task);
  if p_photo is null or t.proof_path is distinct from p_photo or p_request_id is null then raise exception 'Save the clearance photo first.'; end if;
  select * into previous from smart_bin_private.clearance_door_command where task_id=p_task and request_id=p_request_id;
  if found then
    if previous.kind<>'close_door' then raise exception 'Request ID already used.'; end if;
    return smart_bin_private.door_snapshot(t);
  end if;
  stage:=smart_bin_private.door_snapshot(t)->>'stage';
  if t.status<>'arrived' or stage not in ('door_open','open_unconfirmed','close_failed') then raise exception 'Close is unavailable at this stage.'; end if;
  if unit_id is null then raise exception 'No active station for this bin.'; end if;
  insert into smart_bin_private.clearance_door_command(task_id,device_id,collector_id,request_id,kind,expires_at)
    values(p_task,unit_id,smart_bin_private.clearance_collector(t),p_request_id,'close_door',clock_timestamp()+interval '40 seconds');
  return smart_bin_private.door_snapshot(t);
end $$;

create function public.smart_bin_clearance_scan(p_device_id uuid,p_device_secret text,p_uid text,p_request_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a jsonb; fingerprint_seen bytea; t public.bin_clearance; badge smart_bin_private.collector_badge;
  prior smart_bin_private.clearance_scan; cmd smart_bin_private.clearance_door_command; allowed boolean:=false;
begin
  a:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  if p_request_id is null or p_uid is null or p_uid !~ '^([0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$' then
    return jsonb_build_object('ok',false,'code','invalid_scan');
  end if;
  fingerprint_seen:=smart_bin_private.badge_fingerprint(p_uid);
  select * into prior from smart_bin_private.clearance_scan where device_id=p_device_id and request_id=p_request_id;
  if found then
    if prior.fingerprint<>fingerprint_seen then return jsonb_build_object('ok',false,'code','request_conflict'); end if;
    if not prior.authorized then return jsonb_build_object('ok',false,'code','card_denied'); end if;
    return jsonb_build_object('ok',true,'task_id',prior.task_id,'replayed',true);
  end if;
  select * into t from public.bin_clearance where bin_code=a->>'bin_code' and status='arrived' and rfid_managed for update;
  if found then
    select * into badge from smart_bin_private.collector_badge where fingerprint=fingerprint_seen
      and collector_id=smart_bin_private.clearance_collector(t) for share;
    if found then
      select * into cmd from smart_bin_private.clearance_door_command where task_id=t.task_id
        order by created_at desc,command_id desc limit 1;
      -- A lost claim response must not become another open. A confirmed failure or
      -- an expired, never-claimed command can be retried with a new physical scan.
      allowed:=cmd.command_id is null or (cmd.kind='open_door' and (cmd.succeeded is false or
        (cmd.claimed_at is null and cmd.expires_at<=clock_timestamp())));
    end if;
  end if;
  insert into smart_bin_private.clearance_scan(device_id,request_id,fingerprint,authorized,task_id,binding_id)
    values(p_device_id,p_request_id,fingerprint_seen,allowed,t.task_id,badge.binding_id);
  if not allowed then return jsonb_build_object('ok',false,'code','card_denied'); end if;
  insert into smart_bin_private.clearance_door_command(task_id,device_id,collector_id,binding_id,request_id,kind,expires_at)
    values(t.task_id,p_device_id,badge.collector_id,badge.binding_id,p_request_id,'open_door',clock_timestamp()+interval '15 seconds');
  return jsonb_build_object('ok',true,'task_id',t.task_id,'replayed',false);
end $$;

create function public.smart_bin_clearance_claim(p_device_id uuid,p_device_secret text,p_request_id uuid default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare a jsonb; t public.bin_clearance; cmd smart_bin_private.clearance_door_command;
begin
  a:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  select * into t from public.bin_clearance where bin_code=a->>'bin_code' and status='arrived' and rfid_managed for update;
  if not found then return jsonb_build_object('ok',true,'command',null); end if;
  select * into cmd from smart_bin_private.clearance_door_command where task_id=t.task_id
    order by created_at desc,command_id desc limit 1;
  if cmd.device_id=p_device_id and cmd.claimed_at is not null and cmd.succeeded is null and cmd.expires_at<=clock_timestamp() then
    return jsonb_build_object('ok',true,'command',null,'unconfirmed_command',
      jsonb_build_object('id',cmd.command_id,'task_id',t.task_id,'kind',cmd.kind,'request_id',cmd.claim_request_id));
  end if;
  if cmd.command_id is null or cmd.device_id<>p_device_id or cmd.claimed_at is not null
    or cmd.expires_at<=clock_timestamp() or cmd.collector_id is distinct from smart_bin_private.clearance_collector(t)
    or exists(select 1 from smart_bin_private.clearance_door_command where device_id=p_device_id and claim_request_id=p_request_id)
    then return jsonb_build_object('ok',true,'command',null); end if;
  if cmd.kind='open_door' then
    perform 1 from smart_bin_private.collector_badge where binding_id=cmd.binding_id and collector_id=cmd.collector_id for share;
    if not found then return jsonb_build_object('ok',true,'command',null); end if;
  end if;
  update smart_bin_private.clearance_door_command set claimed_at=clock_timestamp(),claim_request_id=p_request_id where command_id=cmd.command_id;
  return jsonb_build_object('ok',true,'command',jsonb_build_object('id',cmd.command_id,'task_id',t.task_id,
    'kind',cmd.kind,'expires_at',cmd.expires_at));
end $$;
create function public.smart_bin_clearance_result(p_device_id uuid,p_device_secret text,p_task_id uuid,p_command_id uuid,p_success boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a jsonb; t public.bin_clearance; cmd smart_bin_private.clearance_door_command;
begin
  a:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  perform 1 from public.smart_bin where bin_code=a->>'bin_code' for update;
  select * into t from public.bin_clearance where task_id=p_task_id and bin_code=a->>'bin_code' and rfid_managed for update;
  select * into cmd from smart_bin_private.clearance_door_command where command_id=p_command_id and device_id=p_device_id and task_id=t.task_id;
  if not found or cmd.claimed_at is null or p_success is null then return jsonb_build_object('ok',false,'code','unclaimed_command'); end if;
  if cmd.succeeded is not null then
    if cmd.succeeded<>p_success then return jsonb_build_object('ok',false,'code','result_conflict'); end if;
    return jsonb_build_object('ok',true,'replayed',true);
  end if;
  -- Accept a delayed ACK only for the current claim. Never enqueue or redispatch it.
  if t.status<>'arrived' or cmd.command_id<>(select command_id from smart_bin_private.clearance_door_command
      where task_id=t.task_id order by created_at desc,command_id desc limit 1)
    then return jsonb_build_object('ok',false,'code','superseded_command'); end if;
  update smart_bin_private.clearance_door_command set finished_at=clock_timestamp(),succeeded=p_success where command_id=cmd.command_id;
  if cmd.kind='close_door' and p_success then
    update public.bin_clearance set status='awaiting_reading',reported_at=clock_timestamp(),revision=revision+1 where task_id=t.task_id;
    perform smart_bin_notification_private.admins('sb_clearance_reported','Smart Bin emptying reported',
      t.bin_code||' · The station acknowledged the close command. Waiting for a fresh capacity reading.',
      'smart_bin',t.task_id,t.bin_code,'reported:'||t.task_id);
  end if;
  return jsonb_build_object('ok',true,'replayed',false);
end $$;

revoke all on function smart_bin_private.badge_fingerprint(text),smart_bin_private.set_collector_badge(uuid,text,text,uuid),
  smart_bin_private.owner_set_collector_badge(uuid,text),smart_bin_private.mark_clearance_managed(),
  smart_bin_private.door_snapshot(public.bin_clearance),smart_bin_private.clearance_collector(public.bin_clearance),
  smart_bin_private.guard_clearance_report(),smart_bin_private.guard_clearance_journey(),smart_bin_private.collector_door_task(uuid)
  from public,anon,authenticated,service_role;
revoke all on function public.admin_collector_badge(uuid),public.admin_set_collector_badge(uuid,text),
  public.bin_clearance_door_state(uuid),public.save_bin_clearance_photo(uuid,text),public.request_bin_clearance_close(uuid,uuid,text)
  from public,anon,authenticated,service_role;
grant execute on function public.admin_collector_badge(uuid),public.admin_set_collector_badge(uuid,text),
  public.bin_clearance_door_state(uuid),public.save_bin_clearance_photo(uuid,text),public.request_bin_clearance_close(uuid,uuid,text)
  to authenticated;
revoke all on function public.smart_bin_clearance_scan(uuid,text,text,uuid),public.smart_bin_clearance_claim(uuid,text,uuid),
  public.smart_bin_clearance_result(uuid,text,uuid,uuid,boolean) from public,anon,authenticated,service_role;
grant execute on function public.smart_bin_clearance_scan(uuid,text,text,uuid),public.smart_bin_clearance_claim(uuid,text,uuid),
  public.smart_bin_clearance_result(uuid,text,uuid,uuid,boolean) to service_role;
notify pgrst,'reload schema';
commit;
