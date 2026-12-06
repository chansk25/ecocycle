-- Run once in the Supabase SQL Editor, after appraisal_catalog_seed.sql,
-- appraisal_all_estimates.sql and admin_operations_setup.sql.
-- Data only: no table, column or function changes. New estimates use the new
-- values at once; saved estimates keep the factors recorded with them.
-- An administrator can still change any of these on the AI Pricing page, so
-- running this again would undo such a later change.
begin;

-- 1. Stop new estimates for models whose trade-in reference is under RM 50.
--    A home pickup costs more than these devices return. The rows stay in the
--    catalogue (shown as "Not offered") and can be turned on again.
do $$
declare stopped integer;
begin
  update public.appraisal_price_reference set active = false
  where trade_in_reference_rm < 50 and active;
  get diagnostics stopped = row_count;
  if stopped > 0 then
    perform private.audit('pricing.reference_changed', 'price_reference',
      'under-rm-50',
      stopped || ' models with a reference under RM 50 are no longer offered.',
      jsonb_build_object('threshold_rm', 50, 'models', stopped));
  end if;
  raise notice 'Models no longer offered: %', stopped;
end $$;

-- 2. Three condition factors that took off more than the repair they stand
--    for. Body cracked stays below dented (0.780).
do $$
declare
  change record;
  old_factor numeric;
begin
  for change in select * from (values
    ('body_condition', 'cracked', 0.750),  -- was 0.680: back glass costs less than a screen
    ('battery', 'weak', 0.800),            -- was 0.750: above a battery replacement on dear models
    ('issue', 'rooted', 0.900)             -- was 0.800: reversible, lighter than non-genuine parts
  ) as v(condition_key, answer_key, factor) loop
    select r.factor into old_factor from public.appraisal_condition_rule r
    where r.rule_version = 2 and r.condition_key = change.condition_key
      and r.answer_key = change.answer_key for update;
    if old_factor is null then
      raise exception 'Pricing rule % = % not found.',
        change.condition_key, change.answer_key;
    end if;
    if old_factor is distinct from change.factor then
      update public.appraisal_condition_rule set factor = change.factor
      where rule_version = 2 and condition_key = change.condition_key
        and answer_key = change.answer_key;
      perform private.audit('pricing.factor_changed', 'pricing_rule',
        change.condition_key || '=' || change.answer_key,
        change.condition_key || ' / ' || change.answer_key || ': ' ||
          old_factor || ' to ' || change.factor,
        jsonb_build_object('from', old_factor, 'to', change.factor));
    end if;
  end loop;
end $$;

commit;
