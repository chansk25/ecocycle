-- Rollback-only authenticated-role read checks. No offers or vouchers created.
begin;
do $$
declare me uuid; administrator uuid; denied boolean;
begin
 select p.id into me from public.profiles p join public.customer c on c.user_id=p.id
   where reward_private.eligible(c.customer_id) order by p.id limit 1;
 select id into administrator from public.profiles where role='admin' and status='active' and deleted_at is null limit 1;
 if me is null or administrator is null then raise exception 'Required verification roles unavailable.'; end if;
 perform set_config('request.jwt.claim.sub',me::text,true);
 set local role authenticated;
 if jsonb_typeof(public.get_reward_catalogue())<>'array' or jsonb_typeof(public.get_my_reward_vouchers())<>'array' then
   raise exception 'Invalid voucher read contract.'; end if;
 denied:=false;
 begin perform public.admin_publish_reward_offer(gen_random_uuid(),true);
 exception when others then if sqlerrm<>'Administrator required.' then raise; end if; denied:=true; end;
 if not denied then raise exception 'Customer publication was not denied.'; end if;
 reset role;
 perform set_config('request.jwt.claim.sub',administrator::text,true);
 set local role authenticated;
 perform public.get_reward_catalogue();
 reset role;
 perform set_config('request.jwt.claim.sub','',true);
 set local role anon;
 denied:=false;
 begin perform public.get_reward_catalogue(); exception when insufficient_privilege then denied:=true; end;
 if not denied then raise exception 'Anonymous catalogue access was not denied.'; end if;
 reset role;
end $$;
select jsonb_build_object('customer_catalogue_and_owned_reads',true,'customer_publish_denied',true,
 'admin_catalogue_read',true,'anonymous_denied',true) as role_verification;
rollback;
