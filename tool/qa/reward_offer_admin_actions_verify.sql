-- Read-only before/after fingerprints. Does not display customer or device data.
begin;
set transaction read only;
select jsonb_build_object(
  'read_only',current_setting('transaction_read_only'),
  'offer_functions',(select jsonb_agg(jsonb_build_object(
    'signature',p.oid::regprocedure::text,'body_md5',md5(replace(p.prosrc,E'\r\n',E'\n')),
    'security_definer',p.prosecdef,'config',p.proconfig,
    'anon_execute',has_function_privilege('anon',p.oid,'EXECUTE'),
    'authenticated_execute',has_function_privilege('authenticated',p.oid,'EXECUTE'),
    'service_execute',has_function_privilege('service_role',p.oid,'EXECUTE')) order by p.proname)
    from pg_proc p where p.pronamespace in ('public'::regnamespace,'reward_private'::regnamespace)
    and p.proname in ('admin_create_reward_offer','admin_publish_reward_offer','admin_save_reward_offer',
      'admin_change_reward_offer_state','admin_delete_reward_offer','checked_admin_offer','guard_offer','get_reward_catalogue')),
  'offer_columns',(select jsonb_agg(jsonb_build_object('name',column_name,'type',data_type,'nullable',is_nullable) order by ordinal_position)
    from information_schema.columns where table_schema='public' and table_name='reward_offer'),
  'deleted_offers',(select count(*) from public.reward_offer o where to_jsonb(o)->>'deleted_at' is not null),
  'fingerprints',jsonb_build_object(
    'offers',(select md5(coalesce(jsonb_agg(to_jsonb(o)-'deleted_at' order by offer_id)::text,'[]')) from public.reward_offer o),
    'redemptions',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by redemption_id)::text,'[]')) from public.reward_redemption r),
    'reservations',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by reservation_id)::text,'[]')) from public.reward_voucher_reservation r),
    'wallets',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by reward_account_id)::text,'[]')) from public.reward_account r),
    'ledger',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by reward_transaction_id)::text,'[]')) from public.reward_transaction r),
    'rules',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by rule_id)::text,'[]')) from public.reward_rule r),
    'orders',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by order_id)::text,'[]')) from public.orders r),
    'checkout',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by checkout_id)::text,'[]')) from public.marketplace_checkout r),
    'audit',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by audit_id)::text,'[]')) from public.audit_log r),
    'other_functions',(select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,'')||coalesce(p.proconfig::text,'')||p.prosecdef::text,'|' order by p.oid::regprocedure::text))
      from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private','smart_bin_demo_private')
        and p.proname not in ('admin_create_reward_offer','admin_publish_reward_offer','admin_save_reward_offer',
          'admin_change_reward_offer_state','admin_delete_reward_offer','checked_admin_offer','guard_offer','get_reward_catalogue'))
  )
) as reward_offer_admin_verification;
rollback;
