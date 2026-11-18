-- Correct the competing Phase 1 permissive read policy found during hosted
-- verification. Restrict only Smart Bin directory reads; retain legacy policies.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
alter table public.smart_bin enable row level security;
drop policy if exists sb_directory_active_role on public.smart_bin;
create policy sb_directory_active_role on public.smart_bin as restrictive
  for select to authenticated using(public.current_app_role() in ('admin','customer','collector'));
revoke select on public.smart_bin from public,anon;
grant select on public.smart_bin to authenticated;
notify pgrst,'reload schema';
commit;
