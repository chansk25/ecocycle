-- LOCAL PROPOSAL ONLY. Obtain approval and take a database backup before deployment.
-- One installation / one place. Backfill all location attributes into smart_bin,
-- preserve bin codes/history; retire UUID bin_id and location_id by owner request.
-- Existing device credentials and session identifiers remain unchanged.
-- with RESTRICT (never CASCADE). Run after the already-deployed Phase 2A.
begin;
set local lock_timeout = '10s';
set local statement_timeout = '120s';
-- Device RPCs lock devices before bins; block new device work in that order.
lock table smart_bin_private.device in access exclusive mode;
lock table public.smart_bin in access exclusive mode;
lock table public.qr_code_session, public.disposal_record in access exclusive mode;

-- Explicit cleanup proposed after the 10 November hosted read-only preflight.
-- Await owner approval for this exact data change together with the migration:
-- TAB + SB-JHR-001 -> SB-JHR-001. Other codes are never trimmed or renamed.
do $$ declare old_row public.smart_bin; new_row public.smart_bin; begin
  select * into old_row from public.smart_bin where bin_code=chr(9)||'SB-JHR-001' for update;
  if found then
    if exists(select 1 from public.smart_bin where bin_code='SB-JHR-001') then
      raise exception 'SB-JHR-001 is already in use. Reconcile the leading-tab code explicitly.';
    end if;
    update public.smart_bin set bin_code='SB-JHR-001'
      where bin_code=chr(9)||'SB-JHR-001' returning * into new_row;
    if (to_jsonb(old_row)-'bin_code') is distinct from (to_jsonb(new_row)-'bin_code') then
      raise exception 'A trigger altered other bin fields during the approved code cleanup. Review it first.';
    end if;
  end if;
end $$;

do $$ begin
  if to_regclass('public.qr_code_session') is null or to_regclass('public.audit_log') is null
    or to_regprocedure('public.current_app_role()') is null then
    raise exception 'Existing Phase 2A, authentication and audit setup are required.';
  end if;
  if to_regclass('public.bin_location') is not null then
    lock table public.bin_location in access exclusive mode;
    if exists(select 1 from pg_attribute where attrelid='public.bin_location'::regclass
      and attnum>0 and not attisdropped and attname not in
        ('location_id','location_name','address','latitude','longitude','operating_status')) then
      raise exception 'Additional bin_location attributes exist. Map them explicitly before merging; no attribute will be discarded.';
    end if;
    if exists(select 1 from public.bin_location l where not exists(select 1 from public.smart_bin b where b.location_id=l.location_id)) then
      raise exception 'Unused locations exist. Reconcile them explicitly before merging; no location will be discarded.';
    end if;
    if exists(select 1 from public.smart_bin group by location_id having count(*)>1) then
      raise exception 'A location has multiple bins. Resolve the one-place-one-bin conflict before merging.';
    end if;
    if exists(select 1 from public.smart_bin b left join public.bin_location l using(location_id) where l.location_id is null) then
      raise exception 'A bin has no matching location. Reconcile it before merging.';
    end if;
    if exists(select 1 from pg_constraint where contype='f' and confrelid='public.bin_location'::regclass
      and conrelid<>'public.smart_bin'::regclass) then
      raise exception 'Another table references bin_location. Review that dependency before merging.';
    end if;
    if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname not in ('pg_catalog','information_schema') and n.nspname not like 'pg_toast%'
      and p.prosrc ilike '%bin_location%'
      and not ((n.nspname='public' and p.proname in ('admin_save_smart_bin','admin_save_smart_bin_location'))
        or (n.nspname='smart_bin_private' and p.proname in ('location_edit_snapshot','lock_available_bin')))) then
      raise exception 'An unexpected function refers to bin_location. Review it before merging.';
    end if;
  end if;
end $$;

-- PL/pgSQL/text-body references are not all tracked by PostgreSQL dependencies.
-- Refuse unknown location-ID consumers instead of silently leaving them broken.
do $$ begin
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname not in ('pg_catalog','information_schema') and n.nspname not like 'pg_toast%'
      and p.prosrc ~ '\mlocation_id\M'
      and not ((n.nspname='public' and p.proname in ('admin_save_smart_bin','admin_save_smart_bin_location'))
        or (n.nspname='smart_bin_private' and p.proname in ('location_edit_snapshot','bin_edit_snapshot','lock_available_bin')))) then
    raise exception 'An unexpected function refers to location_id. Review it before removing that attribute.';
  end if;
end $$;

