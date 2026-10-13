-- Run after auth_setup.sql and profile_setup.sql. Run appraisal_catalog_seed.sql next.
-- Project 1 section 4.2.2: every e_waste_item and price_appraisal attribute is retained.
begin;

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create table if not exists public.appraisal_price_reference (
  reference_id integer primary key,
  category text not null check (category in ('Smartphone', 'Tablet')),
  brand text not null,
  model text not null,
  capacity text not null,
  trade_in_reference_rm numeric(10, 2) not null check (trade_in_reference_rm >= 0),
  source_month date not null,
  source_url text not null,
  active boolean not null default true
);
create index if not exists appraisal_price_reference_lookup_idx
  on public.appraisal_price_reference(category, brand, model, capacity);

create table if not exists public.appraisal_rule_set (
  rule_version integer not null check (rule_version > 0),
  grade char(1) not null check (grade in ('A', 'B', 'C', 'D')),
  factor numeric(4, 2) not null check (factor between 0 and 1),
  active boolean not null default true,
  primary key (rule_version, grade)
);
insert into public.appraisal_rule_set (rule_version, grade, factor)
values (1, 'A', 1.00), (1, 'B', 0.85), (1, 'C', 0.70), (1, 'D', 0.40)
on conflict (rule_version, grade) do nothing;

create table if not exists public.e_waste_item (
  item_id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customer(customer_id),
  category text not null check (category in ('Smartphone', 'Tablet')),
  brand text not null,
  model text not null,
  condition_status text not null,
  image_url text,
  created_at timestamptz not null default now(),
  capacity text not null,
  reference_id integer not null references public.appraisal_price_reference(reference_id)
);
create index if not exists e_waste_item_customer_idx
  on public.e_waste_item(customer_id, created_at desc);

create table if not exists public.price_appraisal (
  appraisal_id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.e_waste_item(item_id),
  estimated_price numeric(10, 2) check (estimated_price >= 0),
  final_price numeric(10, 2) check (final_price >= 0),
  appraisal_status text not null check
    (appraisal_status in ('estimated', 'manual_review', 'confirmed', 'rejected')),
  appraised_at timestamptz not null default now(),
  admin_note text,
  grade char(1) check (grade in ('A', 'B', 'C', 'D')),
  reference_price numeric(10, 2) not null check (reference_price >= 0),
  rule_version integer not null,
  condition_answers jsonb not null,
  calculation_breakdown jsonb not null,
  constraint price_appraisal_estimate_state check (
    (appraisal_status <> 'manual_review' or
      (estimated_price is null and grade is null))
    and (appraisal_status <> 'estimated' or
      (estimated_price is not null and grade is not null))
    and (appraisal_status <> 'confirmed' or final_price is not null)
  )
);
create index if not exists price_appraisal_item_time_idx
  on public.price_appraisal(item_id, appraised_at desc);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('ecocycle-appraisals', 'ecocycle-appraisals', false, 4194304, array['image/jpeg'])
on conflict (id) do nothing;
do $$
begin
  if exists (
    select 1 from storage.buckets where id = 'ecocycle-appraisals'
      and (public or file_size_limit is distinct from 4194304
        or allowed_mime_types is distinct from array['image/jpeg']::text[])
  ) then
    raise exception 'ecocycle-appraisals must be private, JPEG-only and limited to 4 MB.';
  end if;
end $$;

drop policy if exists "Customers upload own appraisal photos" on storage.objects;
create policy "Customers upload own appraisal photos" on storage.objects
for insert to authenticated with check (
  bucket_id = 'ecocycle-appraisals'
  and (storage.foldername(name))[1] = auth.uid()::text
  and storage.extension(name) = 'jpg'
  and public.current_app_role() = 'customer'
);
drop policy if exists "Customers read own appraisal photos" on storage.objects;
create policy "Customers read own appraisal photos" on storage.objects
for select to authenticated using (
  bucket_id = 'ecocycle-appraisals'
  and ((storage.foldername(name))[1] = auth.uid()::text
    or public.current_app_role() = 'admin')
);
drop policy if exists "Customers delete own appraisal photos" on storage.objects;
create policy "Customers delete own appraisal photos" on storage.objects
for delete to authenticated using (
  bucket_id = 'ecocycle-appraisals'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.current_app_role() = 'customer'
);

alter table public.appraisal_price_reference enable row level security;
alter table public.appraisal_rule_set enable row level security;
alter table public.e_waste_item enable row level security;
alter table public.price_appraisal enable row level security;

drop policy if exists "Customers read appraisal catalog" on public.appraisal_price_reference;
create policy "Customers read appraisal catalog" on public.appraisal_price_reference
for select to authenticated using (active and public.current_app_role() = 'customer');
drop policy if exists "Customers read own e-waste items" on public.e_waste_item;
create policy "Customers read own e-waste items" on public.e_waste_item
for select to authenticated using (
  customer_id in (select customer_id from public.customer where user_id = auth.uid())
  or public.current_app_role() = 'admin'
);
drop policy if exists "Customers read own appraisals" on public.price_appraisal;
create policy "Customers read own appraisals" on public.price_appraisal
for select to authenticated using (
  item_id in (
    select i.item_id from public.e_waste_item i
    join public.customer c on c.customer_id = i.customer_id
    where c.user_id = auth.uid()
  ) or public.current_app_role() = 'admin'
);
drop policy if exists "Admins finalize appraisals" on public.price_appraisal;
create policy "Admins finalize appraisals" on public.price_appraisal
for update to authenticated using (public.current_app_role() = 'admin')
with check (public.current_app_role() = 'admin');

revoke all on public.appraisal_price_reference, public.appraisal_rule_set,
  public.e_waste_item, public.price_appraisal from public, anon, authenticated;
