-- Local candidate. Separate owner approval required before live SQL.
-- Adds deletion metadata and retains rule rows for reward history.
-- Installation deletes/deactivates no rules and changes no reward balances.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_create_reward_rule(jsonb)') and md5(replace(prosrc,E'\r\n',E'\n'))='8fc417b0c361b93478d52e3c57793859')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_list_reward_rules(timestamptz,uuid,integer)') and md5(replace(prosrc,E'\r\n',E'\n'))='18aa193fc49a15ef5844b0651609dbc0')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_save_reward_rule(jsonb,uuid,jsonb)') and md5(replace(prosrc,E'\r\n',E'\n'))='e128e824ce0ac53abec72dd9b2c75ad1')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_change_reward_rule_state(uuid,boolean,jsonb)') and md5(replace(prosrc,E'\r\n',E'\n'))='f52a843d3cbd0a0f8bda75c79d4a3a67')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('reward_private.guard_rule()') and md5(replace(prosrc,E'\r\n',E'\n'))='df14f3efe42ee1c238d46eef94e9f764') then
    raise exception 'Unexpected installed rule functions. Review before adding deletion.';
  end if;
end $$;
alter table public.reward_rule add column deleted_at timestamptz;
alter table public.reward_rule add constraint reward_rule_deleted_inactive
  check(deleted_at is null or (not is_active and isfinite(deleted_at)));

create or replace function reward_private.guard_rule()
returns trigger language plpgsql set search_path='' as $$
begin
  if tg_op='DELETE' then raise exception 'Reward rule history is retained.'; end if;
  if old.deleted_at is not null then raise exception 'Deleted rules cannot be changed.' using errcode='22023'; end if;
  if (to_jsonb(new)-array['is_active','deleted_at'])<>(to_jsonb(old)-array['is_active','deleted_at']) then
    raise exception 'Create a new reward rule version.'; end if;
  if new.deleted_at is not null and (new.is_active or not isfinite(new.deleted_at)) then
    raise exception 'Deleted rules must be inactive with a valid deletion time.' using errcode='22023'; end if;
  if new.is_active and (select r.deleted_at from public.reward_rule r where r.rule_key=new.rule_key order by r.version desc limit 1) is not null then
    raise exception 'This rule was deleted. Use a new rule key.' using errcode='22023'; end if;
  return new;
end $$;

create or replace function public.admin_create_reward_rule(p_rule jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare rule public.reward_rule%rowtype; id uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.'; end if;
  if p_rule is null or jsonb_typeof(p_rule)<>'object' then raise exception 'Invalid rule.'; end if;
  perform pg_advisory_xact_lock(735032);
  rule:=jsonb_populate_record(null::public.reward_rule,p_rule);
  if (select r.deleted_at from public.reward_rule r where r.rule_key=rule.rule_key order by r.version desc limit 1) is not null then
    raise exception 'This rule was deleted. Use a new rule key.' using errcode='22023'; end if;
  if rule.source_type='smart_bin_disposal' then rule.weight_points_per_kg:=0; end if;
  insert into public.reward_rule(rule_key,version,source_type,item_category,base_points,weight_points_per_kg,
    campaign_bonus_points,campaign_start_at,campaign_end_at,max_points,effective_from,effective_to,created_by)
  values(rule.rule_key,(select coalesce(max(version),0)+1 from public.reward_rule where rule_key=rule.rule_key),rule.source_type,
    rule.item_category,rule.base_points,coalesce(rule.weight_points_per_kg,0),coalesce(rule.campaign_bonus_points,0),
    rule.campaign_start_at,rule.campaign_end_at,rule.max_points,rule.effective_from,rule.effective_to,auth.uid()) returning rule_id into id;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
    values(auth.uid(),'admin','reward.rule_created','reward_rule',id::text,'Created inactive reward rule version',jsonb_build_object('rule_id',id));
  return id;
end $$;

create or replace function public.admin_list_reward_rules(
  p_before timestamptz default null,p_before_id uuid default null,p_limit integer default 20
) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.' using errcode='42501'; end if;
  if p_limit is null or p_limit not between 1 and 50 or ((p_before is null)<>(p_before_id is null)) then
    raise exception 'Invalid rule page.' using errcode='22023'; end if;
  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc,t.rule_id desc),'[]') into result from (
    select r.* from public.reward_rule r
    where r.deleted_at is null and not exists(select 1 from public.reward_rule newer where newer.rule_key=r.rule_key and newer.version>r.version)
      and (p_before is null or (r.created_at,r.rule_id)<(p_before,p_before_id))
    order by r.created_at desc,r.rule_id desc limit p_limit+1) t;
  return result;