-- Unknown text-body consumers are not protected by DROP COLUMN alone.
do $$ begin
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname not in ('pg_catalog','information_schema') and n.nspname not like 'pg_toast%'
      and p.prosrc ~ '\moperating_status\M'
      and not ((n.nspname='public' and p.proname in ('admin_save_smart_bin','admin_save_smart_bin_location'))
        or (n.nspname='smart_bin_private' and p.proname in ('location_edit_snapshot','bin_edit_snapshot','lock_available_bin')))) then
    raise exception 'An unexpected function refers to operating_status. Review it before removing that column.';
  end if;
end $$;
-- Hold mapped before-images before backfill, including private credential hashes.
-- These temporary tables are never returned/logged and disappear on commit.
do $$ begin
  create temporary table ecocycle_bin_history_guard(payload jsonb) on commit drop;
  if exists(select 1 from pg_attribute where attrelid='public.smart_bin'::regclass and attname='bin_id' and not attisdropped) then
    create temporary table ecocycle_bin_key_map on commit drop as select bin_id,bin_code from public.smart_bin;
    insert into ecocycle_bin_history_guard select jsonb_build_object(
      'sessions',(select jsonb_agg((to_jsonb(r)-'bin_id')||jsonb_build_object('bin_code',m.bin_code) order by r.qr_session_id)
        from public.qr_code_session r join ecocycle_bin_key_map m on m.bin_id=r.bin_id),
      'disposals',(select jsonb_agg((to_jsonb(r)-'bin_id')||jsonb_build_object('bin_code',m.bin_code) order by r.disposal_id)
        from public.disposal_record r join ecocycle_bin_key_map m on m.bin_id=r.bin_id),
      'devices',(select jsonb_agg((to_jsonb(r)-'bin_id')||jsonb_build_object('bin_code',m.bin_code) order by r.device_id)
        from smart_bin_private.device r join ecocycle_bin_key_map m on m.bin_id=r.bin_id));
  else
    insert into ecocycle_bin_history_guard select jsonb_build_object(
      'sessions',(select jsonb_agg(to_jsonb(r) order by r.qr_session_id) from public.qr_code_session r),
      'disposals',(select jsonb_agg(to_jsonb(r) order by r.disposal_id) from public.disposal_record r),
      'devices',(select jsonb_agg(to_jsonb(r) order by r.device_id) from smart_bin_private.device r));
  end if;
end $$;

alter table public.smart_bin add column if not exists location_name varchar;
alter table public.smart_bin add column if not exists address text;
alter table public.smart_bin add column if not exists latitude numeric;
alter table public.smart_bin add column if not exists longitude numeric;
do $$ begin
  if to_regclass('public.bin_location') is not null then
    alter table public.smart_bin add column if not exists operating_status varchar;
  end if;
end $$;

do $$ declare c record; before_rows jsonb; after_rows jsonb; begin
  if to_regclass('public.bin_location') is not null then
    if exists(select 1 from public.smart_bin b join public.bin_location l using(location_id) where
      (b.location_name is not null and b.location_name is distinct from l.location_name)
      or (b.address is not null and b.address is distinct from l.address)
      or (b.latitude is not null and b.latitude is distinct from l.latitude)
      or (b.longitude is not null and b.longitude is distinct from l.longitude)
      or (b.operating_status is not null and b.operating_status is distinct from l.operating_status)) then
      raise exception 'Conflicting location metadata already exists on smart_bin. Review before merging.';
    end if;
    select jsonb_agg(jsonb_build_array(bin_id,location_id,bin_code,fill_level,status,last_updated) order by bin_id)
      into before_rows from public.smart_bin;
    update public.smart_bin b set location_name=l.location_name,address=l.address,
      latitude=l.latitude,longitude=l.longitude,operating_status=l.operating_status
      from public.bin_location l where l.location_id=b.location_id;
    select jsonb_agg(jsonb_build_array(bin_id,location_id,bin_code,fill_level,status,last_updated) order by bin_id)
      into after_rows from public.smart_bin;
    if before_rows is distinct from after_rows then
      raise exception 'A trigger altered existing bin identity or monitoring during backfill. Review it first.';
    end if;
    for c in select conname from pg_constraint where contype='f' and conrelid='public.smart_bin'::regclass
      and confrelid='public.bin_location'::regclass loop
      execute format('alter table public.smart_bin drop constraint %I',c.conname);
    end loop;
    drop function if exists public.admin_save_smart_bin_location(uuid,text,text,numeric,numeric,text,jsonb);
    drop function if exists smart_bin_private.location_edit_snapshot(public.bin_location);
  end if;
