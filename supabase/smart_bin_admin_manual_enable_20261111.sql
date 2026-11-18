-- LOCAL CORRECTION: explicit owner approval required before shared installation.
-- Only changes administrator enablement. QR/device verification is unchanged.
-- No tables, columns, readings, timestamps, connection values or rewards change.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
do $guard$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure(
    'public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb)')
    and md5(replace(prosrc,E'\r\n',E'\n')) in ('77606b1590bda4cfea1088a04b783e30','7dc4cbc9eb4eb14cc11d1d4ace39741a')) then
    raise exception 'Unexpected bin-management function. Stop and review before replacing it.';
  end if;
end $guard$;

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
      -- Admin enablement is independent of device connection and reading age.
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
      raise exception 'Register the bin as Unavailable first, then enable it from Edit bin.' using errcode='22023';
    end if;
    insert into public.smart_bin(bin_code,location_name,address,latitude,longitude,status)
      values(p_bin_code,btrim(p_location_name),btrim(p_address),p_latitude,p_longitude,'unavailable') returning * into new_row;
  end if;
  perform smart_bin_private.audit_management(actor,
    case when old_row.bin_code is null then 'smart_bin.registered' else 'smart_bin.updated' end,
    'smart_bin',p_bin_code,to_jsonb(old_row),to_jsonb(new_row));
  return p_bin_code;
end $$;

revoke all on function public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb)
  from public,anon,authenticated,service_role;
grant execute on function public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb)
  to authenticated;
notify pgrst,'reload schema';
commit;
