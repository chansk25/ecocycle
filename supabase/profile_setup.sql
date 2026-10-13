-- Run after auth_setup.sql in the Supabase SQL Editor. Safe to repeat.
-- Customer fields follow Project 1 section 4.2.2; pickup coordinates are new.
begin;

create table if not exists public.customer (
  customer_id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references public.profiles(id) on delete cascade,
  default_address varchar(255),
  preferred_contact varchar(50),
  customer_status varchar(50) default 'active',
  created_at timestamptz not null default now()
);

alter table public.customer add column if not exists pickup_lat double precision;
alter table public.customer add column if not exists pickup_lng double precision;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'customer_pickup_coordinates_valid'
      and conrelid = 'public.customer'::regclass
  ) then
    alter table public.customer add constraint customer_pickup_coordinates_valid
    check (
      (pickup_lat is null and pickup_lng is null) or
      (pickup_lat between -90 and 90 and pickup_lng between -180 and 180)
    );
  end if;
end $$;

create or replace function public.ensure_customer_record()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.role = 'customer'::public.app_role then
    insert into public.customer (user_id, default_address, customer_status)
    values (new.id, new.address, new.status)
    on conflict (user_id) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists ensure_customer_record on public.profiles;
create trigger ensure_customer_record
after insert or update of role on public.profiles
for each row execute function public.ensure_customer_record();

insert into public.customer (user_id, default_address, customer_status)
select id, address, status from public.profiles where role = 'customer'
on conflict (user_id) do nothing;

create or replace function public.set_customer_pickup_address(
  new_address text,
  new_lat double precision,
  new_lng double precision,
  new_preferred_contact text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  account_id uuid := auth.uid();
  clean_address text := nullif(trim(new_address), '');
begin
  if account_id is null then
    raise exception 'Authentication required.';
  end if;
  if clean_address is null or char_length(clean_address) > 255 then
    raise exception 'A pickup address of at most 255 characters is required.';
  end if;
  if new_lat is null or new_lng is null or
     new_lat not between -90 and 90 or new_lng not between -180 and 180 then
    raise exception 'Select a valid pickup point on the map.';
  end if;
  if new_preferred_contact is null or
     new_preferred_contact not in ('email', 'phone') then
    raise exception 'Choose email or phone as the preferred contact.';
  end if;
  if not exists (
    select 1 from public.profiles
    where id = account_id and role = 'customer'::public.app_role and status = 'active'
  ) then
    raise exception 'An active customer account is required.';
  end if;

  update public.customer
  set default_address = clean_address,
      pickup_lat = new_lat,
      pickup_lng = new_lng,
      preferred_contact = new_preferred_contact
  where user_id = account_id and customer_status = 'active';
  if not found then
    raise exception 'Customer record is unavailable.';
  end if;
  update public.profiles set address = clean_address where id = account_id;
end;
$$;

alter table public.customer enable row level security;
drop policy if exists "Customers can read own record" on public.customer;
create policy "Customers can read own record" on public.customer
for select to authenticated
using (user_id = auth.uid() and public.current_app_role() = 'customer');

drop policy if exists "Admins can read customer records" on public.customer;
create policy "Admins can read customer records" on public.customer
for select to authenticated
using (public.current_app_role() = 'admin');

revoke all on public.customer from public, anon, authenticated;
grant select on public.customer to authenticated;

-- Address writes go through one transaction so User.address and
-- Customer.default_address cannot diverge from the mobile app.
revoke update(address) on public.profiles from authenticated;
revoke execute on function public.ensure_customer_record() from public, anon, authenticated;
revoke execute on function public.set_customer_pickup_address(text, double precision, double precision, text)
from public, anon;
grant execute on function public.set_customer_pickup_address(text, double precision, double precision, text)
to authenticated;

notify pgrst, 'reload schema';
commit;