end $$;
drop function if exists public.admin_save_smart_bin(uuid,uuid,text,boolean,jsonb);

alter table public.smart_bin alter column location_name set not null;
alter table public.smart_bin alter column address set not null;
alter table public.smart_bin alter column latitude set not null;
alter table public.smart_bin alter column longitude set not null;

alter table public.smart_bin drop constraint if exists sb_merged_location_values;
alter table public.smart_bin add constraint sb_merged_location_values check(
  length(btrim(location_name)) between 1 and 255 and length(btrim(address)) between 1 and 65535
  and latitude between -90 and 90 and longitude between -180 and 180);
create unique index if not exists sb_single_map_point on public.smart_bin(latitude,longitude);
-- A fixed-size address checksum avoids the B-tree key-size limit for long text.
-- This is not a credential hash. A collision rejects an insert, never admits
-- a duplicate address. MD5(text) is immutable and needs no extension schema.
create unique index if not exists sb_single_address on public.smart_bin
  (md5(regexp_replace(lower(btrim(address)), '\s+', ' ', 'g')));


-- Migrate UUID foreign keys to each bin's existing readable code, atomically.
-- No persistent UUID/code lookup, compatibility ID or extra wallet is created.
lock table public.qr_code_session, public.disposal_record, smart_bin_private.device in access exclusive mode;
do $$ declare constraint_row record; t text; history_before jsonb; history_after jsonb; begin
  if exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname not in ('pg_catalog','information_schema') and n.nspname not like 'pg_toast%'
      and p.prosrc ~ '\m(p_)?bin_id\M'
      and not ((n.nspname='public' and p.proname in ('create_smart_bin_qr_session','provision_smart_bin_device',
        'smart_bin_device_telemetry','verify_smart_bin_qr_session','abort_smart_bin_session','record_smart_bin_disposal',
        'admin_save_smart_bin','admin_save_smart_bin_location'))
      or (n.nspname='smart_bin_private' and p.proname in ('authenticate_device','lock_available_bin',
        'bin_edit_snapshot','require_idle_bins','location_edit_snapshot')))) then
    raise exception 'An unexpected function refers to bin_id. Review it before changing the identifier.';
  end if;
  if exists(select 1 from public.smart_bin where bin_code is null or bin_code !~ '^[A-Z0-9][A-Z0-9_-]{0,49}$') then
    raise exception 'Existing bin codes must be unique permanent codes of 1-50 uppercase letters, numbers, hyphens or underscores. Reconcile explicitly; no code is renamed automatically.';
  end if;
  if exists(select 1 from pg_attribute where attrelid='public.smart_bin'::regclass and attname='bin_id' and not attisdropped) then
    if exists(select 1 from pg_constraint where contype='f' and confrelid='public.smart_bin'::regclass
      and conrelid not in ('public.qr_code_session'::regclass,'public.disposal_record'::regclass,'smart_bin_private.device'::regclass)) then
      raise exception 'Another table references smart_bin. Map its identifier explicitly before conversion.';
    end if;
    -- Do not silently change custom referential actions or differently shaped links.
    if exists(select 1 from pg_constraint c where c.contype='f'
      and c.conrelid in ('public.qr_code_session'::regclass,'public.disposal_record'::regclass,'smart_bin_private.device'::regclass)
      and exists(select 1 from pg_attribute a where a.attrelid=c.conrelid and a.attnum=any(c.conkey) and a.attname='bin_id')
      and (c.confupdtype<>'a' or c.confdeltype<>'a' or c.confmatchtype<>'s' or c.condeferrable or not c.convalidated
        or not ((array(select a.attname::text from unnest(c.conkey) with ordinality k(n,o)
          join pg_attribute a on a.attrelid=c.conrelid and a.attnum=k.n order by k.o)=array['bin_id']
            and c.confrelid='public.smart_bin'::regclass
            and array(select a.attname::text from unnest(c.confkey) with ordinality k(n,o)
              join pg_attribute a on a.attrelid=c.confrelid and a.attnum=k.n order by k.o)=array['bin_id'])
          or (c.conrelid='public.disposal_record'::regclass and c.confrelid='public.qr_code_session'::regclass
            and array(select a.attname::text from unnest(c.conkey) with ordinality k(n,o)
              join pg_attribute a on a.attrelid=c.conrelid and a.attnum=k.n order by k.o)=array['qr_session_id','customer_id','bin_id']
            and array(select a.attname::text from unnest(c.confkey) with ordinality k(n,o)
              join pg_attribute a on a.attrelid=c.confrelid and a.attnum=k.n order by k.o)=array['qr_session_id','customer_id','bin_id'])))) then
      raise exception 'Custom bin foreign-key semantics exist. Review them before conversion.';
    end if;
    select payload into history_before from ecocycle_bin_history_guard;
    for constraint_row in select c.conrelid::regclass as rel,c.conname from pg_constraint c where c.contype='f'
      and c.conrelid in ('public.qr_code_session'::regclass,'public.disposal_record'::regclass,'smart_bin_private.device'::regclass)
      and exists(select 1 from pg_attribute a where a.attrelid=c.conrelid and a.attnum=any(c.conkey) and a.attname='bin_id') loop
      execute format('alter table %s drop constraint %I',constraint_row.rel,constraint_row.conname);
    end loop;
    foreach t in array array['public.qr_code_session','public.disposal_record','smart_bin_private.device'] loop
      execute format('alter table %s alter column bin_id type varchar using bin_id::text',t);
      execute format('update %s r set bin_id=m.bin_code from ecocycle_bin_key_map m where r.bin_id=m.bin_id::text',t);
      execute format('alter table %s rename column bin_id to bin_code',t);
    end loop;
    select jsonb_build_object(
      'sessions',(select jsonb_agg(to_jsonb(r) order by r.qr_session_id) from public.qr_code_session r),
      'disposals',(select jsonb_agg(to_jsonb(r) order by r.disposal_id) from public.disposal_record r),
      'devices',(select jsonb_agg(to_jsonb(r) order by r.device_id) from smart_bin_private.device r)) into history_after;
    if history_before is distinct from history_after then
      raise exception 'A trigger altered linked history or device state during key conversion. Review it before migration.';
    end if;
    -- RESTRICT protects tracked view/policy dependencies. No CASCADE deletion.
    alter table public.smart_bin drop column bin_id restrict;
    for constraint_row in select c.conname from pg_constraint c where c.conrelid='public.smart_bin'::regclass and c.contype='u'
      and c.conkey=array[(select attnum from pg_attribute where attrelid='public.smart_bin'::regclass and attname='bin_code')]::smallint[] loop
      execute format('alter table public.smart_bin drop constraint %I',constraint_row.conname);
    end loop;
    alter table public.smart_bin add constraint smart_bin_pkey primary key(bin_code);
    alter table public.qr_code_session add constraint sb_session_bin_code_fk foreign key(bin_code) references public.smart_bin(bin_code);
    alter table smart_bin_private.device add constraint sb_device_bin_code_fk foreign key(bin_code) references public.smart_bin(bin_code);
    alter table public.disposal_record add constraint sb_disposal_bin_code_fk foreign key(bin_code) references public.smart_bin(bin_code);
    alter table public.disposal_record add constraint sb_disposal_session_code_fk foreign key(qr_session_id,customer_id,bin_code)
      references public.qr_code_session(qr_session_id,customer_id,bin_code);
  end if;
