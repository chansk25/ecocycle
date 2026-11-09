-- Run after appraisal_answers_fix.sql and home_collection_setup.sql, keeping
-- all later security/workflow patches installed. Safe to re-run.
-- Adds advisory, client-reported evidence only; preserves all existing fields.
-- Call the new save RPC only on Continue, never during preview/inference.
begin;

create table if not exists public.appraisal_image_check (
  check_id uuid primary key default gen_random_uuid(),
  appraisal_id uuid not null unique
    references public.price_appraisal(appraisal_id) on delete cascade,
  photo_path text not null,
  prediction text not null check (
    prediction in ('cracked', 'no_obvious_crack', 'inconclusive')),
  confidence double precision check (confidence between 0 and 1),
  model_version text not null check (
    length(model_version) between 1 and 100 and length(btrim(model_version)) > 0),
  image_sha256 text not null check (image_sha256 ~ '^[0-9A-Fa-f]{64}$'),
  declared_screen_condition text not null check (declared_screen_condition in
    ('flawless', 'minor_scratches', 'heavy_scratches', 'cracked', 'not_working')),
  confirmed_screen_condition text not null check (confirmed_screen_condition in
    ('flawless', 'minor_scratches', 'heavy_scratches', 'cracked', 'not_working')),
  consistency_status text not null check (consistency_status in
    ('consistent', 'possible_mismatch', 'inconclusive', 'not_applicable')),
  user_decision text not null check (user_decision in
    ('acknowledged', 'kept_answer', 'changed_answer', 'not_needed')),
  reason text not null check (length(reason) <= 500),
  created_at timestamptz not null default now()
);

comment on table public.appraisal_image_check is
  'Advisory on-device image evidence reported by the client, not server-verified inference. Saved only with an appraisal on Continue; never a pricing input.';
comment on column public.appraisal_image_check.image_sha256 is
  'Client-claimed SHA-256 of the actual uploaded JPEG bytes, not a path or source-image hash. Format checked only; the server does not verify the bytes or model execution.';
comment on column public.appraisal_image_check.photo_path is
  'Private ecocycle-appraisals object path copied from p_image_path after the original appraisal RPC validates it; never accepted from evidence JSON.';
comment on column public.appraisal_image_check.declared_screen_condition is
  'Initial customer answer before the advisory image check.';
comment on column public.appraisal_image_check.confirmed_screen_condition is
  'Final customer answer; must equal the p_screen_condition priced by create_customer_appraisal_v2.';

