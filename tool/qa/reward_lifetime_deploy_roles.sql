-- Verify existing wallets only, then roll back. No records or points are created.
begin;
do $$
declare ctx record; result jsonb; expected bigint; checked integer:=0;
  zeros integer:=0; denied boolean;
begin
  for ctx in
    select c.user_id,a.reward_account_id
    from public.reward_account a join public.customer c using(customer_id)
    where reward_private.eligible(c.customer_id)
  loop
    select coalesce(sum(case when t.transaction_type='earn' then t.points::bigint
      when t.transaction_type='adjust' and original.transaction_type='earn'
        then t.points::bigint else 0 end),0) into expected
    from public.reward_transaction t left join public.reward_transaction original
      on original.reward_transaction_id=t.reverses_transaction_id
      and original.reward_account_id=t.reward_account_id
    where t.reward_account_id=ctx.reward_account_id;
    perform set_config('request.jwt.claim.sub',ctx.user_id::text,true);
    set local role authenticated;
    result:=public.get_reward_wallet();
    if (result->>'reward_account_id')::uuid is distinct from ctx.reward_account_id
      or (result->>'lifetime_earned_points')::bigint is distinct from expected
      or not (result ?& array['customer_id','total_points','tier_level','updated_at','display_name']) then
      raise exception 'Customer wallet response verification failed.';
    end if;
    reset role;
    checked:=checked+1;
    if expected=0 then zeros:=zeros+1; end if;
  end loop;
  if checked=0 then raise exception 'No existing eligible customer wallet available for verification.'; end if;
  perform set_config('request.jwt.claim.sub','',true);
  set local role authenticated;
  denied:=false;
  begin perform public.get_reward_wallet();
  exception when others then
    if sqlerrm<>'Active customer required.' then raise; end if;
    denied:=true;
  end;
  if not denied then raise exception 'Missing identity was not rejected.'; end if;
  reset role;
  set local role anon;
  denied:=false;
  begin perform public.get_reward_wallet();
  exception when insufficient_privilege then denied:=true; end;
  if not denied then raise exception 'Anonymous wallet access was not rejected.'; end if;
  reset role;
  perform set_config('ecocycle.reward_lifetime_verification',jsonb_build_object(
    'existing_customer_wallets_checked',checked,
    'totals_equal_complete_ledger',true,
    'zero_earned_totals',zeros,
    'original_response_fields_preserved',true,
    'missing_identity_rejected',true,
    'anonymous_rejected',true)::text,true);
end $$;
select current_setting('ecocycle.reward_lifetime_verification')::jsonb as role_verification;
rollback;