end $$;
alter table public.smart_bin drop constraint if exists sb_permanent_bin_code;
alter table public.smart_bin add constraint sb_permanent_bin_code check(bin_code ~ '^[A-Z0-9][A-Z0-9_-]{0,49}$');

-- Remove obsolete UUID overloads instead of maintaining two identifier systems.
drop function if exists public.create_smart_bin_qr_session(uuid);
drop function if exists public.provision_smart_bin_device(uuid,text);
drop function if exists public.admin_save_smart_bin(uuid,text,text,text,numeric,numeric,text,jsonb);
drop function if exists smart_bin_private.lock_available_bin(uuid);
drop function if exists smart_bin_private.require_idle_bins(uuid[],boolean);
drop function if exists smart_bin_private.audit_management(uuid,text,text,uuid,jsonb,jsonb);

-- Remove the separate operating state after mapping legacy closures safely.
-- Existing offline/maintenance bins require an explicit healthy-device enable.
create temporary table ecocycle_status_contract(
  status varchar,
  constraint legacy_status check(status in ('normal','almost_full','full','offline','maintenance')),
  constraint single_status check(status in ('normal','almost_full','full','unavailable')),
  -- pg_get_constraintdef -> SQL round trips may push the array text cast
  -- into each varchar literal. Recognize only these exact equivalent enums.
  constraint legacy_status_element_casts check(status::text=any(array[
    ('normal'::varchar)::text,('almost_full'::varchar)::text,('full'::varchar)::text,
    ('offline'::varchar)::text,('maintenance'::varchar)::text])),
  constraint single_status_element_casts check(status::text=any(array[
    ('normal'::varchar)::text,('almost_full'::varchar)::text,('full'::varchar)::text,
    ('unavailable'::varchar)::text]))
) on commit drop;
do $$ declare constraint_row record; before_rows jsonb; after_rows jsonb; begin
  for constraint_row in select oid,conname,pg_get_expr(conbin,conrelid) as expr from pg_constraint
    where conrelid='public.smart_bin'::regclass and contype='c'
      and conkey=array[(select attnum from pg_attribute where attrelid='public.smart_bin'::regclass and attname='status')]::smallint[] loop
    if constraint_row.expr not in (select pg_get_expr(conbin,conrelid) from pg_constraint where conrelid='ecocycle_status_contract'::regclass) then
      raise exception 'A custom status constraint exists. Review it before changing the status values.';
    end if;
    execute format('alter table public.smart_bin drop constraint %I',constraint_row.conname);
  end loop;
  if exists(select 1 from pg_attribute where attrelid='public.smart_bin'::regclass and attname='operating_status' and not attisdropped) then
  select jsonb_agg((to_jsonb(b)-'operating_status')||jsonb_build_object('status',
    case when b.operating_status<>'active' or b.status in ('offline','maintenance') then 'unavailable' else b.status end)
    order by b.bin_code) into before_rows from public.smart_bin b;
  update public.smart_bin set status=case when operating_status<>'active' or status in ('offline','maintenance')
    then 'unavailable' else status end;
  alter table public.smart_bin drop constraint if exists sb_merged_location_values;
  alter table public.smart_bin drop column operating_status restrict;
  select jsonb_agg(to_jsonb(b) order by b.bin_code) into after_rows from public.smart_bin b;
  if before_rows is distinct from after_rows then
    raise exception 'A trigger altered bin fields during status conversion. Review it first.';
  end if;
  end if;
