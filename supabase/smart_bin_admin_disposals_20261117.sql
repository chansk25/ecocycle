-- LOCAL ONLY: separate owner approval required before shared installation.
-- Adds one admin-only read function; no existing records/functions are changed.
begin;
set local lock_timeout = '10s';
set local statement_timeout = '30s';

create function public.admin_list_smart_bin_disposals(
  p_search text default '', p_status text default 'all',
  p_offset integer default 0, p_sort text default 'recorded_desc',
  p_period text default 'all'
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode = '42501';
  end if;
  if p_search is null or length(p_search) > 80
    or p_status is null or p_status not in ('all','pending','accepted','rejected','reviewed')
    or p_offset is null or p_offset < 0 or p_offset % 25 <> 0
    or p_sort is null or p_sort not in ('recorded_desc','recorded_asc','item_asc','item_desc','points_desc','points_asc')
    or p_period is null or p_period not in ('all','7days','30days') then
    raise exception 'Choose valid disposal search, status, date, sort and page settings.' using errcode = '22023';
  end if;
  return coalesce((select jsonb_agg(page.payload order by page.sort_rank) from (
    select to_jsonb(d) || jsonb_build_object(
      'customer_name', p.display_name, 'location_name', b.location_name,
      'awarded_points', points.awarded, 'reversed_points', points.reversed
    ) as payload,
    row_number() over (order by
      case when p_sort = 'recorded_desc' then d.disposed_at end desc,
      case when p_sort = 'recorded_asc' then d.disposed_at end asc,
      case when p_sort = 'item_asc' then lower(d.item_type) end asc,
      case when p_sort = 'item_desc' then lower(d.item_type) end desc,
      case when p_sort = 'points_desc' then points.awarded - points.reversed end desc,
      case when p_sort = 'points_asc' then points.awarded - points.reversed end asc,
      d.disposal_id asc
    ) as sort_rank
    from public.disposal_record d
    left join public.customer c on c.customer_id = d.customer_id
    left join public.profiles p on p.id = c.user_id
    left join public.smart_bin b on b.bin_code = d.bin_code
    cross join lateral (
      select coalesce(sum(e.points), 0) as awarded,
        coalesce(sum(-r.points), 0) as reversed
      from public.reward_account a
      join public.reward_transaction e on e.reward_account_id = a.reward_account_id
        and e.source_type = 'smart_bin_disposal' and e.source_id = d.disposal_id
        and e.transaction_type = 'earn'
      left join public.reward_transaction r on r.reverses_transaction_id = e.reward_transaction_id
        and r.reward_account_id = e.reward_account_id
      where a.customer_id = d.customer_id
    ) points
    where (p_status = 'all' or d.disposal_status = p_status)
      and (p_period = 'all' or (
        d.disposed_at >= current_timestamp - case when p_period = '7days' then interval '7 days' else interval '30 days' end
        and d.disposed_at <= current_timestamp
      ))
      and (btrim(p_search) = ''
        or strpos(lower(coalesce(p.display_name, '')), lower(btrim(p_search))) > 0
        or strpos(lower(d.bin_code), lower(btrim(p_search))) > 0
        or strpos(lower(coalesce(b.location_name, '')), lower(btrim(p_search))) > 0
        or strpos(lower(replace(d.item_type, '_', ' ')), lower(btrim(p_search))) > 0
        or strpos(lower(d.item_type), lower(btrim(p_search))) > 0
        or strpos(d.disposal_id::text, lower(btrim(p_search))) > 0
        or strpos(d.customer_id::text, lower(btrim(p_search))) > 0
        or strpos(d.qr_session_id::text, lower(btrim(p_search))) > 0)
    order by sort_rank offset p_offset limit 26
  ) page), '[]'::jsonb);
end;
$$;

revoke all on function public.admin_list_smart_bin_disposals(text,text,integer,text,text) from public,anon,authenticated,service_role;
grant execute on function public.admin_list_smart_bin_disposals(text,text,integer,text,text) to authenticated;
notify pgrst, 'reload schema';
commit;
