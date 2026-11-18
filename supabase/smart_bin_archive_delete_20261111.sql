-- LOCAL ONLY. Review and explicit owner approval required before shared SQL.
-- Adds retirement metadata, not a fifth bin status. No existing bin is archived.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';

do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure(
    'public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb)')
    and md5(replace(prosrc,E'\r\n',E'\n'))='56a5e98c75b5a4962bf0677abe134980') then
    raise exception 'Unexpected bin-management version. Review before installing archive/delete.';
  end if;
end $$;
alter table public.smart_bin add column if not exists archived_at timestamptz;
do $$ begin
  if not exists(select 1 from pg_attribute where attrelid='public.smart_bin'::regclass
    and attname='archived_at' and atttypid='timestamptz'::regtype and not attnotnull and not attisdropped) then
    raise exception 'Unexpected archived_at attribute. Review before installing archive/delete.';
  end if;
end $$;
comment on column public.smart_bin.archived_at is
  'Permanent retirement time; NULL means current. Existing four status values are unchanged.';
alter table public.smart_bin drop constraint if exists sb_archived_unavailable;
alter table public.smart_bin add constraint sb_archived_unavailable
  check(archived_at is null or status='unavailable');

-- A permissive legacy read policy must not expose archived directory rows.
drop policy if exists sb_directory_not_archived on public.smart_bin;
create policy sb_directory_not_archived on public.smart_bin as restrictive
  for select to authenticated using(archived_at is null or public.current_app_role()='admin');

-- Preserve retirement and all directory metadata once archived. Also prevents
-- existing save/telemetry functions from re-enabling an archived row.
create or replace function smart_bin_private.preserve_archived_bin() returns trigger
language plpgsql set search_path='' as $$ begin
  if old.archived_at is not null and new is distinct from old then
    raise exception 'This bin is archived and cannot be edited or enabled.' using errcode='55000';
  end if;
  return new;
end $$;
drop trigger if exists sb_preserve_archived_bin on public.smart_bin;
create trigger sb_preserve_archived_bin before update on public.smart_bin
  for each row execute function smart_bin_private.preserve_archived_bin();

-- Block new device registration even through the existing privileged
-- provisioner. The row lock serializes this check against retirement/deletion.
create or replace function smart_bin_private.require_current_device_bin() returns trigger
language plpgsql set search_path='' as $$ begin
  perform 1 from public.smart_bin where bin_code=new.bin_code and archived_at is null for update;
  if not found then
    raise exception 'An archived or missing bin cannot register an ESP32.' using errcode='55000';
  end if;
  return new;
end $$;
drop trigger if exists sb_current_device_bin on smart_bin_private.device;
create trigger sb_current_device_bin before insert or update of bin_code on smart_bin_private.device
  for each row execute function smart_bin_private.require_current_device_bin();

-- Admin-only query with literal substring search and server-computed delete
-- eligibility. No device IDs, secrets, customer data or tokens are returned.
create or replace function public.admin_list_smart_bins(
  p_search text default '',p_status text default 'all',p_offset integer default 0
) returns jsonb language plpgsql stable security definer set search_path='' as $$ begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501';
  end if;
  if p_search is null or length(p_search)>80 or p_status is null or p_status not in
    ('all','normal','almost_full','full','unavailable','archived')
    or p_offset is null or p_offset<0 or p_offset%25<>0 then
    raise exception 'Choose valid Smart Bin search, status and page settings.' using errcode='22023';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(page) order by page.bin_code) from (
    select b.bin_code,b.fill_level,b.status,b.last_updated,b.location_name,b.address,
      b.latitude,b.longitude,b.archived_at, (b.archived_at is null
      and not exists(select 1 from public.disposal_record d where d.bin_code=b.bin_code)
      and not exists(select 1 from public.qr_code_session s where s.bin_code=b.bin_code)
      and not exists(select 1 from smart_bin_private.device d where d.bin_code=b.bin_code)) as can_delete
    from public.smart_bin b
    where ((p_status='archived' and b.archived_at is not null)
      or (p_status<>'archived' and b.archived_at is null and (p_status='all' or b.status=p_status)))
      and (btrim(p_search)='' or strpos(lower(b.bin_code),lower(btrim(p_search)))>0
        or strpos(lower(b.location_name),lower(btrim(p_search)))>0
        or strpos(lower(b.address),lower(btrim(p_search)))>0)
    order by b.bin_code offset p_offset limit 26
  ) page),'[]'::jsonb);
end $$;

