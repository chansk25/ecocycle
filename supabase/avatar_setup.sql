-- Run after auth_setup.sql and profile_setup.sql in the Supabase SQL Editor.
-- Project 1 section 4.2.2 User retains all nine attributes; avatar_path is new.
begin;

alter table public.profiles add column if not exists avatar_path varchar(255);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('ecocycle-avatars', 'ecocycle-avatars', false, 2097152, array['image/png'])
on conflict (id) do nothing;

do $$
begin
  if exists (
    select 1 from storage.buckets
    where id = 'ecocycle-avatars'
      and (public or file_size_limit is distinct from 2097152
        or allowed_mime_types is distinct from array['image/png']::text[])
  ) then
    raise exception 'ecocycle-avatars must be private, PNG-only and limited to 2 MB.';
  end if;
end $$;

drop policy if exists "Customers insert own avatar" on storage.objects;
create policy "Customers insert own avatar" on storage.objects
for insert to authenticated with check (
  bucket_id = 'ecocycle-avatars'
  and (storage.foldername(name))[1] = auth.uid()::text
  and storage.extension(name) = 'png'
  and public.current_app_role() = 'customer'
);

drop policy if exists "Customers read own avatar" on storage.objects;
create policy "Customers read own avatar" on storage.objects
for select to authenticated using (
  bucket_id = 'ecocycle-avatars'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.current_app_role() = 'customer'
);

drop policy if exists "Customers delete own avatar" on storage.objects;
create policy "Customers delete own avatar" on storage.objects
for delete to authenticated using (
  bucket_id = 'ecocycle-avatars'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.current_app_role() = 'customer'
);

create or replace function public.set_customer_avatar_path(new_path text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  account_id uuid := auth.uid();
begin
  if account_id is null then
    raise exception 'Authentication required.';
  end if;
  if new_path is not null and (
    new_path !~ ('^' || account_id::text ||
      '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.]png$')
    or not exists (
      select 1 from storage.objects
      where bucket_id = 'ecocycle-avatars' and name = new_path
    )
  ) then
    raise exception 'Avatar file is unavailable.';
  end if;

  update public.profiles
  set avatar_path = new_path
  where id = account_id and role = 'customer'::public.app_role and status = 'active';
  if not found then
    raise exception 'An active customer account is required.';
  end if;
end;
$$;

revoke execute on function public.set_customer_avatar_path(text) from public, anon;
grant execute on function public.set_customer_avatar_path(text) to authenticated;

notify pgrst, 'reload schema';
commit;
