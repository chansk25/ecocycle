-- Local candidate. Separate owner approval required before live SQL.
-- One customer-only read function. No records, rates or stored attributes change.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('reward_private.smart_bin_supports_item(text)')
      and md5(replace(prosrc,E'\r\n',E'\n'))='05483107f90e9d6e618c1cf09584212d')
    or to_regprocedure('reward_private.eligible(uuid)') is null then
    raise exception 'Expected Smart Bin support and active customer checks are required.';
  end if;
end $$;

create function public.get_smart_bin_accepted_items()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if not exists(select 1 from public.customer c
    where c.user_id=auth.uid() and reward_private.eligible(c.customer_id)) then
    raise exception 'Active customer required.' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(item_category order by item_category),'[]'::jsonb)
    into result from (
      select distinct r.item_category from public.reward_rule r
      where r.source_type='smart_bin_disposal' and r.is_active and r.deleted_at is null
        and r.effective_from<=now() and (r.effective_to is null or r.effective_to>now())
        and reward_private.smart_bin_supports_item(r.item_category)
    ) available;
  return result;
end $$;

revoke all on function public.get_smart_bin_accepted_items() from public,anon,authenticated,service_role;
grant execute on function public.get_smart_bin_accepted_items() to authenticated;
notify pgrst,'reload schema';
commit;
