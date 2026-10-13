-- Run after appraisal_v2.sql. This supersedes appraisal_quote_fix.sql if it
-- was previously applied. Every valid condition combination gets an RM quote.
-- Final payment remains subject to ownership checks and physical inspection.
begin;

create table if not exists public.appraisal_condition_rule (
  rule_version integer not null check (rule_version > 0),
  condition_key text not null,
  answer_key text not null,
  factor numeric(5, 3) not null check (factor > 0 and factor <= 1),
  primary key (rule_version, condition_key, answer_key)
);
alter table public.appraisal_condition_rule enable row level security;
revoke all on public.appraisal_condition_rule from public, anon, authenticated;

-- These are transparent FYP pricing assumptions, not CompAsia quotations.
-- Each factor multiplies the model/capacity reference trade-in value.
insert into public.appraisal_condition_rule
  (rule_version, condition_key, answer_key, factor)
values
  (2, 'unlocked', 'true', 1.000),
  (2, 'unlocked', 'false', 0.060),
  (2, 'screen_condition', 'flawless', 1.000),
  (2, 'screen_condition', 'minor_scratches', 0.960),
  (2, 'screen_condition', 'heavy_scratches', 0.850),
  (2, 'screen_condition', 'cracked', 0.620),
  (2, 'screen_condition', 'not_working', 0.400),
  (2, 'body_condition', 'flawless', 1.000),
  (2, 'body_condition', 'minor_scratches', 0.980),
  (2, 'body_condition', 'heavy_scratches', 0.880),
  (2, 'body_condition', 'dented', 0.780),
  (2, 'body_condition', 'cracked', 0.680),
  (2, 'battery', 'healthy', 1.000),
  (2, 'battery', 'reduced', 0.900),
  (2, 'battery', 'weak', 0.750),
  (2, 'biometric_ok', 'true', 1.000),
  (2, 'biometric_ok', 'false', 0.830),
  (2, 'core_functions_ok', 'true', 1.000),
  (2, 'core_functions_ok', 'false', 0.720),
  (2, 'cameras_ok', 'true', 1.000),
  (2, 'cameras_ok', 'false', 0.820),
  (2, 'issue', 'swollen_battery', 0.550),
  (2, 'issue', 'liquid_damage', 0.550),
  (2, 'issue', 'no_power', 0.280),
  (2, 'issue', 'non_genuine_parts', 0.870),
  (2, 'issue', 'rooted', 0.800),
  (2, 'issue', 'none', 1.000)
on conflict (rule_version, condition_key, answer_key) do nothing;

create or replace function private.condition_factor(
  p_rule_version integer, p_condition_key text, p_answer_key text
)
returns numeric language plpgsql stable security definer set search_path = '' as $$
declare
  factor_value numeric;
begin
  select rule.factor into factor_value
  from public.appraisal_condition_rule as rule
  where rule.rule_version = p_rule_version
    and rule.condition_key = p_condition_key
    and rule.answer_key = p_answer_key;
  if factor_value is null then
    raise exception 'Missing appraisal factor for % = %.',
      p_condition_key, p_answer_key;
  end if;
  return factor_value;
end;
$$;
revoke execute on function private.condition_factor(integer, text, text)
  from public, anon, authenticated;

create or replace function private.condition_quote(
  p_answers jsonb, p_reference_price numeric
)
returns table (
  estimated_price numeric(10, 2),
  grade char(1),
  factor numeric(8, 4),
  breakdown jsonb
) language plpgsql stable security definer set search_path = '' as $$
declare
  rule_version_value constant integer := 2;
  unlocked_factor numeric;
  screen_factor numeric;
  body_factor numeric;
  battery_factor numeric;
  biometric_factor numeric;
  functions_factor numeric;
  cameras_factor numeric;
  issues_factor numeric := 1;
  issue_factor numeric;
  issue_value text;
  issue_breakdown jsonb := '{}'::jsonb;
  no_power boolean;
  swollen_battery boolean;
  raw_factor numeric;