end $$;
alter table public.smart_bin drop constraint if exists sb_merged_location_values;
alter table public.smart_bin add constraint sb_merged_location_values check(
  length(btrim(location_name)) between 1 and 255 and length(btrim(address)) between 1 and 65535
  and latitude between -90 and 90 and longitude between -180 and 180);
alter table public.smart_bin add constraint sb_single_status check(status in ('normal','almost_full','full','unavailable'));
alter table public.smart_bin alter column status set default 'unavailable';
drop function if exists public.admin_save_smart_bin(text,text,text,numeric,numeric,text,jsonb);

-- Freshness is independent of the manual Unavailable latch. This helper allows
-- an admin to enable only against real, recent device evidence.
create or replace function smart_bin_private.require_fresh_monitoring(b public.smart_bin) returns void
language plpgsql set search_path='' as $$ begin
  if b.last_updated<clock_timestamp()-interval '5 minutes'
    or b.last_updated>clock_timestamp()+interval '5 seconds'
    or not exists(select 1 from smart_bin_private.device where bin_code=b.bin_code and revoked_at is null
      and last_seen_at>=clock_timestamp()-interval '90 seconds' and telemetry_sequence>=0
      and telemetry_sampled_at>=clock_timestamp()-interval '5 minutes'
      and telemetry_sampled_at<=clock_timestamp()+interval '5 seconds') then
    raise exception 'Fresh device telemetry is required before enabling this bin.' using errcode='22023';
  end if;
end $$;
create or replace function smart_bin_private.lock_available_bin(p_bin_code text) returns void
language plpgsql set search_path='' as $$ declare b public.smart_bin; begin
  select * into b from public.smart_bin where bin_code=p_bin_code for update;
  if not found or b.status not in ('normal','almost_full') or b.fill_level>=90 then
    raise exception 'Bin unavailable.';
  end if;
  begin
    perform smart_bin_private.require_fresh_monitoring(b);
  exception when sqlstate '22023' then raise exception 'Bin unavailable or monitoring is stale.';
  end;
end $$;
-- Unknown tracked table/column dependencies stop the transaction.
drop table if exists public.bin_location restrict;
alter table public.smart_bin drop column if exists location_id restrict;

