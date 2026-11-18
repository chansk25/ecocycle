-- Run LAST, after appraisal_image_check.sql, service_flow_setup.sql and the
-- existing security / collection planning updates. Safe to run twice.
-- No original dictionary attributes or historical estimates are replaced.
begin;

alter table public.price_appraisal add column if not exists pricing_snapshot jsonb;
alter table public.pickup_inspection
  add column if not exists recommended_price numeric(10,2),
  add column if not exists pricing_snapshot jsonb,
  add column if not exists calculation_breakdown jsonb,
  add column if not exists price_adjustment_reason text;

create table if not exists public.inspection_image_check (
  check_id uuid primary key default gen_random_uuid(),
  pickup_task_id uuid not null unique references public.pickup_inspection(pickup_task_id),
  photo_path text not null,
  prediction text not null check (prediction in ('cracked','no_obvious_crack','inconclusive')),
  confidence double precision check (confidence >= 0 and confidence <= 1),
  model_version text not null check (length(btrim(model_version)) between 1 and 100),
  image_sha256 text not null check (image_sha256 ~ '^[0-9a-f]{64}$'),
  declared_screen_condition text not null,
  confirmed_screen_condition text not null,
  consistency_status text not null check (consistency_status in
    ('consistent','possible_mismatch','inconclusive','not_applicable')),
  resolution_note text,
  reason text not null,
  created_at timestamptz not null default now()
);
alter table public.inspection_image_check enable row level security;
revoke all on public.inspection_image_check from public, anon, authenticated;
-- Evidence is exposed only by ownership/assignment-checked RPCs below.

create or replace function private.appraisal_rule_snapshot()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_object_agg(condition_key || ':' || answer_key, factor)
  from public.appraisal_condition_rule where rule_version = 2;
$$;

create or replace function private.snapshot_condition_factor(
  p_rules jsonb, p_condition_key text, p_answer_key text
)
returns numeric language plpgsql immutable set search_path = '' as $$
declare value numeric;
begin
  value := (p_rules->>(p_condition_key || ':' || p_answer_key))::numeric;
  if value is null or value not between 0.001 and 1 then
    raise exception 'Missing or invalid pricing factor for % = %.', p_condition_key, p_answer_key;
  end if;
  return value;
end;
$$;

create or replace function private.condition_quote(
  p_answers jsonb, p_reference_price numeric, p_rules jsonb
)
returns table (
  estimated_price numeric(10, 2),
  grade char(1),
  factor numeric(8, 4),
  breakdown jsonb
) language plpgsql stable security definer set search_path = '' as $$
declare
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
  if jsonb_typeof(p_answers) is distinct from 'object' or
    jsonb_typeof(p_answers->'unlocked') is distinct from 'boolean' or
    jsonb_typeof(p_answers->'biometric_ok') is distinct from 'boolean' or
    jsonb_typeof(p_answers->'core_functions_ok') is distinct from 'boolean' or
    jsonb_typeof(p_answers->'cameras_ok') is distinct from 'boolean' or
    jsonb_typeof(p_answers->'issues') is distinct from 'array' then
    raise exception 'Complete every device condition check.';
  end if;
  if coalesce(p_answers->>'screen_condition','') not in
      ('flawless','minor_scratches','heavy_scratches','cracked','not_working') or
    coalesce(p_answers->>'body_condition','') not in
      ('flawless','minor_scratches','heavy_scratches','dented','cracked') or
    coalesce(p_answers->>'battery','') not in ('healthy','reduced','weak') or
    exists(select 1 from jsonb_array_elements(p_answers->'issues') v
      where jsonb_typeof(v) is distinct from 'string' or v #>> '{}' not in
      ('swollen_battery','liquid_damage','no_power','non_genuine_parts','rooted')) then
    raise exception 'Invalid device condition answer.';
  end if;
  if p_reference_price::text in ('NaN','Infinity','-Infinity') then
    raise exception 'Invalid reference price.';
  end if;
  if p_reference_price is null or p_reference_price < 0 or
     jsonb_typeof(p_answers->'issues') is distinct from 'array' then
    raise exception 'The saved device answers or reference price are invalid.';
  end if;

  unlocked_factor := private.snapshot_condition_factor(
    p_rules, 'unlocked', p_answers->>'unlocked');
  screen_factor := private.snapshot_condition_factor(
    p_rules, 'screen_condition', p_answers->>'screen_condition');
  body_factor := private.snapshot_condition_factor(
    p_rules, 'body_condition', p_answers->>'body_condition');
  battery_factor := private.snapshot_condition_factor(
    p_rules, 'battery', p_answers->>'battery');
  biometric_factor := private.snapshot_condition_factor(
    p_rules, 'biometric_ok', p_answers->>'biometric_ok');
  functions_factor := private.snapshot_condition_factor(
    p_rules, 'core_functions_ok', p_answers->>'core_functions_ok');
  cameras_factor := private.snapshot_condition_factor(
    p_rules, 'cameras_ok', p_answers->>'cameras_ok');

  no_power := (p_answers->'issues') ? 'no_power';
  swollen_battery := (p_answers->'issues') ? 'swollen_battery';
  if jsonb_array_length(p_answers->'issues') = 0 then
    issues_factor := private.snapshot_condition_factor(
      p_rules, 'issue', 'none');
  end if;
  for issue_value in
    select distinct selected.value
    from jsonb_array_elements_text(p_answers->'issues') as selected(value)
  loop
    issue_factor := private.snapshot_condition_factor(
      p_rules, 'issue', issue_value);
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


