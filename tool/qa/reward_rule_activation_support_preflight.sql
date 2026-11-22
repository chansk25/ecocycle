-- Read-only: current function compatibility and activation cleanup scope.
select
  (select md5(replace(prosrc,E'\r\n',E'\n'))='6bdcd7c516211101cbbfab96d1f70c50' from pg_proc where oid=to_regprocedure('public.admin_publish_smart_bin_reward_rule(text,integer,uuid)')) as expected_old_publish,
  (select md5(replace(prosrc,E'\r\n',E'\n'))='c4aaef22ffc53b96259bc8ca345e9d15' from pg_proc where oid=to_regprocedure('public.admin_change_reward_rule_state(uuid,boolean,jsonb)')) as expected_state,
  to_regprocedure('public.admin_create_smart_bin_reward_rule(text,integer,uuid)') is null as create_name_unused,
  to_regprocedure('reward_private.smart_bin_supports_item(text)') is null as support_name_unused,
  to_regprocedure('reward_private.guard_supported_rule_activation()') is null as guard_name_unused,
  not exists(select 1 from pg_trigger where tgrelid='public.reward_rule'::regclass and tgname='reward_rule_supported_activation') as trigger_name_unused,
  (select coalesce(jsonb_agg(jsonb_build_object('rule_id',rule_id,'item_type',item_category,'points',base_points)),'[]'::jsonb)
    from public.reward_rule where source_type='smart_bin_disposal' and is_active
      and item_category not in ('usb_cable','phone_charger','wired_earphones','computer_mouse')) as unsupported_active_rules;
