-- Customer-owned reward totals for a bounded set of disposal records.
begin;
set local lock_timeout='8s';

create function public.my_smart_bin_disposal_points(p_disposal_ids uuid[])
returns table(disposal_id uuid, awarded_points bigint, reversed_points bigint)
language plpgsql stable security definer set search_path='' as $$
declare owner_customer uuid;
begin
  select c.customer_id into owner_customer from public.customer c
    where c.user_id=auth.uid() and c.customer_status='active'
      and public.current_app_role()='customer';
  if owner_customer is null then
    raise exception 'An active customer account is required.' using errcode='42501';
  end if;
  if p_disposal_ids is null or cardinality(p_disposal_ids)>100 then
    raise exception 'Request at most 100 disposal records.' using errcode='22023';
  end if;
  return query
    select d.disposal_id,coalesce(e.points,0)::bigint,coalesce(-r.points,0)::bigint
    from public.disposal_record d
    left join public.reward_account a on a.customer_id=d.customer_id
    left join public.reward_transaction e on e.reward_account_id=a.reward_account_id
      and e.source_type='smart_bin_disposal' and e.source_id=d.disposal_id and e.transaction_type='earn'
    left join public.reward_transaction r on r.reward_account_id=a.reward_account_id
      and r.reverses_transaction_id=e.reward_transaction_id
    where d.customer_id=owner_customer and d.disposal_id=any(p_disposal_ids);
end $$;

revoke all on function public.my_smart_bin_disposal_points(uuid[]) from public,anon,authenticated,service_role;
grant execute on function public.my_smart_bin_disposal_points(uuid[]) to authenticated;
notify pgrst,'reload schema';
commit;
