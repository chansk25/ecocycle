-- Verify existing accounts with simulated DB claims; no passwords/JWTs printed.
-- Read RPCs may lock existing rows, hence this is a rollback-only transaction
-- rather than PostgreSQL READ ONLY. No reward postings or rules are created.
begin;
do $$
declare me uuid; other_wallet uuid; admin_actor uuid; collector_actor uuid;
  wallet jsonb; denied boolean;
begin
  select p.id into me from public.profiles p join public.customer c on c.user_id=p.id
    where p.role='customer' and p.status='active' and p.deleted_at is null
      and c.customer_status='active' order by p.id limit 1;
  select a.reward_account_id into other_wallet from public.reward_account a
    join public.customer c using(customer_id) where c.user_id<>me limit 1;
  select id into admin_actor from public.profiles where role='admin' and status='active' and deleted_at is null limit 1;
  select id into collector_actor from public.profiles where role='collector' and status='active' and deleted_at is null limit 1;
  if me is null or other_wallet is null or admin_actor is null or collector_actor is null then
    raise exception 'Required verification roles unavailable.';
  end if;
  perform set_config('request.jwt.claim.sub',me::text,true);
  set local role authenticated;
  wallet:=public.get_reward_wallet();
  if wallet->>'reward_account_id' is null or (wallet->>'total_points')::integer<0 then raise exception 'Invalid customer wallet.'; end if;
  perform public.get_reward_history((wallet->>'reward_account_id')::uuid);
  denied:=false;
  begin perform public.get_reward_history(other_wallet);
  exception when others then
    if sqlerrm<>'Reward account access denied.' then raise; end if;
    denied:=true;
  end;
  if not denied then raise exception 'Cross-account history was not denied.'; end if;
  reset role;
  perform set_config('request.jwt.claim.sub',admin_actor::text,true);
  set local role authenticated;
  perform public.admin_reward_accounts(); perform public.get_reward_rules();
  reset role;
  perform set_config('request.jwt.claim.sub',collector_actor::text,true);
  set local role authenticated;
  denied:=false;
  begin perform public.get_reward_wallet();
  exception when others then
    if sqlerrm<>'Active customer required.' then raise; end if;
    denied:=true;
  end;
  if not denied then raise exception 'Collector wallet access was not denied.'; end if;
  reset role;
  perform set_config('request.jwt.claim.sub','',true);
  set local role anon;
  denied:=false;
  begin perform public.get_reward_wallet(); exception when insufficient_privilege then denied:=true; end;
  if not denied then raise exception 'Anonymous wallet access was not denied.'; end if;
  reset role;
end $$;
select jsonb_build_object('customer_wallet_and_history',true,'cross_customer_denied',true,
  'admin_reads',true,'collector_denied',true,'anonymous_denied',true) as role_verification;
rollback;