end $$;

create or replace function public.admin_save_reward_rule(
  p_rule jsonb,p_rule_id uuid default null,p_expected jsonb default null
) returns uuid language plpgsql security definer set search_path='' as $$
declare original public.reward_rule%rowtype; expected public.reward_rule%rowtype; rule public.reward_rule%rowtype;
  id uuid; stamp timestamptz:=now(); active boolean:=false;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.' using errcode='42501'; end if;
  if p_rule is null or jsonb_typeof(p_rule)<>'object'
    or p_rule-array['rule_key','source_type','item_category','base_points','weight_points_per_kg',
      'max_points','campaign_bonus_points','effective_from','effective_to','campaign_start_at','campaign_end_at']<>'{}'::jsonb then
    raise exception 'Invalid rule fields.' using errcode='22023'; end if;
  if jsonb_typeof(p_rule->'base_points') is distinct from 'number' or (p_rule->>'base_points')::numeric<0
    or (p_rule->>'base_points')::numeric>2147483647 or trunc((p_rule->>'base_points')::numeric)<>(p_rule->>'base_points')::numeric then
    raise exception 'Enter a valid whole number of points.' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(735031);
  perform pg_advisory_xact_lock(735032);
  rule:=jsonb_populate_record(null::public.reward_rule,p_rule);
  rule.rule_key:=trim(rule.rule_key); rule.rounding_mode:='floor';
  if p_rule_id is null then
    if p_expected is not null then raise exception 'Invalid new rule request.' using errcode='22023'; end if;
    if exists(select 1 from public.reward_rule r where r.rule_key=rule.rule_key) then
      if (select r.deleted_at from public.reward_rule r where r.rule_key=rule.rule_key order by r.version desc limit 1) is not null then
        raise exception 'This rule was deleted. Use a new rule key.' using errcode='22023'; end if;
      raise exception 'This rule key already exists. Edit the existing rule.' using errcode='22023'; end if;
  else
    select * into original from public.reward_rule where rule_id=p_rule_id for update;
    if original.rule_id is null then raise exception 'Rule not found.' using errcode='22023'; end if;
  if original.deleted_at is not null then raise exception 'This rule was deleted. Refresh the page.' using errcode='40001'; end if;
    if p_expected is null or jsonb_typeof(p_expected)<>'object' then raise exception 'Refresh this rule before saving.' using errcode='40001'; end if;
    expected:=jsonb_populate_record(null::public.reward_rule,p_expected);
    if to_jsonb(expected) is distinct from to_jsonb(original)
      or exists(select 1 from public.reward_rule r where r.rule_key=original.rule_key and r.version>original.version) then
      raise exception 'This rule changed. Refresh before saving.' using errcode='40001'; end if;
    if rule.rule_key is distinct from original.rule_key or rule.source_type is distinct from original.source_type then
      raise exception 'The rule key and reward source cannot be changed.' using errcode='22023'; end if;
    if exists(select 1 from public.reward_rule r where r.rule_key=original.rule_key and r.is_active and r.rule_id<>original.rule_id) then
      raise exception 'An earlier rule is still published. Review its publication before editing.' using errcode='40001'; end if;
    active:=original.is_active;
  end if;
  if rule.source_type='smart_bin_disposal' then
    if rule.item_category is null or rule.item_category not in ('usb_cable','phone_charger','wired_earphones','computer_mouse') then
      raise exception 'Choose a supported Smart Bin item type.' using errcode='22023'; end if;
    if original.rule_id is not null and rule.item_category is distinct from original.item_category then
      raise exception 'The item type cannot be changed. Create a separate rule for another item.' using errcode='22023'; end if;
    rule.weight_points_per_kg:=0; rule.max_points:=greatest(rule.base_points,1);
    rule.campaign_bonus_points:=0; rule.campaign_start_at:=null; rule.campaign_end_at:=null;
    rule.effective_from:=coalesce(original.effective_from,stamp); rule.effective_to:=null;
  end if;
  if original.rule_id is not null and
    (to_jsonb(rule)-array['rule_id','version','created_at','created_by','is_active'])=
    (to_jsonb(original)-array['rule_id','version','created_at','created_by','is_active']) then
    return original.rule_id;
  end if;
  if rule.source_type='smart_bin_disposal' then rule.effective_from:=stamp; end if;
  if active then perform public.admin_set_reward_rule_active(original.rule_id,false); end if;
  id:=public.admin_create_reward_rule(to_jsonb(rule));
  if active then perform public.admin_set_reward_rule_active(id,true); end if;
  if original.rule_id is not null then
    insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
      values(auth.uid(),'admin','reward.rule_edited','reward_rule',id::text,'Edited reward rule; previous awards preserved',
        jsonb_build_object('previous_rule_id',original.rule_id,'rule_id',id,'previous_points',original.base_points,'points',rule.base_points));
  end if;
  return id;
