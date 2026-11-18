-- Owner-requested configuration: create and publish four fixed Smart Bin rates.
-- Uses existing admin rule functions and audits; no schema/function changes.
-- Does not change old rules, past disposal records, points or other modules.
-- Maintenance execution attributes created_by/audits to the unique active admin.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
do $rates$
declare admins uuid[]; admin_id uuid; item record; existing public.reward_rule%rowtype; id uuid;
  stamp timestamptz:=now(); old_sub text:=current_setting('request.jwt.claim.sub',true);
  old_role text:=current_setting('request.jwt.claim.role',true);
begin
  if current_user not in ('postgres','supabase_admin') then
    raise exception 'This configuration script requires the maintenance connection.';
  end if;
  -- Match reward-core lock ordering before publishing any category rate.
  perform pg_advisory_xact_lock(735031);
  perform pg_advisory_xact_lock(735032);
  select array_agg(p.id order by p.id) into admins from public.profiles p
    where p.role::text='admin' and p.status='active' and p.deleted_at is null;
  if coalesce(array_length(admins,1),0)<>1 then
    raise exception 'Exactly one active administrator is required for configuration attribution.';
  end if;
  admin_id:=admins[1];
  perform set_config('request.jwt.claim.sub',admin_id::text,true);
  perform set_config('request.jwt.claim.role','authenticated',true);
  for item in select * from (values
    ('smart_bin_usb_cable','usb_cable',10),
    ('smart_bin_wired_earphones','wired_earphones',15),
    ('smart_bin_phone_charger','phone_charger',20),
    ('smart_bin_computer_mouse','computer_mouse',20)
  ) as rates(rule_key,item_category,points) loop
    select * into existing from public.reward_rule where rule_key=item.rule_key order by version desc limit 1;
    if existing.rule_id is not null then
      if existing.source_type<>'smart_bin_disposal' or existing.item_category<>item.item_category
        or existing.base_points<>item.points or existing.max_points<>item.points
        or existing.weight_points_per_kg<>0 or existing.campaign_bonus_points<>0
        or existing.campaign_start_at is not null or existing.campaign_end_at is not null
        or existing.effective_from>stamp or existing.effective_to is not null then
        raise exception 'Existing rule % differs from the requested rate; no rules changed.',item.rule_key;
      end if;
      id:=existing.rule_id;
    else
      id:=public.admin_create_reward_rule(jsonb_build_object(
        'rule_key',item.rule_key,'source_type','smart_bin_disposal','item_category',item.item_category,
        'base_points',item.points,'weight_points_per_kg',0,'campaign_bonus_points',0,
        'max_points',item.points,'effective_from',stamp));
    end if;
    if not coalesce(existing.is_active,false) then
      perform public.admin_set_reward_rule_active(id,true);
    end if;
  end loop;
  perform set_config('request.jwt.claim.sub',coalesce(old_sub,''),true);
  perform set_config('request.jwt.claim.role',coalesce(old_role,''),true);
end $rates$;
select rule_key,item_category,base_points,max_points,is_active,effective_from
from public.reward_rule where rule_key in
  ('smart_bin_usb_cable','smart_bin_wired_earphones','smart_bin_phone_charger','smart_bin_computer_mouse')
order by item_category;
commit;
