-- Run once after profile_setup.sql. Operational cache and shared rate limit;
-- no Project 1 User or Customer attributes are removed or changed.
begin;

create schema if not exists private;

create table if not exists public.reverse_geocode_cache (
  lat_key integer not null,
  lon_key integer not null,
  address text,
  updated_at timestamptz not null default now(),
  primary key (lat_key, lon_key),
  constraint reverse_geocode_cache_address_length
    check (address is null or length(address) <= 255)
);
alter table public.reverse_geocode_cache enable row level security;
revoke all on public.reverse_geocode_cache from public, anon, authenticated;
grant select, insert, update on public.reverse_geocode_cache to service_role;

create table if not exists private.reverse_geocode_throttle (
  singleton boolean primary key default true check (singleton),
  next_allowed_at timestamptz not null
);
revoke all on private.reverse_geocode_throttle from public, anon, authenticated;

create or replace function public.claim_reverse_geocode_slot()
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'Server only.';
  end if;
  insert into private.reverse_geocode_throttle(singleton, next_allowed_at)
    values (true, clock_timestamp() + interval '1100 milliseconds')
    on conflict (singleton) do update
      set next_allowed_at = clock_timestamp() + interval '1100 milliseconds'
      where private.reverse_geocode_throttle.next_allowed_at <= clock_timestamp();
  return found;
end;
$$;
revoke execute on function public.claim_reverse_geocode_slot()
  from public, anon, authenticated;
grant execute on function public.claim_reverse_geocode_slot() to service_role;

notify pgrst, 'reload schema';
commit;
