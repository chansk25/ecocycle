-- Admin-only wallet search; no table, balance or existing function changes.
begin;
do $$
begin
  if to_regclass('public.reward_account') is null
    or to_regclass('public.customer') is null
    or to_regclass('public.profiles') is null
    or to_regprocedure('public.current_app_role()') is null
    or to_regprocedure('public.admin_search_reward_accounts(text,uuid,integer)') is not null then
    raise exception 'Unexpected wallet search prerequisites. Review before installing.';
  end if;
end $$;

create function public.admin_search_reward_accounts(
  p_search text default null, p_after uuid default null, p_limit integer default 5
) returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; term text:=lower(trim(coalesce(p_search,'')));
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Administrator required.' using errcode='42501';
  end if;
  if p_limit is null or p_limit not between 1 and 50 or char_length(term)>200 then
    raise exception 'Invalid wallet search or page size.' using errcode='22023';
  end if;
  select coalesce(jsonb_agg(to_jsonb(t) order by t.reward_account_id),'[]'::jsonb)
  into result from (
    select a.*,p.display_name,p.status as profile_status,p.role as profile_role
    from public.reward_account a
    join public.customer c on c.customer_id=a.customer_id
    join public.profiles p on p.id=c.user_id
    where (p_after is null or a.reward_account_id>p_after)
      and (term='' or position(term in lower(coalesce(p.display_name,'')))>0
        or position(term in lower(coalesce(p.email,'')))>0)
    order by a.reward_account_id limit p_limit+1
  ) t;
  return result;
end $$;
revoke all on function public.admin_search_reward_accounts(text,uuid,integer)
  from public,anon,authenticated,service_role;
grant execute on function public.admin_search_reward_accounts(text,uuid,integer) to authenticated;
comment on function public.admin_search_reward_accounts(text,uuid,integer) is
  'Admin-only read: literal name/email search with a cursor and one lookahead row. No reward mutations.';
commit;
