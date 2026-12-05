-- Install after screen_scratches_20261126.sql.
-- Lets a customer keep a declared Cracked screen when the photo check reports
-- scratches. Only the grade rule in the customer appraisal function changes;
-- no table, column or stored value is added.
begin;

create or replace function private.create_customer_appraisal_with_image_check(
  p_reference_id integer,
  p_unlocked boolean,
  p_screen_condition text,
  p_body_condition text,
  p_battery text,
  p_biometric_ok boolean,
  p_core_functions_ok boolean,
  p_cameras_ok boolean,
  p_issues text[],
  p_image_path text default null,
  p_image_check jsonb default null
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  appraisal_value uuid;
  confidence_value double precision;
  field_name text;
begin
  -- SECURITY DEFINER must not bypass the current active-user guard, including
  -- the null-evidence path. auth.uid() still identifies the JWT caller.
  if auth.uid() is null or public.current_app_role() is distinct from
      'customer'::public.app_role then
    raise exception 'An active customer account is required.';
  end if;

  -- Delegate ALL existing arguments unchanged to the current public V2 RPC.
  -- It alone validates the customer, catalog, answers and Storage ownership,
  -- creates the item/appraisal and prices the customer's confirmed answers.
  appraisal_value := public.create_customer_appraisal_v2(
    p_reference_id, p_unlocked, p_screen_condition, p_body_condition,
    p_battery, p_biometric_ok, p_core_functions_ok, p_cameras_ok,
    p_issues, p_image_path
  );
  if p_image_check is null then
    return appraisal_value;
  end if;

  -- Any failure below rolls back the original item/appraisal as well. Do not
  -- catch errors here or turn evidence insertion into a best-effort write.
  if jsonb_typeof(p_image_check) is distinct from 'object' or
      octet_length(p_image_check::text) > 4096 then
    raise exception 'Image check must be a JSON object of at most 4096 bytes.';
  end if;
  if p_image_path is null then
    raise exception 'Image check requires an uploaded device photo.';
  end if;
  if exists (
    select 1 from jsonb_object_keys(p_image_check) as supplied(key)
    where supplied.key not in (
      'prediction', 'confidence', 'model_version', 'image_sha256',
      'declared_screen_condition', 'confirmed_screen_condition',
      'consistency_status', 'user_decision', 'reason'
    )
  ) then
    raise exception 'Image check contains unsupported fields.';
  end if;
  foreach field_name in array array[
    'prediction', 'model_version', 'image_sha256',
    'declared_screen_condition', 'confirmed_screen_condition',
    'consistency_status', 'user_decision', 'reason'
  ] loop
    if jsonb_typeof(p_image_check->field_name) is distinct from 'string' then
      raise exception 'Image check field % must be a string.', field_name;
    end if;
  end loop;

  if p_image_check->>'prediction' not in
      ('cracked','scratches','no_obvious_crack','inconclusive') or
      p_image_check->>'consistency_status' not in
      ('consistent', 'possible_mismatch', 'inconclusive', 'not_applicable') or
      p_image_check->>'user_decision' not in
      ('acknowledged', 'kept_answer', 'changed_answer', 'not_needed') then
    raise exception 'Invalid image check prediction, consistency status or user decision.';
  end if;
  if p_image_check->>'declared_screen_condition' not in
      ('flawless', 'minor_scratches', 'heavy_scratches', 'cracked', 'not_working') or
      (p_image_check->>'confirmed_screen_condition') is distinct from p_screen_condition then
    raise exception 'Image check must retain the initial screen answer and match the confirmed screen condition.';
  end if;
  -- A photo can miss a crack, so a customer who declared Cracked may keep that
  -- answer when the photo shows scratches only. The decision is recorded as
  -- kept_answer and the collector settles the grade at pickup. Every other
  -- declared grade still follows the scratch mapping.
  if p_image_check->>'prediction' = 'scratches' and p_screen_condition is distinct from
      private.screen_grade_for_scratches(p_image_check->>'declared_screen_condition') and not (
        p_image_check->>'declared_screen_condition' = 'cracked' and
        p_screen_condition = 'cracked' and
        p_image_check->>'user_decision' = 'kept_answer') then
    raise exception 'Confirmed grade does not match the scratch assessment.';
  end if;
  if length(p_image_check->>'model_version') not between 1 and 100 or
      length(btrim(p_image_check->>'model_version')) = 0 or
      length(p_image_check->>'reason') > 500 or
      p_image_check->>'image_sha256' !~ '^[0-9A-Fa-f]{64}$' then
    raise exception 'Image check requires a model version (1-100 characters), a 64-hex JPEG hash and a reason (at most 500 characters).';
  end if;

  -- Missing/JSON-null confidence is allowed. Check numeric range before float
  -- conversion so extreme JSON numbers cannot overflow or round into range.
  if p_image_check ? 'confidence' and
      jsonb_typeof(p_image_check->'confidence') <> 'null' then
    if jsonb_typeof(p_image_check->'confidence') is distinct from 'number' then
      raise exception 'Image check confidence must be a number from 0 to 1 or null.';
    end if;
    if (p_image_check->>'confidence')::numeric not between 0 and 1 then
      raise exception 'Image check confidence must be a number from 0 to 1 or null.';
    end if;
    confidence_value := (p_image_check->>'confidence')::double precision;
  end if;

  insert into public.appraisal_image_check (
    appraisal_id, photo_path, prediction, confidence, model_version,
    image_sha256, declared_screen_condition, confirmed_screen_condition,
    consistency_status, user_decision, reason
  ) values (
    appraisal_value, p_image_path, p_image_check->>'prediction', confidence_value,
    p_image_check->>'model_version', p_image_check->>'image_sha256',
    p_image_check->>'declared_screen_condition',
    p_image_check->>'confirmed_screen_condition',
    p_image_check->>'consistency_status', p_image_check->>'user_decision',
    p_image_check->>'reason'
  );
  return appraisal_value;
end;
$$;

notify pgrst, 'reload schema';
commit;