create or replace function private.condition_quote(p_answers jsonb, p_reference_price numeric)
returns table (estimated_price numeric(10,2), grade char(1), factor numeric(8,4), breakdown jsonb)
language sql stable security definer set search_path = '' as $$
  select * from private.condition_quote(p_answers, p_reference_price, private.appraisal_rule_snapshot());
$$;

create or replace function private.create_customer_appraisal_all_estimates(
  p_reference_id integer, p_unlocked boolean, p_screen_condition text,
  p_body_condition text, p_battery text, p_biometric_ok boolean,
  p_core_functions_ok boolean, p_cameras_ok boolean, p_issues text[], p_image_path text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare appraisal_value uuid; item_value uuid; reference_value numeric;
declare answers_value jsonb; quote_value record; rules_value jsonb;
begin
  appraisal_value := private.create_customer_appraisal_v2(
    p_reference_id, p_unlocked, p_screen_condition, p_body_condition,
    p_battery, p_biometric_ok, p_core_functions_ok, p_cameras_ok, p_issues, p_image_path);
  select item_id, reference_price, condition_answers into item_value, reference_value, answers_value
  from public.price_appraisal where appraisal_id = appraisal_value;
  if item_value is null then raise exception 'The saved appraisal could not be found.'; end if;
  rules_value := private.appraisal_rule_snapshot();
  select * into quote_value from private.condition_quote(answers_value, reference_value, rules_value);
  update public.price_appraisal set estimated_price = quote_value.estimated_price,
    grade = quote_value.grade, appraisal_status = 'estimated', rule_version = 2,
    calculation_breakdown = calculation_breakdown || quote_value.breakdown,
    pricing_snapshot = jsonb_build_object('rule_version',2,'method','condition_factors_v2',
      'reference_price',reference_value,'rules',rules_value,'source','original_estimate',
      'captured_at',now())
  where appraisal_id = appraisal_value;
  update public.e_waste_item set condition_status = quote_value.grade where item_id = item_value;
  return appraisal_value;
end;
$$;

create or replace function private.inspection_pricing_source(p_pickup_task_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare source record; snapshot_value jsonb;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select a.*, e.category into source from public.pickup_task t
  join public.collector c on c.collector_id=t.collector_id
  join public.booking_appointment b on b.booking_id=t.booking_id
  join public.e_waste_item e on e.item_id=b.item_id
  join lateral (select pa.* from public.price_appraisal pa where pa.item_id=b.item_id
    order by pa.appraised_at desc, pa.appraisal_id limit 1) a on true
  where t.pickup_task_id=p_pickup_task_id and c.user_id=auth.uid()
    and t.task_status='arrived' and b.booking_status='arrived';
  if not found then raise exception 'An assigned, arrived pickup is required.'; end if;
  if not exists (select 1 from public.pickup_handover where pickup_task_id=p_pickup_task_id
    and verified_at is not null) then
    raise exception 'Verify the customer handover before inspecting the device.';
  end if;
  if source.reference_price is null or source.reference_price <= 0 then
    raise exception 'This legacy device has no usable reference price. Ask an administrator to review it.';
  end if;
  snapshot_value := coalesce(source.pricing_snapshot, jsonb_build_object(
    'rule_version',2,'method','condition_factors_v2','reference_price',source.reference_price,
    'rules',private.appraisal_rule_snapshot(),'source','legacy_current_rules'));
  return jsonb_build_object('appraisal_id',source.appraisal_id,'category',source.category,
    'original_estimate',source.estimated_price,'original_answers',source.condition_answers,
    'pricing_snapshot',snapshot_value);
end;
$$;

create or replace function public.collector_preview_inspection(
  p_pickup_task_id uuid, p_condition_answers jsonb
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare source jsonb; quote_value record; result jsonb;
begin
  source := private.inspection_pricing_source(p_pickup_task_id);
  select * into quote_value from private.condition_quote(p_condition_answers,
    (source->'pricing_snapshot'->>'reference_price')::numeric,
    source->'pricing_snapshot'->'rules');
  result := source || jsonb_build_object('recommended_price',quote_value.estimated_price,
    'grade',quote_value.grade,'calculation_breakdown',quote_value.breakdown,
    'condition_answers',p_condition_answers);
  return result || jsonb_build_object('preview_token',
    md5(p_pickup_task_id::text || result::text));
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
    or p_image_check->>'prediction' not in ('cracked','no_obvious_crack','inconclusive')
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
  update public.pickup_task set task_status='awaiting_customer',proof_image_url=p_proof_image_url
    where pickup_task_id=p_pickup_task_id;
  update public.booking_appointment set booking_status='awaiting_customer' where booking_id=target_booking;
end;
$$;

-- Old clients must not bypass price reconciliation and photo acknowledgement.
create or replace function public.collector_submit_inspection(
  p_pickup_task_id uuid,p_condition_answers jsonb,p_battery_health_pct integer,
  p_inspection_report text,p_proposed_price numeric,p_proof_image_url text
)
returns void language plpgsql security definer set search_path = '' as $$
begin raise exception 'Update EcoCycle to submit an inspection with the suggested price and photo check.'; end;
$$;

create or replace function private.inspection_review_payload(p_booking_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('booking_id',b.booking_id,'booking_status',b.booking_status,
    'device_name',trim(e.brand || ' ' || e.model || ' ' || e.capacity),'item_id',b.item_id,
    'estimated_price',a.estimated_price,'original_answers',a.condition_answers,
    'collector_name',cp.display_name,'condition_answers',i.condition_answers,
    'battery_health_pct',i.battery_health_pct,'inspection_report',i.inspection_report,
    'proposed_price',i.proposed_price,'proof_image_url',i.proof_image_url,
    'offer_status',i.offer_status,'decline_reason',i.decline_reason,
    'inspected_at',i.inspected_at,'responded_at',i.responded_at,
    'process_rating',f.process_rating,'collector_rating',f.collector_rating,'rating_comment',f.comment,
    'recommended_price',i.recommended_price,'pricing_snapshot',i.pricing_snapshot,
    'calculation_breakdown',i.calculation_breakdown,'price_adjustment_reason',i.price_adjustment_reason,
    'image_check',case when ic.check_id is null then null else to_jsonb(ic) end)
  from public.booking_appointment b join public.e_waste_item e on e.item_id=b.item_id
  join public.pickup_inspection i on i.booking_id=b.booking_id
  join public.pickup_task t on t.pickup_task_id=i.pickup_task_id
  join public.collector c on c.collector_id=t.collector_id
  join public.profiles cp on cp.id=c.user_id
  left join lateral(select pa.* from public.price_appraisal pa where pa.item_id=b.item_id
    order by pa.appraised_at desc,pa.appraisal_id limit 1) a on true
  left join public.collection_feedback f on f.booking_id=b.booking_id
  left join public.inspection_image_check ic on ic.pickup_task_id=i.pickup_task_id
  where b.booking_id=p_booking_id;
$$;

create or replace function public.customer_collection_review(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  if not exists(select 1 from public.booking_appointment b join public.customer c on c.customer_id=b.customer_id
    where b.booking_id=p_booking_id and c.user_id=auth.uid()) then return null; end if;
  return private.inspection_review_payload(p_booking_id);
end;
$$;

create or replace function public.staff_inspection_review(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if public.current_app_role()='admin'::public.app_role or
    (public.current_app_role()='collector'::public.app_role and exists(
      select 1 from public.pickup_task t join public.collector c on c.collector_id=t.collector_id
      where t.booking_id=p_booking_id and c.user_id=auth.uid())) then
    return private.inspection_review_payload(p_booking_id);
  end if;
  raise exception 'Only an administrator or the assigned collector can view this inspection.';
end;
$$;

revoke execute on function private.appraisal_rule_snapshot(),
  private.snapshot_condition_factor(jsonb,text,text),private.condition_quote(jsonb,numeric,jsonb),
  private.condition_quote(jsonb,numeric),private.inspection_pricing_source(uuid),
  private.inspection_review_payload(uuid) from public,anon,authenticated;
revoke execute on function public.collector_preview_inspection(uuid,jsonb),
  public.collector_submit_inspection_v2(uuid,jsonb,integer,text,numeric,text,text,text,jsonb),
  public.staff_inspection_review(uuid) from public,anon,authenticated;
grant execute on function public.collector_preview_inspection(uuid,jsonb),
  public.collector_submit_inspection_v2(uuid,jsonb,integer,text,numeric,text,text,text,jsonb),
  public.staff_inspection_review(uuid) to authenticated;

notify pgrst, 'reload schema';
commit;

