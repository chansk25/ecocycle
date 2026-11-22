-- Read-only installed code, grant and activation guard checks. Expect every value true.
select
  (select md5(replace(prosrc,E'\r\n',E'\n'))='38b4eff89dc8bbbd3ddd433e8c2b0016' and prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid=to_regprocedure('public.admin_create_smart_bin_reward_rule(text,integer,uuid)')) as approved_admin_create_smart_bin_reward_rule,
  (select md5(replace(prosrc,E'\r\n',E'\n'))='2c6c2ea847e4619bc9fc26ff9fc6c095' and prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid=to_regprocedure('public.admin_publish_smart_bin_reward_rule(text,integer,uuid)')) as approved_admin_publish_smart_bin_reward_rule,
  (select md5(replace(prosrc,E'\r\n',E'\n'))='d99b9c2eee0efb8c6a2c631ee156ec00' and prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid=to_regprocedure('public.admin_change_reward_rule_state(uuid,boolean,jsonb)')) as approved_admin_change_reward_rule_state,
  has_function_privilege('authenticated','public.admin_create_smart_bin_reward_rule(text,integer,uuid)','execute') as authenticated_create,
  not has_function_privilege('anon','public.admin_create_smart_bin_reward_rule(text,integer,uuid)','execute') as anonymous_blocked,
  not has_function_privilege('service_role','public.admin_create_smart_bin_reward_rule(text,integer,uuid)','execute') as service_role_blocked,
  exists(select 1 from pg_trigger where tgrelid='public.reward_rule'::regclass and tgname='reward_rule_supported_activation' and tgenabled='O') as activation_guard_enabled,
  not exists(select 1 from unnest(array['anon','authenticated','service_role']) r where has_function_privilege(r,'reward_private.smart_bin_supports_item(text)','execute') or has_function_privilege(r,'reward_private.guard_supported_rule_activation()','execute')) as helpers_private,
  not exists(select 1 from public.reward_rule where source_type='smart_bin_disposal' and is_active and item_category not in ('usb_cable','phone_charger','wired_earphones','computer_mouse')) as no_active_unsupported_rules,
  (select md5(replace(prosrc,E'\r\n',E'\n'))='05483107f90e9d6e618c1cf09584212d' from pg_proc where oid=to_regprocedure('reward_private.smart_bin_supports_item(text)')) as approved_smart_bin_supports_item,
  (select md5(replace(prosrc,E'\r\n',E'\n'))='daf76e265f795abb94666cbbb293273a' from pg_proc where oid=to_regprocedure('reward_private.guard_supported_rule_activation()')) as approved_guard_supported_rule_activation;
