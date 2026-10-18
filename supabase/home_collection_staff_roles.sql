-- Run after home_collection_setup.sql in the EcoCycle Supabase SQL Editor.
-- Both email/password accounts must already exist in Authentication > Users
-- with confirmed email. This script never creates credentials or passwords.
-- Safe to repeat: it updates only the two exact Auth users below.
begin;

do $$
declare
  admin_user_id uuid;
  collector_user_id uuid;
begin
  select u.id into admin_user_id
  from auth.users u
  where lower(u.email) = 'admin@ecocycle.com'
    and u.email_confirmed_at is not null;
  if admin_user_id is null then
    raise exception 'Create and verify admin@ecocycle.com in Authentication > Users first.';
  end if;

  select u.id into collector_user_id
  from auth.users u
  where lower(u.email) = 'chansoonkit1225@gmail.com'
    and u.email_confirmed_at is not null;
  if collector_user_id is null then
    raise exception 'Create and verify chansoonkit1225@gmail.com in Authentication > Users first.';
  end if;

  if not exists (
    select 1 from public.profiles p
    where p.id = admin_user_id and p.status = 'active'
  ) then
    raise exception 'The admin profile is missing or inactive.';
  end if;
  if not exists (
    select 1 from public.profiles p
    where p.id = collector_user_id and p.status = 'active'
  ) then
    raise exception 'The collector profile is missing or inactive.';
  end if;

  update public.profiles
  set role = 'admin'::public.app_role
  where id = admin_user_id;

  update public.profiles
  set role = 'collector'::public.app_role
  where id = collector_user_id;

  -- The home_collection_setup.sql trigger must create these related rows.
  if not exists (select 1 from public.admin where user_id = admin_user_id)
     or not exists (select 1 from public.collector where user_id = collector_user_id) then
    raise exception 'Staff records are missing. Run home_collection_setup.sql first.';
  end if;
end;
$$;

commit;

select u.email, p.role, p.status, a.admin_id, c.collector_id
from auth.users u
join public.profiles p on p.id = u.id
left join public.admin a on a.user_id = p.id
left join public.collector c on c.user_id = p.id
where lower(u.email) in (
  'admin@ecocycle.com',
  'chansoonkit1225@gmail.com'
)
order by p.email;
