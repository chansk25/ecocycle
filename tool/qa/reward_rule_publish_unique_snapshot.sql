-- Read-only fingerprints: compare before and after installing the approved SQL.
select jsonb_build_object(
  'rules',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(r)::text,E'\n' order by rule_id),''))) from public.reward_rule r),
  'wallets',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(a)::text,E'\n' order by reward_account_id),''))) from public.reward_account a),
  'ledger',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(t)::text,E'\n' order by reward_transaction_id),''))) from public.reward_transaction t),
  'disposals',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(d)::text,E'\n' order by disposal_id),''))) from public.disposal_record d),
  'vouchers',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(v)::text,E'\n' order by redemption_id),''))) from public.reward_redemption v),
  'offers',(select jsonb_build_object('count',count(*),'hash',md5(coalesce(string_agg(to_jsonb(o)::text,E'\n' order by offer_id),''))) from public.reward_offer o)
) as fingerprints;
