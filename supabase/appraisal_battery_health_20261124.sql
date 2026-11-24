-- Install after appraisal_image_check.sql. Existing clients keep their v2 routes.
begin;

create or replace function public.create_measured_battery_appraisal(
  p_reference_id integer, p_unlocked boolean, p_screen_condition text,
  p_body_condition text, p_battery_health_pct integer, p_biometric_ok boolean,
  p_core_functions_ok boolean, p_cameras_ok boolean, p_issues text[],
  p_image_path text default null, p_image_check jsonb default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  saved_id uuid;
  battery_band text;
begin
  if auth.uid() is null or public.current_app_role() is distinct from
      'customer'::public.app_role then
    raise exception 'An active customer account is required.';
  end if;
  if p_battery_health_pct is null or p_battery_health_pct not between 0 and 100 then
    raise exception 'Enter a battery health percentage from 0 to 100.';
  end if;
  if not exists (select 1 from public.appraisal_price_reference
      where reference_id = p_reference_id and active and lower(brand) = 'apple'
      and model ~* '\m(iphone|ipad)\M') then
    raise exception 'A measured battery reading requires an iPhone or iPad.';
  end if;
  battery_band := case when p_battery_health_pct >= 90 then 'healthy'
                       when p_battery_health_pct >= 80 then 'reduced' else 'weak' end;
  saved_id := private.create_customer_appraisal_with_image_check(
    p_reference_id, p_unlocked, p_screen_condition, p_body_condition, battery_band,
    p_biometric_ok, p_core_functions_ok, p_cameras_ok, p_issues, p_image_path, p_image_check);
  update public.price_appraisal
     set condition_answers = condition_answers || jsonb_build_object('battery_health_pct', p_battery_health_pct)
   where appraisal_id = saved_id;
  return saved_id;
end;
$$;
revoke all on function public.create_measured_battery_appraisal(integer, boolean, text, text, integer, boolean, boolean, boolean, text[], text, jsonb) from public, anon;
grant execute on function public.create_measured_battery_appraisal(integer, boolean, text, text, integer, boolean, boolean, boolean, text[], text, jsonb) to authenticated;
notify pgrst, 'reload schema';
commit;