begin
  if p_reference_price is null or p_reference_price < 0 or
     jsonb_typeof(p_answers->'issues') is distinct from 'array' then
    raise exception 'The saved device answers or reference price are invalid.';
  end if;

  unlocked_factor := private.condition_factor(
    rule_version_value, 'unlocked', p_answers->>'unlocked');
  screen_factor := private.condition_factor(
    rule_version_value, 'screen_condition', p_answers->>'screen_condition');
  body_factor := private.condition_factor(
    rule_version_value, 'body_condition', p_answers->>'body_condition');
  battery_factor := private.condition_factor(
    rule_version_value, 'battery', p_answers->>'battery');
  biometric_factor := private.condition_factor(
    rule_version_value, 'biometric_ok', p_answers->>'biometric_ok');
  functions_factor := private.condition_factor(
    rule_version_value, 'core_functions_ok', p_answers->>'core_functions_ok');
  cameras_factor := private.condition_factor(
    rule_version_value, 'cameras_ok', p_answers->>'cameras_ok');

  no_power := (p_answers->'issues') ? 'no_power';
  swollen_battery := (p_answers->'issues') ? 'swollen_battery';
  if jsonb_array_length(p_answers->'issues') = 0 then
    issues_factor := private.condition_factor(
      rule_version_value, 'issue', 'none');
  end if;
  for issue_value in
    select distinct selected.value
    from jsonb_array_elements_text(p_answers->'issues') as selected(value)
  loop
    issue_factor := private.condition_factor(
      rule_version_value, 'issue', issue_value);
    issues_factor := issues_factor * issue_factor;
    issue_breakdown := issue_breakdown ||
      jsonb_build_object(issue_value, issue_factor);
  end loop;

  -- A device that cannot power on cannot separately fail untestable features.
  if no_power then
    biometric_factor := 1;
    functions_factor := 1;
    cameras_factor := 1;
    if p_answers->>'screen_condition' = 'not_working' then
      screen_factor := 1;
    end if;
  end if;
  -- A swollen battery already includes the battery replacement risk.
  if swollen_battery then
    battery_factor := 1;
  end if;

  raw_factor := unlocked_factor * screen_factor * body_factor *
    battery_factor * biometric_factor * functions_factor * cameras_factor *
    issues_factor;
  factor := round(greatest(0.030, least(1, raw_factor)), 4);
  estimated_price := case
    when p_reference_price = 0 then 0
    else greatest(1, round(p_reference_price * factor, 0))
  end;
  grade := case
    when factor >= 0.900 then 'A'
    when factor >= 0.750 then 'B'
    when factor >= 0.500 then 'C'
    else 'D'
  end;
  breakdown := jsonb_build_object(
    'method', 'condition_factors_v2',
    'currency', 'MYR',
    'factor', factor,
    'raw_factor', round(raw_factor, 6),
    'minimum_factor', 0.030,
    'components', jsonb_build_object(
      'unlocked', unlocked_factor,
      'screen_condition', screen_factor,
      'body_condition', body_factor,
      'battery', battery_factor,
      'biometric_ok', biometric_factor,
      'core_functions_ok', functions_factor,
      'cameras_ok', cameras_factor,
      'issues', issue_breakdown
    ),
    'no_power_function_checks_not_counted', no_power,
    'swollen_battery_health_not_counted', swollen_battery
  );
  return next;
end;
$$;
revoke execute on function private.condition_quote(jsonb, numeric)
  from public, anon, authenticated;

create or replace function private.create_customer_appraisal_all_estimates(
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
  reference_value numeric;
  answers_value jsonb;
  quote_value record;
begin
  -- The existing V2 implementation retains customer/photo validation and
  -- inserts all Project 1 attributes before the quote is updated atomically.
  appraisal_value := private.create_customer_appraisal_v2(
    p_reference_id, p_unlocked, p_screen_condition, p_body_condition,
    p_battery, p_biometric_ok, p_core_functions_ok, p_cameras_ok,
    p_issues, p_image_path
  );
  select item_id, reference_price, condition_answers
    into item_value, reference_value, answers_value
  from public.price_appraisal
  where appraisal_id = appraisal_value;
  if item_value is null then
    raise exception 'The saved appraisal could not be found.';
  end if;
  select * into quote_value
  from private.condition_quote(answers_value, reference_value);

  update public.price_appraisal
  set estimated_price = quote_value.estimated_price,
      grade = quote_value.grade,
      appraisal_status = 'estimated',
      rule_version = 2,
      calculation_breakdown = calculation_breakdown || quote_value.breakdown
  where appraisal_id = appraisal_value;

  update public.e_waste_item
  set condition_status = quote_value.grade
  where item_id = item_value;
  return appraisal_value;
end;
$$;
revoke execute on function private.create_customer_appraisal_all_estimates(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text
) from public, anon, authenticated;
grant execute on function private.create_customer_appraisal_all_estimates(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text
) to authenticated;

-- The installed Flutter app can keep calling its existing RPC name.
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
  select private.create_customer_appraisal_all_estimates(
    p_reference_id, p_unlocked, p_screen_condition, p_body_condition,
    p_battery, p_biometric_ok, p_core_functions_ok, p_cameras_ok,
    p_issues, p_image_path
  );
$$;
revoke execute on function public.create_customer_appraisal_v2(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text
) from public, anon, authenticated;
grant execute on function public.create_customer_appraisal_v2(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text
) to authenticated;

-- Reprice saved V2 quotes without changing inspected/confirmed final prices.
do $$
declare
  saved record;
  quote_value record;
begin
  for saved in
    select appraisal_id, item_id, reference_price, condition_answers
    from public.price_appraisal
    where appraisal_status in ('estimated', 'manual_review')
      and final_price is null
      and condition_answers ? 'screen_condition'
      and calculation_breakdown->>'method' is distinct from
        'condition_factors_v2'
  loop
    select * into quote_value
    from private.condition_quote(
      saved.condition_answers, saved.reference_price);
    update public.price_appraisal
    set estimated_price = quote_value.estimated_price,
        grade = quote_value.grade,
        appraisal_status = 'estimated',
        rule_version = 2,
        calculation_breakdown = calculation_breakdown || quote_value.breakdown
    where appraisal_id = saved.appraisal_id;
    update public.e_waste_item
    set condition_status = quote_value.grade
    where item_id = saved.item_id;
  end loop;
end;
$$;

notify pgrst, 'reload schema';
commit;
