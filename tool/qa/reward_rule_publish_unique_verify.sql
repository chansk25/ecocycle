-- Read-only installed-body, grant and trigger checks. Expect every value true.
select
  (select md5(replace(prosrc,E'\r\n',E'\n'))='6bdcd7c516211101cbbfab96d1f70c50' and prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid=to_regprocedure('public.admin_publish_smart_bin_reward_rule(text,integer,uuid)')) as approved_admin_publish_smart_bin_reward_rule,
  (select md5(replace(prosrc,E'\r\n',E'\n'))='ff10b3ce5675ed355caa796ffac27f61' and prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid=to_regprocedure('public.admin_save_reward_rule(jsonb,uuid,jsonb)')) as approved_admin_save_reward_rule,
  (select md5(replace(prosrc,E'\r\n',E'\n'))='c4aaef22ffc53b96259bc8ca345e9d15' and prosecdef and proconfig @> array['search_path=""'] from pg_proc where oid=to_regprocedure('public.admin_change_reward_rule_state(uuid,boolean,jsonb)')) as approved_admin_change_reward_rule_state,
  has_function_privilege('authenticated','public.admin_publish_smart_bin_reward_rule(text,integer,uuid)','execute') as authenticated_rpc,
  not has_function_privilege('anon','public.admin_publish_smart_bin_reward_rule(text,integer,uuid)','execute') as anonymous_blocked,
  not has_function_privilege('service_role','public.admin_publish_smart_bin_reward_rule(text,integer,uuid)','execute') as service_role_blocked,
  exists(select 1 from pg_trigger where tgrelid='public.reward_rule'::regclass and tgname='reward_rule_unique_item' and tgenabled='O') as insert_guard_enabled,
  not exists(select 1 from unnest(array['anon','authenticated','service_role']) r where has_function_privilege(r,'reward_private.normalize_item_type(text)','execute') or has_function_privilege(r,'reward_private.guard_unique_item_rule()','execute')) as helpers_private;