-- The existing appraisal/item/booking RLS does not expose these joins to
-- Collectors. Resolve only this permission in a private, guarded helper,
-- following the same owner/admin/assigned-Collector relationship as staff jobs.
create or replace function private.can_read_appraisal_image_check(p_appraisal_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and coalesce(case public.current_app_role()
    when 'admin'::public.app_role then true
    when 'customer'::public.app_role then exists (
      select 1 from public.price_appraisal a
      join public.e_waste_item i on i.item_id = a.item_id
      join public.customer c on c.customer_id = i.customer_id
      where a.appraisal_id = p_appraisal_id and c.user_id = auth.uid()
    )
    when 'collector'::public.app_role then exists (
      select 1 from public.price_appraisal a
      join public.booking_appointment b on b.item_id = a.item_id
      join public.pickup_task t on t.booking_id = b.booking_id
      join public.collector c on c.collector_id = t.collector_id
      where a.appraisal_id = p_appraisal_id and c.user_id = auth.uid()
    )
    else false
  end, false);
$$;
revoke execute on function private.can_read_appraisal_image_check(uuid)
  from public, anon, authenticated;
grant execute on function private.can_read_appraisal_image_check(uuid)
  to authenticated;

alter table public.appraisal_image_check enable row level security;
drop policy if exists "Participants read appraisal image checks"
  on public.appraisal_image_check;
create policy "Participants read appraisal image checks"
  on public.appraisal_image_check for select to authenticated
  using (private.can_read_appraisal_image_check(appraisal_id));
revoke all on public.appraisal_image_check from public, anon, authenticated;
grant select on public.appraisal_image_check to authenticated;
-- No INSERT, UPDATE or DELETE client grants/policies. The only client write
-- route creates a new appraisal and evidence together, never attaches later.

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
      ('cracked', 'no_obvious_crack', 'inconclusive') or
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

-- Match the existing API pattern: exposed INVOKER, privileged private body.
create or replace function public.create_customer_appraisal_with_image_check(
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
returns uuid language sql security invoker set search_path = '' as $$
  select private.create_customer_appraisal_with_image_check(
    p_reference_id, p_unlocked, p_screen_condition, p_body_condition,
    p_battery, p_biometric_ok, p_core_functions_ok, p_cameras_ok,
    p_issues, p_image_path, p_image_check
  );
$$;
revoke execute on function private.create_customer_appraisal_with_image_check(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text, jsonb
) from public, anon, authenticated;
grant execute on function private.create_customer_appraisal_with_image_check(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text, jsonb
) to authenticated;
revoke execute on function public.create_customer_appraisal_with_image_check(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text, jsonb
) from public, anon, authenticated;
grant execute on function public.create_customer_appraisal_with_image_check(
  integer, boolean, text, text, text, boolean, boolean, boolean, text[], text, jsonb
) to authenticated;

-- Staff read stored evidence by item without expanding the existing customer,
-- appraisal or booking table policies. Assignment scope matches staff jobs.
create or replace function private.can_read_appraisal_evidence(p_item_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and coalesce(
    public.current_app_role() = 'admin'::public.app_role or (
      public.current_app_role() = 'collector'::public.app_role and exists (
        select 1 from public.booking_appointment b
        join public.pickup_task t on t.booking_id = b.booking_id
        join public.collector c on c.collector_id = t.collector_id
        where b.item_id = p_item_id and c.user_id = auth.uid()
      )
    ), false);
$$;
revoke execute on function private.can_read_appraisal_evidence(uuid)
  from public, anon, authenticated;

create or replace function public.staff_appraisal_evidence(p_item_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  evidence_value jsonb;
begin
  if not private.can_read_appraisal_evidence(p_item_id) then
    raise exception 'An active admin or the assigned collector is required.';
  end if;
  select jsonb_build_object(
    'item_id', i.item_id,
    'appraisal_id', a.appraisal_id,
    'photo_path', coalesce(ic.photo_path, i.image_url),
    'declared_screen_condition', ic.declared_screen_condition,
    'confirmed_screen_condition', coalesce(
      ic.confirmed_screen_condition, a.condition_answers->>'screen_condition'),
    'image_check', to_jsonb(ic)
  ) into evidence_value
  from public.e_waste_item i
  left join lateral (
    select pa.appraisal_id, pa.condition_answers
    from public.price_appraisal pa where pa.item_id = i.item_id
    order by pa.appraised_at desc, pa.appraisal_id desc limit 1
  ) a on true
  left join public.appraisal_image_check ic on ic.appraisal_id = a.appraisal_id
  where i.item_id = p_item_id;
  -- Older appraisals can have a photo/confirmed answer without a check. Do not
  -- invent an initial answer, inference, confidence or model for those rows.
  return evidence_value;
end;
$$;
revoke execute on function public.staff_appraisal_evidence(uuid)
  from public, anon, authenticated;
grant execute on function public.staff_appraisal_evidence(uuid) to authenticated;

create or replace function private.can_read_appraisal_photo(p_photo_path text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.e_waste_item i
    where private.can_read_appraisal_evidence(i.item_id) and (
      i.image_url = p_photo_path or exists (
        select 1 from public.price_appraisal a
        join public.appraisal_image_check ic on ic.appraisal_id = a.appraisal_id
        where a.item_id = i.item_id and ic.photo_path = p_photo_path
      )
    )
  );
$$;
revoke execute on function private.can_read_appraisal_photo(text)
  from public, anon, authenticated;
grant execute on function private.can_read_appraisal_photo(text) to authenticated;

-- Add only a SELECT policy for linked staff photos; the original customer
-- upload/read/delete policies (including their existing admin access) stay as-is.
-- The private bucket still requires authorization to mint a short-lived URL.
drop policy if exists "Staff read linked appraisal photos" on storage.objects;
create policy "Staff read linked appraisal photos" on storage.objects
for select to authenticated using (
  bucket_id = 'ecocycle-appraisals' and private.can_read_appraisal_photo(name)
);

notify pgrst, 'reload schema';
commit;
