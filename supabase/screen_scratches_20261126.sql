-- Install after the appraisal image check and on-site price approval migrations.
begin;

create or replace function private.screen_grade_for_scratches(p_declared text)
returns text language sql immutable strict set search_path = '' as $$
  select case p_declared when 'flawless' then 'minor_scratches'
                         when 'cracked' then 'heavy_scratches' else p_declared end;
$$;
revoke all on function private.screen_grade_for_scratches(text) from public, anon, authenticated;

alter table public.appraisal_image_check
  drop constraint if exists appraisal_image_check_prediction_check,
  add constraint appraisal_image_check_prediction_check check
    (prediction in ('cracked','scratches','no_obvious_crack','inconclusive'));

alter table public.inspection_image_check
  drop constraint if exists inspection_image_check_prediction_check,
  add constraint inspection_image_check_prediction_check check
    (prediction in ('cracked','scratches','no_obvious_crack','inconclusive'));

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
  if p_image_check->>'prediction' = 'scratches' and p_screen_condition is distinct from
      private.screen_grade_for_scratches(p_image_check->>'declared_screen_condition') then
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

create or replace function public.collector_submit_inspection_v2(
  p_pickup_task_id uuid, p_condition_answers jsonb, p_battery_health_pct integer,
  p_inspection_report text, p_proposed_price numeric, p_proof_image_url text,
  p_preview_token text, p_price_adjustment_reason text, p_image_check jsonb
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_booking uuid; preview jsonb; confidence_value double precision;
declare declared_screen text; confirmed_screen text; consistency_value text; field_name text;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select t.booking_id into target_booking from public.pickup_task t
  join public.collector c on c.collector_id=t.collector_id
  join public.booking_appointment b on b.booking_id=t.booking_id
  where t.pickup_task_id=p_pickup_task_id and c.user_id=auth.uid()
    and t.task_status='arrived' and b.booking_status='arrived' for update of b,t;
  if target_booking is null then raise exception 'This pickup is no longer ready for inspection. Refresh the task.'; end if;
  preview := public.collector_preview_inspection(p_pickup_task_id,p_condition_answers);
  if p_preview_token is distinct from preview->>'preview_token' then
    raise exception 'The price preview changed. Refresh the suggested price and review the offer.';
  end if;
  if p_inspection_report is null or length(btrim(p_inspection_report)) not between 20 and 2000
    or p_proposed_price is null or p_proposed_price::text in ('NaN','Infinity','-Infinity')
    or p_proposed_price <= 0 or p_proposed_price > 99999999.99
    or p_proposed_price <> round(p_proposed_price,2)
    or (p_battery_health_pct is not null and p_battery_health_pct not between 0 and 100) then
    raise exception 'Enter a valid inspection report and buyback price (up to two decimal places).';
  end if;
  if p_proposed_price <> (preview->>'recommended_price')::numeric and
    length(btrim(coalesce(p_price_adjustment_reason,''))) not between 10 and 1000 then
    raise exception 'Explain why the final offer differs from the suggested price (10-1000 characters).';
  end if;
  if length(coalesce(p_price_adjustment_reason,'')) > 1000 then raise exception 'Adjustment reason is too long.'; end if;
  if coalesce(p_condition_answers->>'data_removal','') not in ('customer_removed','reset_at_facility') then
    raise exception 'Record the personal-data handling choice.';
  end if;
  if p_proof_image_url is null or p_proof_image_url not like
    auth.uid()::text || '/' || p_pickup_task_id::text || '/%.jpg' or
    not exists (select 1 from storage.objects where bucket_id='ecocycle-pickup-proofs' and name=p_proof_image_url) then
    raise exception 'Upload the on-site screen photo first.';
  end if;
  if jsonb_typeof(p_image_check) is distinct from 'object' or octet_length(p_image_check::text)>6000 then
    raise exception 'Complete the on-site photo check.';
  end if;
  foreach field_name in array array['prediction','model_version','image_sha256',
    'declared_screen_condition','confirmed_screen_condition','reason'] loop
    if jsonb_typeof(p_image_check->field_name) is distinct from 'string' then
      raise exception 'Invalid photo-check field: %.',field_name;
    end if;
  end loop;
  declared_screen := p_image_check->>'declared_screen_condition';
  confirmed_screen := p_image_check->>'confirmed_screen_condition';
  if declared_screen not in ('flawless','minor_scratches','heavy_scratches','cracked','not_working')
    or confirmed_screen is distinct from p_condition_answers->>'screen_condition'
    or p_image_check->>'prediction' not in ('cracked','scratches','no_obvious_crack','inconclusive')
    or (p_image_check->>'prediction' = 'scratches' and confirmed_screen is distinct from
        private.screen_grade_for_scratches(declared_screen))
    or length(btrim(p_image_check->>'model_version')) not between 1 and 100
    or p_image_check->>'image_sha256' !~ '^[0-9A-Fa-f]{64}$'
    or length(p_image_check->>'reason') > 500 then
    raise exception 'Photo evidence must match the current screen answer.';
  end if;
  if p_image_check ? 'confidence' and jsonb_typeof(p_image_check->'confidence') <> 'null' then
    if jsonb_typeof(p_image_check->'confidence') is distinct from 'number' or
      (p_image_check->>'confidence')::numeric not between 0 and 1 then
      raise exception 'Photo confidence must be between 0 and 1.';
    end if;
    confidence_value := (p_image_check->>'confidence')::double precision;
  end if;
  consistency_value := case when p_image_check->>'prediction'='inconclusive' then 'inconclusive'
    when confirmed_screen='not_working' then 'not_applicable'
    when p_image_check->>'prediction'='scratches' and confirmed_screen in ('minor_scratches','heavy_scratches') then 'consistent'
    when (confirmed_screen='cracked')=(p_image_check->>'prediction'='cracked') then 'consistent'
    else 'possible_mismatch' end;
  if consistency_value in ('inconclusive','possible_mismatch','not_applicable') and
    length(btrim(coalesce(p_image_check->>'resolution_note',''))) not between 10 and 1000 then
    raise exception 'Record your physical check when the photo is inconclusive or differs (10-1000 characters).';
  end if;
  if length(coalesce(p_image_check->>'resolution_note',''))>1000 then raise exception 'Photo explanation is too long.'; end if;
  insert into public.pickup_inspection(pickup_task_id,booking_id,condition_answers,battery_health_pct,
    inspection_report,proposed_price,proof_image_url,recommended_price,pricing_snapshot,
    calculation_breakdown,price_adjustment_reason)
  values(p_pickup_task_id,target_booking,p_condition_answers,p_battery_health_pct,btrim(p_inspection_report),
    p_proposed_price,p_proof_image_url,(preview->>'recommended_price')::numeric,
    preview->'pricing_snapshot',preview->'calculation_breakdown',nullif(btrim(p_price_adjustment_reason),''));
  insert into public.inspection_image_check(pickup_task_id,photo_path,prediction,confidence,model_version,
    image_sha256,declared_screen_condition,confirmed_screen_condition,consistency_status,resolution_note,reason)
  values(p_pickup_task_id,p_proof_image_url,p_image_check->>'prediction',confidence_value,
    p_image_check->>'model_version',lower(p_image_check->>'image_sha256'),declared_screen,confirmed_screen,
    consistency_value,nullif(btrim(p_image_check->>'resolution_note'),''),p_image_check->>'reason');
  perform private.route_inspection_price(p_pickup_task_id);
end;
$$;

commit;
