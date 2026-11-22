-- Read only: installed dependencies, new names and existing duplicate counts.
select
  (select md5(replace(prosrc,E'\r\n',E'\n'))='a5efac9061c00d34f13055667ff68ed3' from pg_proc
    where oid=to_regprocedure('public.admin_save_reward_rule(jsonb,uuid,jsonb)')) as expected_save,
  (select md5(replace(prosrc,E'\r\n',E'\n'))='fd34b1f5d32a968bffd0442308d01dd0' from pg_proc
    where oid=to_regprocedure('public.admin_change_reward_rule_state(uuid,boolean,jsonb)')) as expected_state,
  to_regprocedure('public.admin_create_reward_rule(jsonb)') is not null as create_present,
  to_regprocedure('public.admin_set_reward_rule_active(uuid,boolean)') is not null as activation_present,
  to_regprocedure('public.admin_publish_smart_bin_reward_rule(text,integer,uuid)') is null as new_rpc_unused,
  to_regprocedure('reward_private.normalize_item_type(text)') is null as normalization_unused,
  to_regprocedure('reward_private.guard_unique_item_rule()') is null as trigger_function_unused,
  not exists(select 1 from pg_trigger where tgrelid='public.reward_rule'::regclass and tgname='reward_rule_unique_item') as trigger_name_unused,
  (select count(*) from (
    select lower(regexp_replace(btrim(r.item_category),'[[:space:]_-]+','_','g'))
    from public.reward_rule r where r.source_type='smart_bin_disposal' and r.deleted_at is null
      and not exists(select 1 from public.reward_rule newer where newer.rule_key=r.rule_key and newer.version>r.version)
    group by 1 having count(*)>1
  ) duplicate_items) as existing_duplicate_item_count;
