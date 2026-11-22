-- Read only. The read-only CLI does not invoke private support functions.
select
  to_regprocedure('public.get_smart_bin_accepted_items()') is null as new_read_name_unused,
  (select md5(replace(prosrc,E'\r\n',E'\n'))='05483107f90e9d6e618c1cf09584212d'
    from pg_proc where oid=to_regprocedure('reward_private.smart_bin_supports_item(text)')) as expected_support_check,
  to_regprocedure('reward_private.eligible(uuid)') is not null as active_customer_check_present,
  (select count(distinct item_category) from public.reward_rule
    where source_type='smart_bin_disposal' and is_active and deleted_at is null
      and effective_from<=now() and (effective_to is null or effective_to>now())
      and item_category in ('usb_cable','phone_charger','wired_earphones','computer_mouse')) as currently_available_item_count;
