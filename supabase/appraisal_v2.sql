-- Run after appraisal_setup.sql and appraisal_catalog_seed.sql.
-- Adds the guided brand/model/variant and condition-questionnaire flow.
begin;

create or replace function public.appraisal_models(
  p_category text,
  p_brand text,
  p_query text default ''
)
returns table (model text)
language sql stable security invoker set search_path = '' as $$
  select distinct r.model
  from public.appraisal_price_reference r
  where r.category = p_category
    and r.brand = p_brand
    and r.active
    and (
      nullif(trim(p_query), '') is null
      or position(lower(trim(p_query)) in lower(r.model)) > 0
    )
  order by r.model
  limit 500;
$$;
revoke execute on function public.appraisal_models(text, text, text)
  from public, anon, authenticated;
grant execute on function public.appraisal_models(text, text, text)
  to authenticated;

create or replace function private.create_customer_appraisal_v2(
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
  cosmetic_value text;
  functional_value boolean;
  appraisal_value uuid;
begin
  if p_unlocked is null or p_biometric_ok is null or
     p_core_functions_ok is null or p_cameras_ok is null or
     p_screen_condition is null or p_screen_condition not in
       ('flawless', 'minor_scratches', 'heavy_scratches', 'cracked', 'not_working') or
     p_body_condition is null or p_body_condition not in
       ('flawless', 'minor_scratches', 'heavy_scratches', 'dented', 'cracked') or
     p_battery is null or p_battery not in ('healthy', 'reduced', 'weak') or
     p_issues is null or
     exists (
       select 1 from unnest(p_issues) as selected_issue(value)
       where value is null or value not in
         ('swollen_battery', 'liquid_damage', 'no_power',
         'non_genuine_parts', 'rooted')
     ) then
    raise exception 'Complete the device condition check.';
  end if;

  cosmetic_value := case
    when p_screen_condition in ('cracked', 'not_working') or
      p_body_condition = 'cracked' then 'cracked'
    when p_screen_condition = 'heavy_scratches' or
      p_body_condition in ('heavy_scratches', 'dented') then 'heavy_wear'
    when p_screen_condition = 'minor_scratches' and
      p_body_condition = 'minor_scratches' then 'visible_wear'
    when p_screen_condition = 'minor_scratches' or
      p_body_condition = 'minor_scratches' then 'light_wear'
    else 'like_new'
  end;
  functional_value := p_biometric_ok and p_core_functions_ok and
    p_cameras_ok and cardinality(p_issues) = 0;

  appraisal_value := private.create_customer_appraisal(
    p_reference_id, cosmetic_value, p_battery,
    not ('no_power' = any(p_issues)), functional_value,
    not p_unlocked, p_image_path
  );

  update public.price_appraisal
  set condition_answers = condition_answers || jsonb_build_object(
        'unlocked', p_unlocked,
        'screen_condition', p_screen_condition,
        'body_condition', p_body_condition,
        'biometric_ok', p_biometric_ok,
        'cameras_ok', p_cameras_ok,
        'issues', to_jsonb(p_issues)
      ),
      calculation_breakdown = calculation_breakdown ||
        jsonb_build_object('method', 'rule_based_v2')
  where appraisal_id = appraisal_value;
  return appraisal_value;
end;
$$;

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
  select private.create_customer_appraisal_v2(
    p_reference_id, p_unlocked, p_screen_condition, p_body_condition,
    p_battery, p_biometric_ok, p_core_functions_ok, p_cameras_ok,
    p_issues, p_image_path
  );
$$;
revoke execute on function private.create_customer_appraisal_v2(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text
) from public, anon, authenticated;
grant execute on function private.create_customer_appraisal_v2(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text
) to authenticated;
revoke execute on function public.create_customer_appraisal_v2(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text
) from public, anon, authenticated;
grant execute on function public.create_customer_appraisal_v2(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text
) to authenticated;

notify pgrst, 'reload schema';
commit;
