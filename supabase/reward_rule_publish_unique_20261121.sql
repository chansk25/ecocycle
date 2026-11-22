-- Local candidate. Apply only after separate owner approval.
-- No installation-time rule cleanup, reward changes or hardware changes.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';

do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_save_reward_rule(jsonb,uuid,jsonb)') and md5(replace(prosrc,E'\r\n',E'\n'))='a5efac9061c00d34f13055667ff68ed3')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_change_reward_rule_state(uuid,boolean,jsonb)') and md5(replace(prosrc,E'\r\n',E'\n'))='fd34b1f5d32a968bffd0442308d01dd0') then
    raise exception 'Unexpected rule functions. Review before applying rule publishing.';
  end if;
end $$;

create function reward_private.normalize_item_type(p_item text)
returns text language sql immutable strict set search_path='' as $$
  select lower(regexp_replace(btrim(p_item), '[[:space:]_-]+', '_', 'g'))
$$;

-- The existing rule lock serializes both legacy and new writers. Historical
-- revisions of the same logical rule remain possible; new duplicate keys do not.
create function reward_private.guard_unique_item_rule()
returns trigger language plpgsql security definer set search_path='' as $$
declare previous public.reward_rule%rowtype; item text;
begin
  if new.source_type<>'smart_bin_disposal' then return new; end if;
  perform pg_advisory_xact_lock(735032);
  item:=reward_private.normalize_item_type(new.item_category);
  if item is null or item !~ '^[a-z][a-z0-9_]{0,99}$' then
    raise exception 'Enter a valid item type.' using errcode='22023';
  end if;
  select * into previous from public.reward_rule where rule_key=new.rule_key order by version desc limit 1;
  if previous.rule_id is not null then
    if previous.source_type is distinct from new.source_type
      or reward_private.normalize_item_type(previous.item_category) is distinct from item then
      raise exception 'The item type of an existing rule cannot be changed.' using errcode='22023';
    end if;
    return new;
  end if;
  if exists(select 1 from public.reward_rule r
    where r.source_type='smart_bin_disposal' and r.deleted_at is null
      and reward_private.normalize_item_type(r.item_category)=item
      and not exists(select 1 from public.reward_rule newer where newer.rule_key=r.rule_key and newer.version>r.version)) then
    raise exception 'This item already has a rule. Edit the existing rule.' using errcode='22023';
  end if;
  return new;
end $$;

create trigger reward_rule_unique_item before insert on public.reward_rule
  for each row execute function reward_private.guard_unique_item_rule();

-- Publish is one transaction. A repeated request returns the same rule rather
-- than creating or reactivating another rule after a lost response.
create function public.admin_publish_smart_bin_reward_rule(
  p_item_type text,p_points integer,p_request_id uuid
) returns uuid language plpgsql security definer set search_path='' as $$
declare item text; key text; prior public.reward_rule%rowtype; id uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Administrator required.' using errcode='42501';
  end if;
  item:=reward_private.normalize_item_type(p_item_type);
  if p_item_type is null or length(p_item_type)>200 or item !~ '^[a-z][a-z0-9_]{0,99}$'
    or p_points is null or p_points<0 or p_request_id is null then
    raise exception 'Enter an item type and a valid whole number of points.' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(735031);
  perform pg_advisory_xact_lock(735032);
  key:='smart_bin_item_'||p_request_id::text;
  select * into prior from public.reward_rule where rule_key=key order by version desc limit 1;
  if prior.rule_id is not null then
    if prior.created_by is distinct from auth.uid() or prior.source_type<>'smart_bin_disposal'
      or prior.item_category is distinct from item or prior.base_points is distinct from p_points
      or prior.deleted_at is not null then
      raise exception 'This publishing request changed. Refresh the rules before trying again.' using errcode='40001';
    end if;
    return prior.rule_id;
  end if;
  id:=public.admin_create_reward_rule(jsonb_build_object(
    'rule_key',key,'source_type','smart_bin_disposal','item_category',item,
    'base_points',p_points,'max_points',greatest(p_points,1),
    'weight_points_per_kg',0,'campaign_bonus_points',0,'effective_from',now()));
  perform public.admin_set_reward_rule_active(id,true);
  return id;
end $$;

revoke all on function reward_private.normalize_item_type(text),reward_private.guard_unique_item_rule()
  from public,anon,authenticated,service_role;
revoke all on function public.admin_publish_smart_bin_reward_rule(text,integer,uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.admin_publish_smart_bin_reward_rule(text,integer,uuid) to authenticated;

-- Existing edit/state APIs below retain all original fields and snapshot checks.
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
    if rule.item_category is null or rule.item_category !~ '^[a-z][a-z0-9_]{0,99}$' then
      raise exception 'Enter a valid item type.' using errcode='22023'; end if;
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
    if original.item_category !~ '^[a-z][a-z0-9_]{0,99}$' then
      raise exception 'Enter a valid item type.' using errcode='22023'; end if;
    -- Publishing starts now, without exposing scheduling/version controls.
    id:=public.admin_create_reward_rule(jsonb_build_object('rule_key',original.rule_key,'source_type',original.source_type,
      'item_category',original.item_category,'base_points',original.base_points,'max_points',greatest(original.base_points,1),
      'weight_points_per_kg',0,'campaign_bonus_points',0,'effective_from',now()));
  end if;
  perform public.admin_set_reward_rule_active(id,p_active);
  return id;
end $$;

notify pgrst,'reload schema';
commit;
