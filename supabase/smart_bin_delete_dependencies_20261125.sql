-- Review locally. Separate owner approval is required before live SQL.
-- Updates one existing function; installation deletes/updates no business rows.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure(
    'public.admin_delete_smart_bin(text,jsonb)')
    and md5(replace(prosrc,E'\r\n',E'\n')) in (
      '20c6b2aaff3ead6bffddb34a6d99d21b','675b08cfa459024746f1a9be161f685d')) then
    raise exception 'Unexpected Smart Bin delete function. Review before installing the dependency correction.';
  end if;
end $$;

create or replace function public.admin_delete_smart_bin(p_bin_code text,p_expected jsonb)
returns text language plpgsql security definer set search_path='' as $$
declare actor uuid; before_row public.smart_bin; dependency regclass;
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
  -- Acquire the same table lock needed by DELETE before catalog review. Keep
  -- the reviewed operational tables stable against concurrent FK changes too.
  lock table public.smart_bin in row exclusive mode;
  for dependency in
    select r.oid::regclass from pg_class r join pg_namespace n on n.oid=r.relnamespace
    where (n.nspname,r.relname) in (
      ('smart_bin_notification_private','bin_state'),
      ('smart_bin_private','clearance_anytime_bin'),('smart_bin_private','intake_bin'))
    order by r.oid
  loop
    execute format('lock table %s in row exclusive mode',dependency);
  end loop;
  -- Allow only the existing one-column operational checkpoint/settings FKs.
  -- Unknown cascades, SET NULL/DEFAULT, changed keys and indirect cascades still
  -- fail closed, even if the selected bin has no row in the unexpected table.
  if exists(select 1 from pg_constraint c
    join pg_class r on r.oid=c.conrelid join pg_namespace n on n.oid=r.relnamespace
    where c.contype='f' and c.confrelid='public.smart_bin'::regclass
      and c.confdeltype not in ('a','r')
      and not (c.confdeltype='c' and c.convalidated and not c.condeferrable
        and c.conkey=array[(select a.attnum from pg_attribute a
          where a.attrelid=c.conrelid and a.attname='bin_code' and not a.attisdropped)]
        and c.confkey=array[(select a.attnum from pg_attribute a
          where a.attrelid=c.confrelid and a.attname='bin_code' and not a.attisdropped)]
        and (n.nspname,r.relname,c.confupdtype) in (
          ('smart_bin_notification_private','bin_state','a'),
          ('smart_bin_private','clearance_anytime_bin','c'),
          ('smart_bin_private','intake_bin','c'))))
    or exists(select 1 from pg_constraint c
      join pg_class r on r.oid=c.confrelid join pg_namespace n on n.oid=r.relnamespace
      where c.contype='f' and c.confdeltype not in ('a','r')
        and (n.nspname,r.relname) in (
          ('smart_bin_notification_private','bin_state'),
          ('smart_bin_private','clearance_anytime_bin'),('smart_bin_private','intake_bin'))) then
    raise exception 'Unexpected cascading bin references. Ask the project administrator to review them before deleting.' using errcode='55000';
  end if;
  -- Existing restrictive foreign keys remain the final concurrency safeguard.
  begin
    delete from public.smart_bin where bin_code=p_bin_code;
    if not found then
      raise exception 'Deletion was not completed. Ask the project administrator to check bin triggers.' using errcode='55000';
    end if;
  exception when foreign_key_violation then
    raise exception 'This bin has linked records and cannot be deleted. Archive it instead.' using errcode='55000';
  end;
  if exists(select 1 from public.smart_bin where bin_code=p_bin_code) then
    raise exception 'Deletion was not completed. Ask the project administrator to check bin triggers.' using errcode='55000';
  end if;
  perform smart_bin_private.audit_management(actor,'smart_bin.deleted','smart_bin',p_bin_code,
    to_jsonb(before_row),null);
  return p_bin_code;
end $$;

notify pgrst,'reload schema';
commit;
