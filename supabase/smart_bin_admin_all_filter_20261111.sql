-- LOCAL ONLY: separate owner approval required before shared SQL.
-- Admin All includes archived bins. Installation changes no stored records.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_list_smart_bins(text,text,integer)')
    and md5(replace(prosrc,E'\r\n',E'\n')) in ('15d36c1554524ff0562202acd56c5a63','d690dc5420a605ec230613a3fa876be8')) then
    raise exception 'Unexpected Smart Bin list function. Review before changing All filter.';
  end if;
end $$;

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
    where (p_status='all'
      or (p_status='archived' and b.archived_at is not null)
      or (p_status not in ('all','archived') and b.archived_at is null and b.status=p_status))
      and (btrim(p_search)='' or strpos(lower(b.bin_code),lower(btrim(p_search)))>0
        or strpos(lower(b.location_name),lower(btrim(p_search)))>0
        or strpos(lower(b.address),lower(btrim(p_search)))>0)
    order by b.bin_code offset p_offset limit 26
  ) page),'[]'::jsonb);
end $$;

revoke all on function public.admin_list_smart_bins(text,text,integer) from public,anon,authenticated,service_role;
grant execute on function public.admin_list_smart_bins(text,text,integer) to authenticated;
notify pgrst,'reload schema';
commit;
