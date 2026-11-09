-- Phase 3A read-only inventory. Run with Supabase CLI db query --read-only.
-- Reports aggregate balances and schema metadata, never customer identifiers,
-- profile names/emails, authentication records, credentials or ledger entries.
select jsonb_build_object(
  'audited_at', now(),
  'reward_tables', (
    select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb)
    from (select table_schema, table_name from information_schema.tables
      where table_schema in ('public','private')
        and table_name ~* '(^|_)(reward|rewards|voucher|redemption|campaign|points)($|_)'
      order by table_schema,table_name) t
  ),
  'balances_by_role_and_status', (
    select jsonb_agg(to_jsonb(t)) from (
      select role::text, status, count(*) as profiles,
        count(*) filter (where reward_points <> 0) as nonzero_balances,
        min(reward_points) as minimum_points, max(reward_points) as maximum_points,
        sum(reward_points::bigint) as total_points
      from public.profiles group by role,status order by role,status
    ) t
  ),
  'identity_checks', (select jsonb_build_object(
    'customer_rows', (select count(*) from public.customer),
    'wallet_candidates_non_deleted_customer_profiles', (select count(*)
      from public.profiles p join public.customer c on c.user_id=p.id
      where p.role::text='customer' and p.deleted_at is null),
    'deleted_customer_profiles', (select count(*) from public.profiles
      where role::text='customer' and deleted_at is not null),
    'deleted_profiles_with_nonzero_balance', (select count(*) from public.profiles
      where deleted_at is not null and reward_points <> 0),
    'duplicate_customer_user_groups', (select count(*) from (
      select user_id from public.customer group by user_id having count(*)>1) d),
    'customer_without_profile', (select count(*) from public.customer c
      left join public.profiles p on p.id=c.user_id where p.id is null),
    'customer_profile_not_customer_role', (select count(*) from public.customer c
      join public.profiles p on p.id=c.user_id where p.role::text <> 'customer'),
    'customer_profiles_without_customer_row', (select count(*) from public.profiles p
      where p.role::text='customer' and not exists
        (select 1 from public.customer c where c.user_id=p.id)),
    'nonzero_balances_without_customer_row', (select count(*) from public.profiles p
      where p.reward_points <> 0 and not exists
        (select 1 from public.customer c where c.user_id=p.id)),
    'negative_or_null_balances', (select count(*) from public.profiles
      where reward_points is null or reward_points<0)
  )),
  'customer_roles', (
    select jsonb_agg(to_jsonb(t)) from (
      select p.role::text as profile_role,p.status as profile_status,
        (p.deleted_at is not null) as profile_deleted,c.customer_status,count(*) as rows
      from public.customer c join public.profiles p on p.id=c.user_id
      group by p.role,p.status,(p.deleted_at is not null),c.customer_status
      order by p.role,p.status,(p.deleted_at is not null),c.customer_status
    ) t
  ),
  'profile_customer_constraints', (
    select jsonb_agg(to_jsonb(t)) from (
      select c.conrelid::regclass::text as table_name,c.conname,
        pg_get_constraintdef(c.oid) as definition
      from pg_constraint c where c.conrelid in
        ('public.profiles'::regclass,'public.customer'::regclass)
      order by c.conrelid::regclass::text,c.conname
    ) t
  ),
  'profile_reward_point_privileges', (
    select jsonb_agg(jsonb_build_object('role',r.name,
      'select',has_column_privilege(r.name,'public.profiles','reward_points','SELECT'),
      'insert',has_column_privilege(r.name,'public.profiles','reward_points','INSERT'),
      'update',has_column_privilege(r.name,'public.profiles','reward_points','UPDATE')))
    from (values ('anon'),('authenticated'),('service_role')) r(name)
  ),
  'profile_triggers', (
    select jsonb_agg(to_jsonb(t)) from (
      select tgname,pg_get_triggerdef(oid) as definition
      from pg_trigger where tgrelid='public.profiles'::regclass and not tgisinternal
    ) t
  ),
  'profile_policies', (
    select jsonb_agg(to_jsonb(t)) from (
      select policyname,roles,cmd,qual,with_check from pg_policies
      where schemaname='public' and tablename='profiles'
    ) t
  ),
  'reward_referencing_functions', (
    select coalesce(jsonb_agg(to_jsonb(t)), '[]'::jsonb) from (
      select n.nspname as schema,p.proname as name,
        pg_get_function_identity_arguments(p.oid) as arguments,
        p.prosecdef as security_definer,pg_get_userbyid(p.proowner) as owner,
        has_function_privilege('anon',p.oid,'EXECUTE') as anon_execute,
        has_function_privilege('authenticated',p.oid,'EXECUTE') as authenticated_execute
      from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname in ('public','private') and p.prokind in ('f','p')
        and pg_get_functiondef(p.oid) ~* 'reward_points|reward_account|reward_transaction'
      order by n.nspname,p.proname
    ) t
  )
) as reward_audit;