create or replace function public.admin_archive_smart_bin(p_bin_code text,p_expected jsonb)
returns text language plpgsql security definer set search_path='' as $$
declare actor uuid; before_row public.smart_bin; after_row public.smart_bin;
begin
  actor:=smart_bin_private.admin_actor();
  if p_bin_code is null or p_bin_code !~ '^[A-Z0-9][A-Z0-9_-]{0,49}$' or p_expected is null then
    raise exception 'Select a bin and refresh its details before archiving.' using errcode='22023';
  end if;
  -- Same provisioner advisory key; device-before-bin order matches hardware.
  perform pg_advisory_xact_lock(hashtextextended(p_bin_code,7412));
  perform 1 from smart_bin_private.device where bin_code=p_bin_code order by device_id for update;
  select * into before_row from public.smart_bin where bin_code=p_bin_code for update;
  if not found then raise exception 'This bin no longer exists. Refresh the directory.' using errcode='40001'; end if;
  -- Safe retry after a lost successful response; no duplicate audit writes.
  if before_row.archived_at is not null then return p_bin_code; end if;
  if smart_bin_private.bin_edit_snapshot(before_row) is distinct from p_expected then
    raise exception 'This bin changed. Close the confirmation, refresh and try again.' using errcode='40001';
  end if;
  perform smart_bin_private.require_idle_bins(array[p_bin_code],true);
  update smart_bin_private.device set revoked_at=clock_timestamp()
    where bin_code=p_bin_code and revoked_at is null;
  update public.smart_bin set status='unavailable',archived_at=clock_timestamp()
    where bin_code=p_bin_code returning * into after_row;
  if not found or after_row.archived_at is null or after_row.status<>'unavailable'
    or (to_jsonb(after_row)-'status'-'archived_at') is distinct from
      (to_jsonb(before_row)-'status'-'archived_at') then
    raise exception 'Unexpected bin changes prevented archiving. Ask the project administrator to check bin triggers.' using errcode='55000';
  end if;
  perform smart_bin_private.audit_management(actor,'smart_bin.archived','smart_bin',p_bin_code,
    to_jsonb(before_row),to_jsonb(after_row));
  return p_bin_code;
end $$;

create or replace function public.admin_delete_smart_bin(p_bin_code text,p_expected jsonb)
returns text language plpgsql security definer set search_path='' as $$
declare actor uuid; before_row public.smart_bin;
begin
  actor:=smart_bin_private.admin_actor();
  if p_bin_code is null or p_bin_code !~ '^[A-Z0-9][A-Z0-9_-]{0,49}$' or p_expected is null then
    raise exception 'Select a bin and refresh its details before deleting.' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_bin_code,7412));
  perform 1 from smart_bin_private.device where bin_code=p_bin_code order by device_id for update;
  select * into before_row from public.smart_bin where bin_code=p_bin_code for update;
  if not found then raise exception 'This bin no longer exists. Refresh the directory.' using errcode='40001'; end if;
  if before_row.archived_at is not null then
    raise exception 'Archived bins are kept for reference and cannot be deleted.' using errcode='55000';
  end if;
  if smart_bin_private.bin_edit_snapshot(before_row) is distinct from p_expected then
    raise exception 'This bin changed. Close the confirmation, refresh and try again.' using errcode='40001';
  end if;
  if exists(select 1 from public.disposal_record where bin_code=p_bin_code)
    or exists(select 1 from public.qr_code_session where bin_code=p_bin_code)
    or exists(select 1 from smart_bin_private.device where bin_code=p_bin_code) then
    raise exception 'This bin has linked records and cannot be deleted. Archive it instead.' using errcode='55000';
  end if;
  if exists(select 1 from pg_constraint where contype='f'
    and confrelid='public.smart_bin'::regclass and confdeltype not in ('a','r')) then
    raise exception 'Unexpected cascading bin references. Ask the project administrator to review them before deleting.' using errcode='55000';
  end if;
  -- Existing restrictive foreign keys remain the final concurrency safeguard.
  delete from public.smart_bin where bin_code=p_bin_code;
  if not found then
    raise exception 'Deletion was not completed. Ask the project administrator to check bin triggers.' using errcode='55000';
  end if;
  perform smart_bin_private.audit_management(actor,'smart_bin.deleted','smart_bin',p_bin_code,
    to_jsonb(before_row),null);
  return p_bin_code;
end $$;

revoke all on function smart_bin_private.preserve_archived_bin(),smart_bin_private.require_current_device_bin()
  from public,anon,authenticated,service_role;
revoke all on function public.admin_list_smart_bins(text,text,integer),
  public.admin_archive_smart_bin(text,jsonb),public.admin_delete_smart_bin(text,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function public.admin_list_smart_bins(text,text,integer),
  public.admin_archive_smart_bin(text,jsonb),public.admin_delete_smart_bin(text,jsonb) to authenticated;
notify pgrst,'reload schema';
commit;
