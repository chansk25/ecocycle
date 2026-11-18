-- LOCAL ONLY: explicit approval required before shared installation.
-- Read-only sorting RPC; no records, columns or existing function bodies change.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_list_smart_bins(text,text,integer)')
    and md5(replace(prosrc,E'\r\n',E'\n'))='d690dc5420a605ec230613a3fa876be8') then
    raise exception 'Unexpected current list function. Review before adding sorting.';
  end if;
  if to_regprocedure('public.admin_list_smart_bins_sorted(text,text,integer,text)') is not null
    and not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_list_smart_bins_sorted(text,text,integer,text)')
      and md5(replace(prosrc,E'\r\n',E'\n'))='a0d9b663c1ce2a67961587121541e89a') then
    raise exception 'Unexpected existing sorted-list function. Review before replacing it.';
  end if;
end $$;

create or replace function public.admin_list_smart_bins_sorted(
  p_search text default '',p_status text default 'all',p_offset integer default 0,p_sort text default 'code_asc'
) returns jsonb language plpgsql stable security definer set search_path='' as $$ begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501';
  end if;
  if p_search is null or length(p_search)>80 or p_status is null or p_status not in
    ('all','normal','almost_full','full','unavailable','archived')
    or p_offset is null or p_offset<0 or p_offset%25<>0
    or p_sort is null or p_sort not in ('code_asc','code_desc','name_asc','name_desc','fill_asc','fill_desc','updated_desc','updated_asc') then
    raise exception 'Choose valid Smart Bin search, status, sort and page settings.' using errcode='22023';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(page)-'_sort_rank' order by page._sort_rank) from (
    select b.bin_code,b.fill_level,b.status,b.last_updated,b.location_name,b.address,
      b.latitude,b.longitude,b.archived_at,
      row_number() over(order by
        case when p_sort='code_asc' then b.bin_code end asc,
        case when p_sort='code_desc' then b.bin_code end desc,
        case when p_sort='name_asc' then lower(b.location_name) end asc,
        case when p_sort='name_desc' then lower(b.location_name) end desc,
        case when p_sort='fill_asc' then b.fill_level end asc,
        case when p_sort='fill_desc' then b.fill_level end desc,
        case when p_sort='updated_desc' then b.last_updated end desc,
        case when p_sort='updated_asc' then b.last_updated end asc,
        b.bin_code asc) as _sort_rank,
      (b.archived_at is null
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
    order by _sort_rank offset p_offset limit 26
  ) page),'[]'::jsonb);
end $$;

revoke all on function public.admin_list_smart_bins_sorted(text,text,integer,text) from public,anon,authenticated,service_role;
grant execute on function public.admin_list_smart_bins_sorted(text,text,integer,text) to authenticated;
notify pgrst,'reload schema';
commit;
