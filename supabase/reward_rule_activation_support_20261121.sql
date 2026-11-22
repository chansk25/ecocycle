-- Local candidate. Separate approval is required before live SQL.
-- Creates rules as inactive; activation requires a supported Smart Bin item.
-- Installation changes no existing rules, reward amounts or other records.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
lock table public.reward_rule in share row exclusive mode;

do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_publish_smart_bin_reward_rule(text,integer,uuid)') and md5(replace(prosrc,E'\r\n',E'\n'))='6bdcd7c516211101cbbfab96d1f70c50')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_change_reward_rule_state(uuid,boolean,jsonb)') and md5(replace(prosrc,E'\r\n',E'\n'))='c4aaef22ffc53b96259bc8ca345e9d15') then
    raise exception 'Unexpected rule functions. Review before installing supported activation.';
  end if;
  if exists(select 1 from public.reward_rule where source_type='smart_bin_disposal' and is_active
    and item_category not in ('usb_cable','phone_charger','wired_earphones','computer_mouse')) then
    raise exception 'Deactivate existing unsupported Smart Bin rules before applying this update.';
  end if;
end $$;

-- Matches the current accepted item catalogue in smart_bin_demo_step. Adding a
-- reward rule never adds recognition support. Update this list with acceptance
-- and AI integration when the Smart Bin gains another supported item type.
create function reward_private.smart_bin_supports_item(p_item text)
returns boolean language sql immutable set search_path='' as $$
  select coalesce(p_item in ('usb_cable','phone_charger','wired_earphones','computer_mouse'),false)
$$;

create function reward_private.guard_supported_rule_activation()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.source_type='smart_bin_disposal' and new.is_active
    and not reward_private.smart_bin_supports_item(new.item_category) then
    raise exception 'This item is not supported by the Smart Bin yet.' using errcode='22023';
  end if;
  return new;
end $$;

-- Covers normal activation, legacy state/save APIs and direct active inserts.
create trigger reward_rule_supported_activation before insert or update of is_active on public.reward_rule
  for each row execute function reward_private.guard_supported_rule_activation();

-- Existing request keys and retry identity are retained. New requests never activate.
create function public.admin_create_smart_bin_reward_rule(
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
      raise exception 'This rule creation request changed. Refresh the rules before trying again.' using errcode='40001';
    end if;
    return prior.rule_id;
  end if;
  id:=public.admin_create_reward_rule(jsonb_build_object(
    'rule_key',key,'source_type','smart_bin_disposal','item_category',item,
    'base_points',p_points,'max_points',greatest(p_points,1),
    'weight_points_per_kg',0,'campaign_bonus_points',0,'effective_from',now()));
  return id;
end $$;

-- A stale client using the former Publish RPC also creates an inactive rule.
-- It cannot silently bypass the new activation step.
create or replace function public.admin_publish_smart_bin_reward_rule(
  p_item_type text,p_points integer,p_request_id uuid
) returns uuid language plpgsql security definer set search_path='' as $$
begin
  return public.admin_create_smart_bin_reward_rule(p_item_type,p_points,p_request_id);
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
    if not reward_private.smart_bin_supports_item(original.item_category) then
      raise exception 'This item is not supported by the Smart Bin yet.' using errcode='22023'; end if;
    -- Publishing starts now, without exposing scheduling/version controls.
    id:=public.admin_create_reward_rule(jsonb_build_object('rule_key',original.rule_key,'source_type',original.source_type,
      'item_category',original.item_category,'base_points',original.base_points,'max_points',greatest(original.base_points,1),
      'weight_points_per_kg',0,'campaign_bonus_points',0,'effective_from',now()));
  end if;
  perform public.admin_set_reward_rule_active(id,p_active);
  return id;
end $$;

revoke all on function reward_private.smart_bin_supports_item(text),reward_private.guard_supported_rule_activation()
  from public,anon,authenticated,service_role;
revoke all on function public.admin_create_smart_bin_reward_rule(text,integer,uuid)
  from public,anon,authenticated,service_role;
grant execute on function public.admin_create_smart_bin_reward_rule(text,integer,uuid) to authenticated;
notify pgrst,'reload schema';
commit;
