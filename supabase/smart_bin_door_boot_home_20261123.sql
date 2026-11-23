-- Apply after smart_bin_clearance_door_20261121.sql.
begin;
set local lock_timeout = '8s';

-- A lost response, host restart or repeated query cannot authorize a second
-- move for the same ESP32 boot. A denied boot remains denied after the visit.
create table smart_bin_private.door_boot_check (
  device_id uuid not null references smart_bin_private.device(device_id) on delete cascade,
  boot_id text not null check (boot_id ~ '^[A-P]{16}$'),
  bin_code varchar not null references public.smart_bin(bin_code),
  guard_until timestamptz,
  primary key (device_id, boot_id)
);
create index door_boot_guard on smart_bin_private.door_boot_check(bin_code,guard_until)
  where guard_until is not null;
alter table smart_bin_private.door_boot_check enable row level security;
revoke all on smart_bin_private.door_boot_check from public, anon, authenticated, service_role;

-- Both a newly active visit and the boot check take this per-bin lock. Once
-- granted, keep the short guard through the actuation deadline plus settling
-- time, including when the HTTP reply is lost. Existing clearances keep moving
-- through their ordinary photo/close/report workflow.
create function smart_bin_private.guard_start_during_door_home() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.status not in ('en_route','arrived') then return new; end if;
  if tg_op='UPDATE' and old.status=new.status and old.bin_code=new.bin_code then return new; end if;
  perform pg_advisory_xact_lock(735032,hashtext(new.bin_code));
  if exists (select 1 from smart_bin_private.door_boot_check
    where bin_code=new.bin_code and guard_until>clock_timestamp()) then
    raise exception 'The bin is returning its collection door to the closed position. Try again in a few seconds.'
      using errcode='55000';
  end if;
  return new;
end $$;
create trigger wait_for_bin_door_home before insert or update of status,bin_code on public.bin_clearance
  for each row execute function smart_bin_private.guard_start_during_door_home();
revoke all on function smart_bin_private.guard_start_during_door_home() from public,anon,authenticated,service_role;

create function public.smart_bin_door_boot_home(p_device_id uuid,p_device_secret text,p_boot_id text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare a jsonb; bin text; reason text; valid_until timestamptz;
begin
  a:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  if p_boot_id is null or p_boot_id !~ '^[A-P]{16}$' then
    return jsonb_build_object('ok',false,'code','invalid_boot');
  end if;
  bin:=a->>'bin_code';
  perform pg_advisory_xact_lock(735032,hashtext(bin));
  if exists(select 1 from smart_bin_private.door_boot_check where device_id=p_device_id and boot_id=p_boot_id) then
    return jsonb_build_object('ok',true,'boot_id',p_boot_id,'allow_home',false,'reason','already_checked','expires_at',null);
  end if;
  if not exists(select 1 from public.smart_bin where bin_code=bin and archived_at is null
    and status in ('normal','almost_full','full')) then reason:='bin_unavailable';
  elsif exists(select 1 from public.bin_clearance where bin_code=bin and status in ('en_route','arrived')) then
    reason:='collector_active';
  elsif exists (
    select 1 from (
      select cmd.kind,cmd.succeeded from smart_bin_private.clearance_door_command cmd
        join public.bin_clearance t using(task_id)
        where t.bin_code=bin and (cmd.claimed_at is not null or cmd.expires_at>clock_timestamp())
        order by cmd.created_at desc,cmd.command_id desc limit 1
    ) latest where latest.kind<>'close_door' or latest.succeeded is not true
  ) then reason:='door_unconfirmed';
  else
    reason:='idle';
    valid_until:=clock_timestamp()+interval '6 seconds';
  end if;
  insert into smart_bin_private.door_boot_check(device_id,boot_id,bin_code,guard_until)
    values(p_device_id,p_boot_id,bin,valid_until+interval '3 seconds');
  return jsonb_build_object('ok',true,'boot_id',p_boot_id,'allow_home',reason='idle',
    'reason',reason,'expires_at',valid_until);
end $$;
revoke all on function public.smart_bin_door_boot_home(uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.smart_bin_door_boot_home(uuid,text,text) to service_role;
notify pgrst,'reload schema';
commit;
