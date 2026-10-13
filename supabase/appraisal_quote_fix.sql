-- Run after appraisal_v2.sql. Repairable faults receive a conservative
-- Grade D buyback estimate; unsafe or unverifiable devices remain in review.
begin;

create or replace function private.create_customer_appraisal_quote_v3(
  p_reference_id integer,
  p_unlocked boolean,
  p_screen_condition text,
  p_body_condition text,
  p_battery text,
  p_biometric_ok boolean,
  p_core_functions_ok boolean,
  p_cameras_ok boolean,
  p_issues text[],
  p_image_path text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  appraisal_value uuid;
  item_value uuid;
  state_value text;
  reference_value numeric(10, 2);
  version_value integer;
  factor_value numeric(4, 2);
begin
  appraisal_value := private.create_customer_appraisal_v2(
    p_reference_id, p_unlocked, p_screen_condition, p_body_condition,
    p_battery, p_biometric_ok, p_core_functions_ok, p_cameras_ok,
    p_issues, p_image_path
  );

  -- A price would be unreliable for a locked, unsafe, water-damaged,
  -- unpowered, or rooted device. The original review record is retained.
  if not p_unlocked or p_issues && array[
    'swollen_battery', 'liquid_damage', 'no_power', 'rooted'
  ]::text[] then
    return appraisal_value;
  end if;

  select item_id, appraisal_status, reference_price, rule_version
    into item_value, state_value, reference_value, version_value
  from public.price_appraisal
  where appraisal_id = appraisal_value;
  if state_value <> 'manual_review' then
    return appraisal_value;
  end if;

  select factor into factor_value
  from public.appraisal_rule_set
  where rule_version = version_value and grade = 'D' and active;
  if factor_value is null then
    raise exception 'The active appraisal rule set is incomplete.';
  end if;

  update public.price_appraisal
  set estimated_price = round(reference_value * factor_value, 0),
      grade = 'D',
      appraisal_status = 'estimated',
      calculation_breakdown = calculation_breakdown || jsonb_build_object(
        'factor', factor_value,
        'method', 'rule_based_v3',
        'repairable_fault_discount', true
      )
  where appraisal_id = appraisal_value;

  update public.e_waste_item
  set condition_status = 'D'
  where item_id = item_value;
  return appraisal_value;
end;
$$;

revoke execute on function private.create_customer_appraisal_quote_v3(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text
) from public, anon, authenticated;
grant execute on function private.create_customer_appraisal_quote_v3(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text
) to authenticated;

-- Keep the existing RPC name so previously installed apps also receive
-- the corrected pricing after this migration is applied.
create or replace function public.create_customer_appraisal_v2(
  p_reference_id integer,
  p_unlocked boolean,
  p_screen_condition text,
  p_body_condition text,
  p_battery text,
  p_biometric_ok boolean,
  p_core_functions_ok boolean,
  p_cameras_ok boolean,
  p_issues text[],
  p_image_path text default null
)
returns uuid language sql security invoker set search_path = '' as $$
  select private.create_customer_appraisal_quote_v3(
    p_reference_id, p_unlocked, p_screen_condition, p_body_condition,
    p_battery, p_biometric_ok, p_core_functions_ok, p_cameras_ok,
    p_issues, p_image_path
  );
$$;

-- Existing safe, repairable review records receive the same Grade D quote.
-- V1 records are excluded because they lack the detailed V2 answers.
with repaired as (
  update public.price_appraisal as appraisal
  set estimated_price = round(appraisal.reference_price * rule.factor, 0),
      grade = 'D',
      appraisal_status = 'estimated',
      calculation_breakdown = appraisal.calculation_breakdown || jsonb_build_object(
        'factor', rule.factor,
        'method', 'rule_based_v3',
        'repairable_fault_discount', true
      )
  from public.appraisal_rule_set as rule
  where appraisal.appraisal_status = 'manual_review'
    and appraisal.condition_answers->>'unlocked' = 'true'
    and jsonb_typeof(appraisal.condition_answers->'issues') = 'array'
    and not ((appraisal.condition_answers->'issues') ?| array[
      'swollen_battery', 'liquid_damage', 'no_power', 'rooted'
    ])
    and rule.rule_version = appraisal.rule_version
    and rule.grade = 'D'
    and rule.active
  returning appraisal.item_id
)
update public.e_waste_item as item
set condition_status = 'D'
where item.item_id in (select item_id from repaired);

notify pgrst, 'reload schema';
commit;
