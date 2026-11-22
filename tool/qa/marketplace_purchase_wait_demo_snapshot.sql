-- Read-only complete-row fingerprints for the purchase wait demo; include every existing rule.
select jsonb_build_object(
 'receipts',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg((to_jsonb(t)-'demo_wait_skipped_at')::text,E'\n' order by order_id),''))) from reward_private.marketplace_purchase_reward t),
 'demo_accounts',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by customer_id),''))) from smart_bin_demo_private.access t),
 'settings',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by setting_key),''))) from private.app_setting t),
 'rules',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by rule_id),''))) from public.reward_rule t),
 'wallets',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by reward_account_id),''))) from public.reward_account t),
 'ledger',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by reward_transaction_id),''))) from public.reward_transaction t),
 'offers',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by offer_id),''))) from public.reward_offer t),
 'vouchers',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by redemption_id),''))) from public.reward_redemption t),
 'benefits',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by policy_id),''))) from reward_private.tier_benefit_policy t),
 'orders',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by order_id),''))) from public.orders t),
 'order_items',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by order_item_id),''))) from public.order_item t),
 'payments',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by payment_id),''))) from public.payment t),
 'checkouts',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by checkout_id),''))) from public.marketplace_checkout t),
 'products',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by product_id),''))) from public.marketplace_product t),
 'returns',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by return_id),''))) from public.return_request t),
 'disposals',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by disposal_id),''))) from public.disposal_record t)
) as fingerprints;
