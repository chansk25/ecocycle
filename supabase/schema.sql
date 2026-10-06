-- EcoCycle Supabase schema
-- Run this file once in Supabase Dashboard > SQL Editor.
-- Do not run this with the Flutter anon/publishable key.

create extension if not exists pgcrypto;

do $$
begin
  create type public.app_role as enum ('customer', 'collector', 'admin');
exception
  when duplicate_object then null;
end $$;

do $$
begin
  create type public.booking_status as enum (
    'pending',
    'confirmed',
    'collector_assigned',
    'in_progress',
    'completed',
    'cancelled',
    'disputed'
  );
exception
  when duplicate_object then null;
end $$;

do $$
begin
  create type public.bin_status as enum (
    'available',
    'almost_full',
    'full',
    'maintenance',
    'offline'
  );
exception
  when duplicate_object then null;
end $$;

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  display_name text not null default 'EcoCycle User',
  role public.app_role not null default 'customer',
  phone text,
  address text,
  reward_points integer not null default 0 check (reward_points >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

drop trigger if exists set_profiles_updated_at on public.profiles;
create trigger set_profiles_updated_at
before update on public.profiles
for each row execute function public.set_updated_at();

create or replace function public.current_app_role()
returns public.app_role
language sql
stable
security definer
set search_path = public
as $$
  select role from public.profiles where id = auth.uid();
$$;

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, email, display_name, role)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data->>'display_name', split_part(new.email, '@', 1), 'EcoCycle User'),
    'customer'::public.app_role
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create or replace function public.prevent_profile_role_escalation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if old.role is distinct from new.role
     and public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Only admins can change profile roles.';
  end if;
  return new;
end;
$$;

drop trigger if exists prevent_profile_role_escalation on public.profiles;
create trigger prevent_profile_role_escalation
before update on public.profiles
for each row execute function public.prevent_profile_role_escalation();

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
after insert on auth.users
for each row execute function public.handle_new_user();

create table if not exists public.bookings (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.profiles(id) on delete cascade,
  collector_id uuid references public.profiles(id) on delete set null,
  booking_no text not null unique,
  item_summary text not null,
  estimated_value numeric(10, 2),
  final_value numeric(10, 2),
  pickup_address text not null,
  pickup_lat double precision,
  pickup_lng double precision,
  pickup_date date not null,
  pickup_time_slot text not null,
  status public.booking_status not null default 'pending',
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists bookings_customer_id_idx on public.bookings(customer_id);
create index if not exists bookings_collector_id_idx on public.bookings(collector_id);
create index if not exists bookings_status_idx on public.bookings(status);
create index if not exists bookings_pickup_date_idx on public.bookings(pickup_date);

drop trigger if exists set_bookings_updated_at on public.bookings;
create trigger set_bookings_updated_at
before update on public.bookings
for each row execute function public.set_updated_at();

create table if not exists public.smart_bins (
  id uuid primary key default gen_random_uuid(),
  bin_code text not null unique,
  name text not null,
  location_name text not null,
  latitude double precision not null,
  longitude double precision not null,
  fill_level integer not null default 0 check (fill_level between 0 and 100),
  status public.bin_status not null default 'available',
  sensor_battery integer not null default 100 check (sensor_battery between 0 and 100),
  last_seen_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists smart_bins_status_idx on public.smart_bins(status);
create index if not exists smart_bins_fill_level_idx on public.smart_bins(fill_level);

drop trigger if exists set_smart_bins_updated_at on public.smart_bins;
create trigger set_smart_bins_updated_at
before update on public.smart_bins
for each row execute function public.set_updated_at();

insert into public.smart_bins (
  bin_code,
  name,
  location_name,
  latitude,
  longitude,
  fill_level,
  status,
  sensor_battery
)
values
  ('BIN-SGM-001', 'Segamat Central', 'Segamat Central', 2.5149, 102.8158, 42, 'available', 96),
  ('BIN-CMP-002', 'Campus Block B', 'Campus Block B', 2.5215, 102.7984, 84, 'almost_full', 88),
  ('BIN-TYS-003', 'Taman Yayasan', 'Taman Yayasan', 2.5037, 102.8287, 18, 'maintenance', 72)
on conflict (bin_code) do update
set
  name = excluded.name,
  location_name = excluded.location_name,
  latitude = excluded.latitude,
  longitude = excluded.longitude,
  fill_level = excluded.fill_level,
  status = excluded.status,
  sensor_battery = excluded.sensor_battery,
  updated_at = now();

alter table public.profiles enable row level security;
alter table public.bookings enable row level security;
alter table public.smart_bins enable row level security;

drop policy if exists "Users can read own profile" on public.profiles;
create policy "Users can read own profile"
on public.profiles for select
to authenticated
using (id = auth.uid());

drop policy if exists "Admins can read profiles" on public.profiles;
create policy "Admins can read profiles"
on public.profiles for select
to authenticated
using (public.current_app_role() = 'admin');

drop policy if exists "Users can update own basic profile" on public.profiles;
create policy "Users can update own basic profile"
on public.profiles for update
to authenticated
using (id = auth.uid())
with check (id = auth.uid());

drop policy if exists "Admins can update profiles" on public.profiles;
create policy "Admins can update profiles"
on public.profiles for update
to authenticated
using (public.current_app_role() = 'admin')
with check (public.current_app_role() = 'admin');

drop policy if exists "Customers can create own bookings" on public.bookings;
create policy "Customers can create own bookings"
on public.bookings for insert
to authenticated
with check (customer_id = auth.uid());

drop policy if exists "Users can read related bookings" on public.bookings;
create policy "Users can read related bookings"
on public.bookings for select
to authenticated
using (
  customer_id = auth.uid()
  or collector_id = auth.uid()
  or public.current_app_role() = 'admin'
);

drop policy if exists "Users can update related bookings" on public.bookings;
create policy "Users can update related bookings"
on public.bookings for update
to authenticated
using (
  customer_id = auth.uid()
  or collector_id = auth.uid()
  or public.current_app_role() = 'admin'
)
with check (
  customer_id = auth.uid()
  or collector_id = auth.uid()
  or public.current_app_role() = 'admin'
);

drop policy if exists "Authenticated users can read smart bins" on public.smart_bins;
create policy "Authenticated users can read smart bins"
on public.smart_bins for select
to authenticated
using (true);

drop policy if exists "Admins can manage smart bins" on public.smart_bins;
create policy "Admins can manage smart bins"
on public.smart_bins for all
to authenticated
using (public.current_app_role() = 'admin')
with check (public.current_app_role() = 'admin');

do $$
begin
  alter publication supabase_realtime add table public.bookings;
exception
  when duplicate_object then null;
end $$;

do $$
begin
  alter publication supabase_realtime add table public.smart_bins;
exception
  when duplicate_object then null;
end $$;
