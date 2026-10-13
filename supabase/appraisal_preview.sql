-- Run after appraisal_all_estimates.sql. A preview uses the installed pricing
-- rules but does not create an item, appraisal, or Storage object.
begin;

create or replace function private.preview_customer_appraisal_v2(
  p_reference_id integer,
  p_unlocked boolean,
  p_screen_condition text,
  p_body_condition text,
  p_battery text,
  p_biometric_ok boolean,
  p_core_functions_ok boolean,
  p_cameras_ok boolean,
  p_issues text[]
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  reference_row public.appraisal_price_reference%rowtype;
  answers_value jsonb;
  quote_value record;
begin
  if auth.uid() is null or public.current_app_role() is distinct from
      'customer'::public.app_role or not exists (
        select 1 from public.customer c
        where c.user_id = auth.uid() and c.customer_status = 'active'
      ) then
    raise exception 'An active customer account is required.';
  end if;
  if p_unlocked is null or p_biometric_ok is null or
     p_core_functions_ok is null or p_cameras_ok is null or
     p_screen_condition is null or p_screen_condition not in
       ('flawless', 'minor_scratches', 'heavy_scratches', 'cracked', 'not_working') or
     p_body_condition is null or p_body_condition not in
       ('flawless', 'minor_scratches', 'heavy_scratches', 'dented', 'cracked') or
     p_battery is null or p_battery not in ('healthy', 'reduced', 'weak') or
     p_issues is null or exists (
       select 1 from unnest(p_issues) as issue(value)
       where value is null or value not in
         ('swollen_battery', 'liquid_damage', 'no_power',
          'non_genuine_parts', 'rooted')
     ) then
    raise exception 'Complete the device condition check.';
  end if;

  select * into reference_row from public.appraisal_price_reference
  where reference_id = p_reference_id and active;
  if not found then
    raise exception 'Select an available phone or tablet model.';
  end if;
  answers_value := jsonb_build_object(
    'unlocked', p_unlocked,
    'screen_condition', p_screen_condition,
    'body_condition', p_body_condition,
    'battery', p_battery,
    'biometric_ok', p_biometric_ok,
    'core_functions_ok', p_core_functions_ok,
    'cameras_ok', p_cameras_ok,
    'issues', to_jsonb(p_issues)
  );
  select * into quote_value from private.condition_quote(
    answers_value, reference_row.trade_in_reference_rm
  );
  return jsonb_build_object(
    'estimated_price', quote_value.estimated_price,
    'reference_price', reference_row.trade_in_reference_rm,
    'grade', quote_value.grade,
    'rule_version', 2,
    'condition_answers', answers_value,
    'calculation_breakdown', jsonb_build_object(
      'source_reference_id', reference_row.reference_id,
      'source_month', reference_row.source_month,
      'source_url', reference_row.source_url
    ) || quote_value.breakdown
  );
end;
$$;
revoke execute on function private.preview_customer_appraisal_v2(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[]
) from public, anon, authenticated;
grant execute on function private.preview_customer_appraisal_v2(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[]
) to authenticated;

create or replace function public.preview_customer_appraisal_v2(
  p_reference_id integer,
  p_unlocked boolean,
  p_screen_condition text,
  p_body_condition text,
  p_battery text,
  p_biometric_ok boolean,
  p_core_functions_ok boolean,
  p_cameras_ok boolean,
  p_issues text[]
)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select private.preview_customer_appraisal_v2(
    p_reference_id, p_unlocked, p_screen_condition, p_body_condition,
    p_battery, p_biometric_ok, p_core_functions_ok, p_cameras_ok, p_issues
  );
$$;
revoke execute on function public.preview_customer_appraisal_v2(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[]
) from public, anon, authenticated;
grant execute on function public.preview_customer_appraisal_v2(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[]
) to authenticated;

notify pgrst, 'reload schema';
commit;