grant select on public.appraisal_price_reference, public.e_waste_item,
  public.price_appraisal to authenticated;
grant update(final_price, appraisal_status, admin_note)
  on public.price_appraisal to authenticated;

create or replace function public.appraisal_brands(p_category text)
returns table (brand text) language sql stable security invoker set search_path = '' as $$
  select distinct r.brand from public.appraisal_price_reference r
  where r.category = p_category and r.active
  order by r.brand;
$$;
revoke execute on function public.appraisal_brands(text) from public, anon, authenticated;
grant execute on function public.appraisal_brands(text) to authenticated;

create or replace function private.create_customer_appraisal(
  p_reference_id integer,
  p_cosmetic text,
  p_battery text,
  p_powers_on boolean,
  p_core_functions_ok boolean,
  p_activation_locked boolean,
  p_image_path text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  account_id uuid := auth.uid();
  owner_id uuid;
  reference_row public.appraisal_price_reference%rowtype;
  grade_value char(1);
  factor_value numeric(4, 2);
  version_value integer;
  estimate_value numeric(10, 2);
  state_value text;
  item_value uuid;
  appraisal_value uuid;
begin
  if account_id is null or public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'An active customer account is required.';
  end if;
  select customer_id into owner_id from public.customer
  where user_id = account_id and customer_status = 'active';
  if owner_id is null then
    raise exception 'Customer record is unavailable.';
  end if;
  select * into reference_row from public.appraisal_price_reference
  where reference_id = p_reference_id and active;
  if not found then
    raise exception 'Select an available phone or tablet model.';
  end if;
  if p_cosmetic is null or p_cosmetic not in
      ('like_new', 'light_wear', 'visible_wear', 'heavy_wear', 'cracked')
     or p_battery is null or p_battery not in ('healthy', 'reduced', 'weak')
     or p_powers_on is null or p_core_functions_ok is null
     or p_activation_locked is null then
    raise exception 'Complete the device condition check.';
  end if;
  if p_image_path is not null and (
    p_image_path !~ ('^' || account_id::text ||
      '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.]jpg$')
    or not exists (select 1 from storage.objects
      where bucket_id = 'ecocycle-appraisals' and name = p_image_path)
  ) then
    raise exception 'The device photo is unavailable.';
  end if;

  if not p_powers_on or not p_core_functions_ok or p_activation_locked
     or p_cosmetic = 'cracked' then
    state_value := 'manual_review';
  else
    grade_value := case
      when p_cosmetic = 'heavy_wear' or p_battery = 'weak' then 'D'
      when p_cosmetic = 'visible_wear' or p_battery = 'reduced' then 'C'
      when p_cosmetic = 'light_wear' then 'B'
      else 'A'
    end;
    state_value := 'estimated';
  end if;

  select max(rule_version) into version_value from public.appraisal_rule_set where active;
  if version_value is null then
    raise exception 'Appraisal rules have not been configured.';
  end if;
  if state_value = 'estimated' then
    select factor into factor_value from public.appraisal_rule_set
    where rule_version = version_value and grade = grade_value and active;
    if factor_value is null then
      raise exception 'The active appraisal rule set is incomplete.';
    end if;
    estimate_value := round(reference_row.trade_in_reference_rm * factor_value, 0);
  end if;

  insert into public.e_waste_item
    (customer_id, category, brand, model, condition_status, image_url, capacity, reference_id)
  values
    (owner_id, reference_row.category, reference_row.brand, reference_row.model,
      coalesce(grade_value, 'manual_review'), p_image_path, reference_row.capacity,
      reference_row.reference_id)
  returning item_id into item_value;

  insert into public.price_appraisal
    (item_id, estimated_price, final_price, appraisal_status, admin_note,
      grade, reference_price, rule_version, condition_answers, calculation_breakdown)
  values
    (item_value, estimate_value, null, state_value, null, grade_value,
      reference_row.trade_in_reference_rm, version_value,
      jsonb_build_object('cosmetic', p_cosmetic, 'battery', p_battery,
        'powers_on', p_powers_on, 'core_functions_ok', p_core_functions_ok,
        'activation_locked', p_activation_locked),
      jsonb_build_object('source_reference_id', reference_row.reference_id,
        'source_month', reference_row.source_month, 'source_url', reference_row.source_url,
        'factor', factor_value, 'currency', 'MYR', 'method', 'rule_based_v1'))
  returning appraisal_id into appraisal_value;
  return appraisal_value;
end;
$$;

-- The exposed RPC is INVOKER; the privileged implementation lives outside API schemas.
create or replace function public.create_customer_appraisal(
  p_reference_id integer,
  p_cosmetic text,
  p_battery text,
  p_powers_on boolean,
  p_core_functions_ok boolean,
  p_activation_locked boolean,
  p_image_path text default null
)
returns uuid language sql security invoker set search_path = '' as $$
  select private.create_customer_appraisal(
    p_reference_id, p_cosmetic, p_battery, p_powers_on,
    p_core_functions_ok, p_activation_locked, p_image_path
  );
$$;

revoke execute on function private.create_customer_appraisal(
  integer, text, text, boolean, boolean, boolean, text
) from public, anon, authenticated;
grant execute on function private.create_customer_appraisal(
  integer, text, text, boolean, boolean, boolean, text
) to authenticated;
revoke execute on function public.create_customer_appraisal(
  integer, text, text, boolean, boolean, boolean, text
) from public, anon, authenticated;
grant execute on function public.create_customer_appraisal(
  integer, text, text, boolean, boolean, boolean, text
) to authenticated;

notify pgrst, 'reload schema';
commit;
