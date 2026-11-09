-- Read-only aggregate verification, no identities or financial record contents.
select jsonb_build_object(
 'checked_at',now(),
 'wallets',(select count(*) from public.reward_account),
 'wallet_points',(select coalesce(sum(total_points),0) from public.reward_account),
 'tiers',(select jsonb_object_agg(tier_level,n) from (select tier_level,count(*) as n from public.reward_account group by tier_level) t),
 'transactions',(select count(*) from public.reward_transaction),
 'offers',(select count(*) from public.reward_offer),
 'active_offers',(select count(*) from public.reward_offer where is_active),
 'redemptions',(select count(*) from public.reward_redemption),
 'reservations',(select count(*) from public.reward_voucher_reservation),
 'checkout_backfill_errors',(select count(*) from public.marketplace_checkout where subtotal_cents<>(total_amount*100)::integer or discount_cents<>0),
 'order_backfill_errors',(select count(*) from public.orders where subtotal_cents<>(total_amount*100)::integer or discount_cents<>0),
 'reconciliation_errors',(select count(*) from public.reward_account a join public.customer c using(customer_id)
   join public.profiles p on p.id=c.user_id where a.total_points<>p.reward_points or a.total_points<>
     (select coalesce(sum(points),0) from public.reward_transaction t where t.reward_account_id=a.reward_account_id)),
 'rls_enabled',(select bool_and(relrowsecurity) from pg_class where oid in
   ('public.reward_offer'::regclass,'public.reward_redemption'::regclass,'public.reward_voucher_reservation'::regclass)),
 'direct_voucher_table_access_denied',(select bool_and(not has_table_privilege(r.name,t.name,'SELECT,INSERT,UPDATE,DELETE'))
   from (values('anon'),('authenticated'),('service_role')) r(name)
   cross join (values('public.reward_offer'),('public.reward_redemption'),('public.reward_voucher_reservation')) t(name)),
 'private_execute_grants',(select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   cross join (values('anon'),('authenticated'),('service_role')) r(name)
   where n.nspname='reward_private' and has_function_privilege(r.name,p.oid,'EXECUTE')),
 'apply_hook_service_only',has_function_privilege('service_role','public.marketplace_apply_reward_voucher(uuid,uuid,uuid,integer)','EXECUTE')
   and not has_function_privilege('authenticated','public.marketplace_apply_reward_voucher(uuid,uuid,uuid,integer)','EXECUTE')
   and not has_function_privilege('anon','public.marketplace_apply_reward_voucher(uuid,uuid,uuid,integer)','EXECUTE'),
 'marketplace_function_hash',(select md5(string_agg(pg_get_functiondef(p.oid),E'\n' order by p.oid))
   from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind='f'
   and p.proname like 'marketplace_%' and p.proname<>'marketplace_apply_reward_voucher'),
 'checkout_original_rows_hash',(select md5(string_agg((to_jsonb(c)-'subtotal_cents'-'discount_cents'-'voucher_reservation_id')::text,E'\n' order by checkout_id)) from public.marketplace_checkout c),
 'order_original_rows_hash',(select md5(string_agg((to_jsonb(o)-'subtotal_cents'-'discount_cents'-'redemption_id')::text,E'\n' order by order_id)) from public.orders o)
) as voucher_verification;
