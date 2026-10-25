-- Disposable test database only. Minimal Supabase platform schemas; app SQL
-- is loaded unchanged. This does not emulate GoTrue, Storage HTTP or Realtime.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;
create schema auth;
create schema storage;
create schema extensions;
create table auth.users (
  id uuid primary key default gen_random_uuid(), email text unique,
  phone text, raw_user_meta_data jsonb default '{}',
  raw_app_meta_data jsonb default '{}', encrypted_password text default '',
  email_confirmed_at timestamptz, created_at timestamptz default now(),
  updated_at timestamptz default now(), banned_until timestamptz
);
create table auth.identities (id uuid primary key default gen_random_uuid(), user_id uuid references auth.users(id));
create table auth.sessions (id uuid primary key default gen_random_uuid(), user_id uuid references auth.users(id));
create function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid;
$$;
create function auth.role() returns text language sql stable as $$
  select nullif(current_setting('request.jwt.claim.role', true), '');
$$;
create table storage.buckets (
  id text primary key, name text, public boolean default false,
  file_size_limit bigint, allowed_mime_types text[]
);
create table storage.objects (
  id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets(id),
  name text not null, owner uuid, metadata jsonb default '{}',
  unique(bucket_id, name)
);
alter table storage.objects enable row level security;
create function storage.foldername(text) returns text[] language sql immutable as $$
  select (string_to_array($1, '/'))[1:array_length(string_to_array($1, '/'), 1)-1];
$$;
create function storage.extension(text) returns text language sql immutable as $$
  select reverse(split_part(reverse($1), '.', 1));
$$;
grant usage on schema public, auth, storage to anon, authenticated, service_role;
grant all on all tables in schema public, auth, storage to service_role;
grant select, insert, update, delete on storage.objects to authenticated;
alter default privileges in schema public grant all on tables to service_role;
alter default privileges in schema public grant all on sequences to service_role;
create publication supabase_realtime;
