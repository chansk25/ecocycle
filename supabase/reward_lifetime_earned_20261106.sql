-- LOCAL ONLY: review and obtain approval before applying to shared Supabase.
-- Requires shared_reward_phase3_20261105.sql and the approved tier policy.
-- Adds a derived JSON response field only; no new column, balance or awards.
begin;
do $$
declare body text;
begin
  select prosrc into body from pg_proc where oid=to_regprocedure('public.get_reward_wallet()');
  if body is null then raise exception 'Install the shared Reward foundation first.'; end if;
  -- Fail closed if a teammate has changed this RPC; do not overwrite their work.
  if md5(regexp_replace(body,'[[:space:]]','','g')) not in ('adb69d60bfb9b38d20c8c35c797e2037','1c10d5d277213ffb17b29b8a9128e769') then
    raise exception 'Unknown get_reward_wallet implementation. Review and merge before applying.';
  end if;
end $$;
create or replace function public.get_reward_wallet()
returns jsonb language plpgsql security definer set search_path='' as $$
declare customer uuid; account uuid; result jsonb;
begin
  select c.customer_id into customer from public.customer c
    where c.user_id=auth.uid() and reward_private.eligible(c.customer_id);
  if customer is null then raise exception 'Active customer required.'; end if;
  account:=reward_private.provision(customer);
  -- One snapshot for both the spendable balance and complete qualifying ledger.
  -- Match the approved tier policy; redemptions/refunds/imports do not count.
  select to_jsonb(a)||jsonb_build_object(
    'display_name',p.display_name,
    'lifetime_earned_points',(
      select coalesce(sum(case
        when t.transaction_type='earn' then t.points::bigint
        when t.transaction_type='adjust' and original.transaction_type='earn'
          then t.points::bigint
        else 0 end),0)
      from public.reward_transaction t
      left join public.reward_transaction original
        on original.reward_transaction_id=t.reverses_transaction_id
        and original.reward_account_id=t.reward_account_id
      where t.reward_account_id=a.reward_account_id))
    into result
    from public.reward_account a
    join public.customer c on c.customer_id=a.customer_id
    join public.profiles p on p.id=c.user_id
    where a.reward_account_id=account;
  return result;
end
$$;
revoke all on function public.get_reward_wallet() from public,anon,service_role;
grant execute on function public.get_reward_wallet() to authenticated;
notify pgrst,'reload schema';
commit;
