-- Local migration for review; requires shared_reward_phase3_20261105.sql.
-- Owner approved these thresholds on 5 November 2026. No source awards enabled.
begin;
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
  level:=case when earned>=2000 then 'gold' when earned>=500 then 'silver' else 'basic' end;
  update public.reward_account set tier_level=level,updated_at=now()
    where reward_account_id=p_account and tier_level is distinct from level;
end $$;
create or replace function reward_private.update_tier_trigger()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform reward_private.refresh_tier(new.reward_account_id);
  return new;
end $$;
drop trigger if exists reward_update_tier on public.reward_transaction;
create trigger reward_update_tier after insert on public.reward_transaction
  for each row execute function reward_private.update_tier_trigger();
revoke all on function reward_private.refresh_tier(uuid),reward_private.update_tier_trigger()
  from public,anon,authenticated,service_role;
select reward_private.refresh_tier(reward_account_id) from public.reward_account order by reward_account_id;
commit;
