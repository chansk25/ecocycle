-- LOCAL ONLY. Explicit owner approval required before shared installation.
-- Adds safe restore; installation restores no bins and changes no device rows.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
do $$ begin
  if to_regclass('public.smart_bin') is null or not exists(select 1 from pg_attribute
    where attrelid='public.smart_bin'::regclass and attname='archived_at'
      and atttypid='timestamptz'::regtype and not attisdropped)
    or not exists(select 1 from pg_proc where oid=to_regprocedure('smart_bin_private.preserve_archived_bin()')
      and md5(replace(prosrc,E'\r\n',E'\n')) in ('8648c74816e08b5ea0ccf8d0fb42f7fa','ea87c9a7c89c9119ab3996811c231c14'))
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_archive_smart_bin(text,jsonb)')
      and md5(replace(prosrc,E'\r\n',E'\n'))='090195eac7563ed19482c0e4e0d0d73e') then
    raise exception 'Unexpected archive backend. Review before installing restore.';
  end if;
  if to_regprocedure('public.admin_restore_smart_bin(text,jsonb,timestamp with time zone)') is not null
    and not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_restore_smart_bin(text,jsonb,timestamp with time zone)')
      and md5(replace(prosrc,E'\r\n',E'\n'))='3d45856dc0c7d281ccc5408664bcda78') then
    raise exception 'Unexpected restore function. Review before replacing it.';
  end if;
end $$;

-- No client-controlled bypass flag: only the exact restore-shaped update is
-- allowed for an active admin. Direct app UPDATE privileges remain revoked.
create or replace function smart_bin_private.preserve_archived_bin() returns trigger
language plpgsql set search_path='' as $$ begin
  if old.archived_at is not null and new is distinct from old then
    if new.archived_at is null and new.status='unavailable'
      and public.current_app_role()='admin'::public.app_role
      and (to_jsonb(new)-'archived_at') is not distinct from (to_jsonb(old)-'archived_at') then
      return new;
    end if;
    raise exception 'This bin is archived. Restore it before editing or enabling it.' using errcode='55000';
  end if;
  return new;
end $$;

create or replace function public.admin_restore_smart_bin(
  p_bin_code text,p_expected jsonb,p_archived_at timestamptz
) returns text language plpgsql security definer set search_path='' as $$
declare actor uuid; before_row public.smart_bin; after_row public.smart_bin;
begin
  actor:=smart_bin_private.admin_actor();
  if p_bin_code is null or p_bin_code !~ '^[A-Z0-9][A-Z0-9_-]{0,49}$'
    or p_expected is null or p_archived_at is null then
    raise exception 'Select an archived bin and refresh its details before restoring.' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_bin_code,7412));
  perform 1 from smart_bin_private.device where bin_code=p_bin_code order by device_id for update;
  select * into before_row from public.smart_bin where bin_code=p_bin_code for update;
  if not found then
    raise exception 'This bin no longer exists. Refresh the directory.' using errcode='40001';
  end if;
  if before_row.archived_at is null then
    raise exception 'This bin is already current. Refresh the directory.' using errcode='40001';
  end if;
  if before_row.archived_at is distinct from p_archived_at
    or smart_bin_private.bin_edit_snapshot(before_row) is distinct from p_expected then
    raise exception 'This bin changed. Close the confirmation, refresh and try again.' using errcode='40001';
  end if;
  perform smart_bin_private.require_idle_bins(array[p_bin_code],true);
  if exists(select 1 from smart_bin_private.device where bin_code=p_bin_code and revoked_at is null) then
    raise exception 'Unexpected active ESP32 access on this archived bin. Ask the project administrator to review it.' using errcode='55000';
  end if;
  -- Never re-enable a bin or revive an old ESP32 credential during restoration.
  update public.smart_bin set archived_at=null,status='unavailable'
    where bin_code=p_bin_code returning * into after_row;
  if not found or after_row.archived_at is not null or after_row.status<>'unavailable'
    or (to_jsonb(after_row)-'archived_at') is distinct from (to_jsonb(before_row)-'archived_at') then
    raise exception 'Unexpected bin changes prevented restoring. Ask the project administrator to check bin triggers.' using errcode='55000';
  end if;
  perform smart_bin_private.audit_management(actor,'smart_bin.restored','smart_bin',p_bin_code,
    to_jsonb(before_row),to_jsonb(after_row));
  return p_bin_code;
end $$;

revoke all on function smart_bin_private.preserve_archived_bin() from public,anon,authenticated,service_role;
revoke all on function public.admin_restore_smart_bin(text,jsonb,timestamptz) from public,anon,authenticated,service_role;
grant execute on function public.admin_restore_smart_bin(text,jsonb,timestamptz) to authenticated;
comment on column public.smart_bin.archived_at is
  'Archive time; NULL means current. Restore clears it but keeps status unavailable and old device credentials revoked.';
notify pgrst,'reload schema';
commit;