end $$;

create or replace function public.admin_change_reward_rule_state(
  p_rule_id uuid,p_active boolean,p_expected jsonb
) returns uuid language plpgsql security definer set search_path='' as $$
declare original public.reward_rule%rowtype; expected public.reward_rule%rowtype; id uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.' using errcode='42501'; end if;
  if p_active is null then raise exception 'Choose rule state.' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(735031);
  perform pg_advisory_xact_lock(735032);
  select * into original from public.reward_rule where rule_id=p_rule_id for update;
  if original.rule_id is null then raise exception 'Rule not found.' using errcode='22023'; end if;
  if original.deleted_at is not null then raise exception 'This rule was deleted. Refresh the page.' using errcode='40001'; end if;
  if p_expected is null or jsonb_typeof(p_expected)<>'object' then raise exception 'Refresh this rule before publishing.' using errcode='40001'; end if;
  expected:=jsonb_populate_record(null::public.reward_rule,p_expected);
  if to_jsonb(expected) is distinct from to_jsonb(original)
    or exists(select 1 from public.reward_rule r where r.rule_key=original.rule_key and r.version>original.version) then
    raise exception 'This rule changed. Refresh before publishing.' using errcode='40001'; end if;
  if p_active=original.is_active then return original.rule_id; end if;
  id:=original.rule_id;
  if p_active and original.source_type='smart_bin_disposal' then
    if original.item_category not in ('usb_cable','phone_charger','wired_earphones','computer_mouse') then
      raise exception 'Choose a supported Smart Bin item type.' using errcode='22023'; end if;
    -- Publishing starts now, without exposing scheduling/version controls.
    id:=public.admin_create_reward_rule(jsonb_build_object('rule_key',original.rule_key,'source_type',original.source_type,
      'item_category',original.item_category,'base_points',original.base_points,'max_points',greatest(original.base_points,1),
      'weight_points_per_kg',0,'campaign_bonus_points',0,'effective_from',now()));
  end if;
  perform public.admin_set_reward_rule_active(id,p_active);
  return id;
end $$;

create function public.admin_delete_reward_rule(p_rule_id uuid,p_expected jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare original public.reward_rule%rowtype; expected public.reward_rule%rowtype; active_id uuid; stamp timestamptz:=clock_timestamp();
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(735031);
  perform pg_advisory_xact_lock(735032);
  select * into original from public.reward_rule where rule_id=p_rule_id for update;
  if original.rule_id is null then raise exception 'Rule not found.' using errcode='22023'; end if;
  if p_expected is null or jsonb_typeof(p_expected)<>'object' then raise exception 'Refresh this rule before deleting.' using errcode='40001'; end if;
  expected:=jsonb_populate_record(null::public.reward_rule,p_expected);
  if exists(select 1 from public.reward_rule r where r.rule_key=original.rule_key and r.version>original.version) then
    raise exception 'This rule changed. Refresh before deleting.' using errcode='40001'; end if;
  if original.deleted_at is not null then
    if (to_jsonb(expected)-array['deleted_at','is_active'])=(to_jsonb(original)-array['deleted_at','is_active']) then return; end if;
    raise exception 'This rule changed. Refresh before deleting.' using errcode='40001';
  end if;
  if to_jsonb(expected) is distinct from to_jsonb(original) then
    raise exception 'This rule changed. Refresh before deleting.' using errcode='40001'; end if;
  for active_id in select r.rule_id from public.reward_rule r where r.rule_key=original.rule_key and r.is_active order by r.version loop
    perform public.admin_set_reward_rule_active(active_id,false);
  end loop;
  update public.reward_rule set deleted_at=stamp,is_active=false where rule_id=original.rule_id;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
    values(auth.uid(),'admin','reward.rule_deleted','reward_rule',original.rule_id::text,'Deleted reward rule from list; previous awards retained',
      jsonb_build_object('rule_key',original.rule_key,'deleted_at',stamp,'before',to_jsonb(original)));
end $$;
revoke all on function public.admin_delete_reward_rule(uuid,jsonb) from public,anon,service_role;
grant execute on function public.admin_delete_reward_rule(uuid,jsonb) to authenticated;
notify pgrst,'reload schema';
commit;
