-- Run in Supabase SQL Editor. Safe to repeat; existing accounts are retained.
-- Auth-only setup: bookings and smart bins can keep their existing schema.
begin;

do $$
begin
  create type public.app_role as enum ('customer', 'collector', 'admin');
exception when duplicate_object then null;
end $$;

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

alter table public.profiles add column if not exists status text not null default 'active';
alter table public.profiles add column if not exists last_login_at timestamptz;

create or replace function public.set_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create or replace function public.current_app_role()
returns public.app_role language sql stable security definer
set search_path = '' as $$
  select role from public.profiles where id = auth.uid() and status = 'active';
$$;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles(id, email, display_name, phone, role)
  values (
    new.id,
    new.email,
    coalesce(nullif(trim(new.raw_user_meta_data->>'display_name'), ''), split_part(new.email, '@', 1), 'EcoCycle User'),
    nullif(trim(new.raw_user_meta_data->>'phone'), ''),
    'customer'::public.app_role
  ) on conflict (id) do nothing;
  return new;
end;
$$;

create or replace function public.prevent_profile_role_escalation()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.id is distinct from old.id then
    raise exception 'Profile identity cannot be changed.';
  end if;
  -- SQL Editor and trusted service-role administration have no auth.uid().
  if auth.uid() is not null
     and public.current_app_role() is distinct from 'admin'::public.app_role
     and (old.role is distinct from new.role
       or old.status is distinct from new.status
       or old.reward_points is distinct from new.reward_points) then
    raise exception 'Account permissions and reward balances require administrator access.';
  end if;
  return new;
end;
$$;

create or replace function public.sync_profile_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.profiles set email = new.email where id = new.id;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute function public.handle_new_user();

drop trigger if exists sync_auth_email on auth.users;
create trigger sync_auth_email after update of email on auth.users
for each row execute function public.sync_profile_email();

drop trigger if exists prevent_profile_role_escalation on public.profiles;
create trigger prevent_profile_role_escalation before update on public.profiles
for each row execute function public.prevent_profile_role_escalation();

drop trigger if exists set_profiles_updated_at on public.profiles;
create trigger set_profiles_updated_at before update on public.profiles
for each row execute function public.set_updated_at();

-- Backfill users created before the profile trigger was installed.
insert into public.profiles(id, email, display_name, phone, role)
select id, email,
  coalesce(nullif(trim(raw_user_meta_data->>'display_name'), ''), split_part(email, '@', 1), 'EcoCycle User'),
  nullif(trim(raw_user_meta_data->>'phone'), ''),
  'customer'::public.app_role
from auth.users
on conflict (id) do nothing;

create table if not exists public.auth_activity (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  event_type text not null check (event_type in ('login', 'logout', 'registration_verified', 'password_reset')),
  created_at timestamptz not null default now()
);
create index if not exists auth_activity_user_time_idx
on public.auth_activity(user_id, created_at desc);

create or replace function public.record_auth_activity(event_name text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  account_id uuid := auth.uid();
begin
  if account_id is null then
    raise exception 'Authentication required.';
  end if;
  if event_name is null or event_name not in ('login', 'logout', 'registration_verified', 'password_reset') then
    raise exception 'Unsupported authentication event.';
  end if;
  if not exists (select 1 from public.profiles where id = account_id and status = 'active') then
    raise exception 'Active account required.';
  end if;
  insert into public.auth_activity(user_id, event_type) values (account_id, event_name);
  if event_name in ('login', 'registration_verified') then
    update public.profiles set last_login_at = now() where id = account_id;
  end if;
end;
$$;

alter table public.profiles enable row level security;
alter table public.auth_activity enable row level security;

drop policy if exists "Users can read own profile" on public.profiles;
create policy "Users can read own profile" on public.profiles for select to authenticated
using (id = auth.uid());

drop policy if exists "Admins can read profiles" on public.profiles;
create policy "Admins can read profiles" on public.profiles for select to authenticated
using (public.current_app_role() = 'admin');

drop policy if exists "Users can update own basic profile" on public.profiles;
create policy "Users can update own basic profile" on public.profiles for update to authenticated
using (id = auth.uid() and status = 'active') with check (id = auth.uid() and status = 'active');

drop policy if exists "Admins can update profiles" on public.profiles;
create policy "Admins can update profiles" on public.profiles for update to authenticated
using (public.current_app_role() = 'admin') with check (public.current_app_role() = 'admin');

drop policy if exists "Read own auth activity" on public.auth_activity;
create policy "Read own auth activity" on public.auth_activity for select to authenticated
using (user_id = auth.uid() or public.current_app_role() = 'admin');

revoke all on public.profiles from anon;
revoke insert, update, delete on public.profiles from authenticated;
grant select on public.profiles to authenticated;
grant update(display_name, phone, address) on public.profiles to authenticated;
revoke all on public.auth_activity from anon, authenticated;
grant select on public.auth_activity to authenticated;

revoke execute on function public.record_auth_activity(text) from public, anon;
grant execute on function public.record_auth_activity(text) to authenticated;
revoke execute on function public.current_app_role() from public, anon;
grant execute on function public.current_app_role() to authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.sync_profile_email() from public, anon, authenticated;
revoke execute on function public.prevent_profile_role_escalation() from public, anon, authenticated;
revoke execute on function public.set_updated_at() from public, anon, authenticated;

notify pgrst, 'reload schema';
commit;
