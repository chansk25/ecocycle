-- Separate owner approval required before live SQL.
-- Recalculates existing tiers only; no points, ledger or voucher terms change.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
select pg_advisory_xact_lock(735031);
do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('reward_private.refresh_tier(uuid)') and md5(replace(prosrc,E'\r\n',E'\n'))='22108b9df8848711d019f52bbb59f865') then
    raise exception 'Unexpected reward tier function. Review before changing thresholds.';
  end if;
end $$;
create or replace function reward_private.refresh_tier(p_account uuid)
returns void language plpgsql security definer set search_path='' as $$
declare earned bigint; level text;
begin
  perform 1 from public.reward_account where reward_account_id=p_account for update;
  -- Spendable points and lifetime qualifying earnings are different measures.
  -- Exclude opening balances/standalone adjustments; deduct only reversals of
  -- positive eligible activity earnings. Redemptions do not lower a level.
  select coalesce(sum(case when t.transaction_type='earn' then t.points::bigint
    when t.transaction_type='adjust' and original.transaction_type='earn'
      then t.points::bigint else 0 end),0) into earned
  from public.reward_transaction t
  left join public.reward_transaction original on original.reward_transaction_id=t.reverses_transaction_id
  where t.reward_account_id=p_account;
  level:=case when earned>=200 then 'gold' when earned>=100 then 'silver' else 'basic' end;
  update public.reward_account set tier_level=level,updated_at=now()
    where reward_account_id=p_account and tier_level is distinct from level;
end $$;
revoke all on function reward_private.refresh_tier(uuid) from public,anon,authenticated,service_role;
-- Apply the new thresholds to every existing wallet, without creating earnings.
select reward_private.refresh_tier(reward_account_id) from public.reward_account order by reward_account_id;
notify pgrst,'reload schema';
commit;