-- Existing Phase 2A security flow, with bin_code references.
create or replace function public.create_smart_bin_qr_session(p_bin_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_customer uuid; v_secret text; s public.qr_code_session; v_now timestamptz;
begin
  select customer_id into v_customer from public.customer where user_id = auth.uid();
  perform smart_bin_private.lock_customer(v_customer);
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
  insert into public.qr_code_session(customer_id, bin_code, created_at, expired_at)
    values(v_customer, p_bin_code, v_now, v_now + interval '120 seconds') returning * into s;
  insert into smart_bin_private.session_secret values(s.qr_session_id, smart_bin_private.hash_secret(v_secret));
  insert into smart_bin_private.event(event_type, qr_session_id, actor_id)
    values('qr.created', s.qr_session_id, auth.uid());
  return jsonb_build_object('qr_session_id', s.qr_session_id, 'bin_code', s.bin_code,
    'session_status', s.session_status, 'created_at', s.created_at, 'expired_at', s.expired_at,
    'server_time', v_now, 'qr_payload', 'ecocycle:disposal:v1:' || s.qr_session_id || ':' || v_secret);
end $$;

create or replace function public.provision_smart_bin_device(p_bin_code text, p_label text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_secret text := smart_bin_private.new_secret(); v_device uuid;
begin
  -- Serialize provisioners, then lock devices before bins like device RPCs.
  perform pg_advisory_xact_lock(hashtextextended(p_bin_code::text, 7412));
  perform 1 from public.smart_bin where bin_code = p_bin_code;
  if not found then raise exception 'Bin not found.'; end if;
  update smart_bin_private.device set revoked_at = now() where bin_code = p_bin_code and revoked_at is null;
  insert into smart_bin_private.device(bin_code, label, secret_hash)
    values(p_bin_code, trim(p_label), smart_bin_private.hash_secret(v_secret)) returning device_id into v_device;
  insert into smart_bin_private.event(event_type, device_id) values('device.provisioned', v_device);
  return jsonb_build_object('device_id', v_device, 'device_secret', v_secret, 'bin_code', p_bin_code);
end $$;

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
  return jsonb_build_object('ok', true, 'bin_code', d.bin_code);
end $$;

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
    last_seen_at = v_now where device_id = p_device_id;
  return jsonb_build_object('ok', true, 'replayed', false, 'status', v_status, 'last_updated', v_now);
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
      and closed_at is null and evidence_deadline > v_now and (bin_code = v_bin or customer_id = v_customer)) then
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

create or replace function public.abort_smart_bin_session(
  p_device_id uuid, p_device_secret text, p_qr_session_id uuid, p_request_id uuid
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare a jsonb; s public.qr_code_session;
begin
  a := smart_bin_private.authenticate_device(p_device_id, p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  perform 1 from public.smart_bin where bin_code = (a->>'bin_code') for update;
  select * into s from public.qr_code_session where qr_session_id = p_qr_session_id for update;
  if not found or s.bin_code <> (a->>'bin_code') or s.session_status <> 'used'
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
declare a jsonb; s public.qr_code_session; d public.disposal_record; v_bin text;
begin
  a := smart_bin_private.authenticate_device(p_device_id, p_device_secret);
  if not (a->>'ok')::boolean then return a; end if;
  v_bin := (a->>'bin_code');
  if p_event_id is null then return jsonb_build_object('ok', false, 'code', 'invalid_event'); end if;
  -- The authenticated device can finish an already-authorized physical deposit
  -- even if a bin becomes full/account closes meanwhile. It earns no points.
  perform 1 from public.smart_bin where bin_code = v_bin for update;
  select * into s from public.qr_code_session where qr_session_id = p_qr_session_id for update;
  if not found or s.bin_code <> v_bin or s.session_status <> 'used'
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
  insert into public.disposal_record(customer_id, bin_code, qr_session_id, recorded_by_device_id, device_event_id, disposed_at)
    values(s.customer_id, s.bin_code, s.qr_session_id, p_device_id, p_event_id, clock_timestamp()) returning * into d;
  update public.qr_code_session set closed_at = clock_timestamp() where qr_session_id = p_qr_session_id;
  insert into smart_bin_private.event(event_type, qr_session_id, device_id)
    values('disposal.pending', p_qr_session_id, p_device_id);
  return jsonb_build_object('ok', true, 'disposal_id', d.disposal_id, 'disposal_status', 'pending', 'replayed', false);
end $$;
create or replace function smart_bin_private.admin_actor() returns uuid
language plpgsql security definer set search_path='' as $$
declare actor uuid := auth.uid();
begin
  perform 1 from public.profiles where id=actor and role='admin' and status='active' for share;
  if not found then raise exception 'An active administrator account is required.' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(hashtext('ecocycle.smart_bin.admin_management')::bigint);
  return actor;
end $$;

create or replace function smart_bin_private.bin_edit_snapshot(b public.smart_bin) returns jsonb
language sql immutable set search_path='' as $$
  select jsonb_build_object('bin_code',b.bin_code,
    'location_name',b.location_name,'address',b.address,'latitude',b.latitude,'longitude',b.longitude,
    'is_unavailable',b.status='unavailable');
$$;

create or replace function smart_bin_private.require_idle_bins(ids text[], metadata_change boolean) returns void
language plpgsql set search_path='' as $$
begin
  if exists(select 1 from public.qr_code_session s where s.bin_code=any(ids) and
    ((s.session_status='used' and s.closed_at is null and s.evidence_deadline>clock_timestamp())
    or (metadata_change and s.session_status='active' and s.closed_at is null and s.expired_at>clock_timestamp()))) then
    raise exception 'Wait for active QR sessions or deposits to finish, then try again.' using errcode='55000';
  end if;
end $$;

-- Audit insertion is transactional: if it fails, the management change rolls back.
-- Only public directory metadata is logged, never device/QR secrets or profiles.
create or replace function smart_bin_private.audit_management(
  actor uuid, action_name text, kind text, id text, before_row jsonb, after_row jsonb
) returns void language plpgsql set search_path='' as $$
begin
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
  values(actor,'admin',action_name,kind,id::text,'Smart Bin directory updated',
    jsonb_build_object('before',before_row,'after',after_row));
end $$;

create or replace function public.admin_save_smart_bin(
  p_bin_code text,p_location_name text,p_address text,p_latitude numeric,
  p_longitude numeric,p_accepting_disposals boolean,p_expected jsonb default null
) returns text language plpgsql security definer set search_path='' as $$
declare actor uuid; old_row public.smart_bin; new_row public.smart_bin; metadata_change boolean; moved boolean; desired_status text;
begin
  actor:=smart_bin_private.admin_actor();
  if p_bin_code is null or p_bin_code !~ '^[A-Z0-9][A-Z0-9_-]{0,49}$'
    or nullif(btrim(p_location_name),'') is null or length(btrim(p_location_name))>255
    or nullif(btrim(p_address),'') is null or length(btrim(p_address))>65535
    or p_latitude is null or not(p_latitude between -90 and 90)
    or p_longitude is null or not(p_longitude between -180 and 180)
    or p_accepting_disposals is null then
    raise exception 'Provide a bin code, location name, address, valid coordinates and enable setting.' using errcode='22023';
  end if;
  if p_expected is not null and p_expected->>'bin_code' is distinct from p_bin_code then
    raise exception 'A registered bin code cannot be changed.' using errcode='22023';
  end if;
  select * into old_row from public.smart_bin where bin_code=p_bin_code for update;
  if found then
    moved:=old_row.latitude<>p_latitude or old_row.longitude<>p_longitude;
    metadata_change:=old_row.location_name is distinct from btrim(p_location_name)
      or old_row.address is distinct from btrim(p_address) or moved;
    if not metadata_change and (old_row.status<>'unavailable')=p_accepting_disposals then return p_bin_code; end if;
    if p_expected is null then raise exception 'This permanent bin code is already registered.' using errcode='23505'; end if;
    if smart_bin_private.bin_edit_snapshot(old_row) is distinct from p_expected then
      raise exception 'This bin changed. Close the editor, refresh and try again.' using errcode='40001';
    end if;
    perform smart_bin_private.require_idle_bins(array[p_bin_code],metadata_change);
    desired_status:=old_row.status;
    if moved or not p_accepting_disposals then desired_status:='unavailable';
    elsif old_row.status='unavailable' then
      perform smart_bin_private.require_fresh_monitoring(old_row);
      desired_status:=case when old_row.fill_level>=90 then 'full' when old_row.fill_level>=70 then 'almost_full' else 'normal' end;
    end if;
    update public.smart_bin set location_name=btrim(p_location_name),address=btrim(p_address),
      latitude=p_latitude,longitude=p_longitude,status=desired_status
      where bin_code=p_bin_code returning * into new_row;
    if new_row.fill_level is distinct from old_row.fill_level or new_row.last_updated is distinct from old_row.last_updated then
      raise exception 'Monitoring fields changed unexpectedly. Ask the project administrator to review bin triggers.';
    end if;
  else
    if p_expected is not null then raise exception 'This bin no longer exists. Refresh the directory.' using errcode='40001'; end if;
    if p_accepting_disposals then
      raise exception 'Register the bin as unavailable first, then enable it after fresh device telemetry.' using errcode='22023';
    end if;
    insert into public.smart_bin(bin_code,location_name,address,latitude,longitude,status)
      values(p_bin_code,btrim(p_location_name),btrim(p_address),p_latitude,p_longitude,'unavailable') returning * into new_row;
  end if;
  perform smart_bin_private.audit_management(actor,
    case when old_row.bin_code is null then 'smart_bin.registered' else 'smart_bin.updated' end,
    'smart_bin',p_bin_code,to_jsonb(old_row),to_jsonb(new_row));
  return p_bin_code;
end $$;

create or replace function smart_bin_private.preserve_bin_code() returns trigger
language plpgsql set search_path='' as $$ begin
  if new.bin_code is distinct from old.bin_code then
    raise exception 'A registered bin code cannot be changed.' using errcode='22023';
  end if;
  return new;
end $$;
drop trigger if exists sb_permanent_bin_code on public.smart_bin;
create trigger sb_permanent_bin_code before update of bin_code on public.smart_bin
  for each row execute function smart_bin_private.preserve_bin_code();
revoke insert,update,delete,truncate,references,trigger on public.smart_bin from public,anon,authenticated;
revoke insert(bin_code,fill_level,status,last_updated,location_name,address,latitude,longitude),
  update(bin_code,fill_level,status,last_updated,location_name,address,latitude,longitude),
  references(bin_code,fill_level,status,last_updated,location_name,address,latitude,longitude)
  on public.smart_bin from public,anon,authenticated;
alter table public.smart_bin enable row level security;
drop policy if exists sb_directory_read on public.smart_bin;
create policy sb_directory_read on public.smart_bin for select to authenticated
  using(public.current_app_role() in ('admin','customer','collector'));
grant select on public.smart_bin to authenticated;
do $$ begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
    and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='smart_bin') then
    alter publication supabase_realtime add table public.smart_bin;
  end if;
end $$;
revoke all on function smart_bin_private.admin_actor(),smart_bin_private.bin_edit_snapshot(public.smart_bin),
  smart_bin_private.require_idle_bins(text[],boolean),smart_bin_private.audit_management(uuid,text,text,text,jsonb,jsonb),
  smart_bin_private.lock_available_bin(text) from public,anon,authenticated,service_role;
revoke all on function public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb) to authenticated;
-- Default EXECUTE grants must not make provisioning or device RPCs user-callable.
revoke all on all functions in schema smart_bin_private from public, anon, authenticated;
revoke all on function public.create_smart_bin_qr_session(text), public.cancel_smart_bin_qr_session(uuid)
  from public, anon, authenticated;
grant execute on function public.create_smart_bin_qr_session(text), public.cancel_smart_bin_qr_session(uuid) to authenticated;
revoke all on function public.provision_smart_bin_device(text,text), public.revoke_smart_bin_device(uuid),
  public.smart_bin_device_telemetry(uuid,text,bigint,numeric,timestamptz), public.abort_smart_bin_session(uuid,text,uuid,uuid),
  public.smart_bin_device_heartbeat(uuid,text), public.verify_smart_bin_qr_session(uuid,text,uuid,text,uuid),
  public.record_smart_bin_disposal(uuid,text,uuid,uuid), public.expire_smart_bin_sessions()
  from public, anon, authenticated;
grant execute on function public.provision_smart_bin_device(text,text), public.revoke_smart_bin_device(uuid),
  public.smart_bin_device_telemetry(uuid,text,bigint,numeric,timestamptz), public.abort_smart_bin_session(uuid,text,uuid,uuid),
  public.smart_bin_device_heartbeat(uuid,text), public.verify_smart_bin_qr_session(uuid,text,uuid,text,uuid),
  public.record_smart_bin_disposal(uuid,text,uuid,uuid), public.expire_smart_bin_sessions() to service_role;


do $$ declare expected_rows jsonb; actual_rows jsonb; begin
  if to_regclass('pg_temp.ecocycle_bin_history_guard') is not null then
    select payload into expected_rows from ecocycle_bin_history_guard;
    select jsonb_build_object(
      'sessions',(select jsonb_agg(to_jsonb(r) order by r.qr_session_id) from public.qr_code_session r),
      'disposals',(select jsonb_agg(to_jsonb(r) order by r.disposal_id) from public.disposal_record r),
      'devices',(select jsonb_agg(to_jsonb(r) order by r.device_id) from smart_bin_private.device r)) into actual_rows;
    if expected_rows is distinct from actual_rows then raise exception 'A trigger altered linked history during migration.'; end if;
  end if;
end $$;
notify pgrst,'reload schema';
commit;
