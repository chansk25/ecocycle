-- Run inside BEGIN; SET TRANSACTION READ ONLY; ... ROLLBACK.
-- CLI --read-only cannot SET ROLE; use the admin connection with that SQL guard.
-- Transaction-local role/identity settings exercise RLS without returning IDs.
select set_config('ecocycle.bin_role_context',jsonb_build_object(
  'root_role',current_user,'total',(select count(*) from public.smart_bin),
  'admin',(select id from public.profiles where role::text='admin' and status='active' and deleted_at is null order by id limit 1),
  'customer',(select id from public.profiles where role::text='customer' and status='active' and deleted_at is null order by id limit 1),
  'collector',(select id from public.profiles where role::text='collector' and status='active' and deleted_at is null order by id limit 1),
  'inactive',(select id from public.profiles where status<>'active' or deleted_at is not null order by id limit 1)
)::text,true) is not null as context_ready;
select set_config('ecocycle.bin_role_checks','[]',true) is not null as checks_ready;

select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.bin_role_context')::jsonb->>'admin',''),true) is not null as identity_set,
  set_config('request.jwt.claim.role','authenticated',true) is not null as claim_set,
  set_config('role','authenticated',true) is not null as role_set;
select set_config('ecocycle.bin_role_checks',(
  current_setting('ecocycle.bin_role_checks')::jsonb||jsonb_build_array(jsonb_build_object(
    'case','admin','identity_present',(current_setting('ecocycle.bin_role_context')::jsonb->>'admin') is not null,
    'effective_role',public.current_app_role(),'visible',visible,'expected',case when (current_setting('ecocycle.bin_role_context')::jsonb->>'admin') is not null then (current_setting('ecocycle.bin_role_context')::jsonb->>'total')::bigint else 0 end
  )))::text,true) is not null as check_recorded from (select count(*) as visible from public.smart_bin) counts;

select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.bin_role_context')::jsonb->>'customer',''),true) is not null as identity_set,
  set_config('request.jwt.claim.role','authenticated',true) is not null as claim_set,
  set_config('role','authenticated',true) is not null as role_set;
select set_config('ecocycle.bin_role_checks',(
  current_setting('ecocycle.bin_role_checks')::jsonb||jsonb_build_array(jsonb_build_object(
    'case','customer','identity_present',(current_setting('ecocycle.bin_role_context')::jsonb->>'customer') is not null,
    'effective_role',public.current_app_role(),'visible',visible,'expected',case when (current_setting('ecocycle.bin_role_context')::jsonb->>'customer') is not null then (current_setting('ecocycle.bin_role_context')::jsonb->>'total')::bigint else 0 end
  )))::text,true) is not null as check_recorded from (select count(*) as visible from public.smart_bin) counts;

select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.bin_role_context')::jsonb->>'collector',''),true) is not null as identity_set,
  set_config('request.jwt.claim.role','authenticated',true) is not null as claim_set,
  set_config('role','authenticated',true) is not null as role_set;
select set_config('ecocycle.bin_role_checks',(
  current_setting('ecocycle.bin_role_checks')::jsonb||jsonb_build_array(jsonb_build_object(
    'case','collector','identity_present',(current_setting('ecocycle.bin_role_context')::jsonb->>'collector') is not null,
    'effective_role',public.current_app_role(),'visible',visible,'expected',case when (current_setting('ecocycle.bin_role_context')::jsonb->>'collector') is not null then (current_setting('ecocycle.bin_role_context')::jsonb->>'total')::bigint else 0 end
  )))::text,true) is not null as check_recorded from (select count(*) as visible from public.smart_bin) counts;

select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.bin_role_context')::jsonb->>'inactive',''),true) is not null as identity_set,
  set_config('request.jwt.claim.role','authenticated',true) is not null as claim_set,
  set_config('role','authenticated',true) is not null as role_set;
select set_config('ecocycle.bin_role_checks',(
  current_setting('ecocycle.bin_role_checks')::jsonb||jsonb_build_array(jsonb_build_object(
    'case','inactive','identity_present',(current_setting('ecocycle.bin_role_context')::jsonb->>'inactive') is not null,
    'effective_role',public.current_app_role(),'visible',visible,'expected',0
  )))::text,true) is not null as check_recorded from (select count(*) as visible from public.smart_bin) counts;

select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.bin_role_context')::jsonb->>'missing',''),true) is not null as identity_set,
  set_config('request.jwt.claim.role','authenticated',true) is not null as claim_set,
  set_config('role','authenticated',true) is not null as role_set;
select set_config('ecocycle.bin_role_checks',(
  current_setting('ecocycle.bin_role_checks')::jsonb||jsonb_build_array(jsonb_build_object(
    'case','missing','identity_present',(current_setting('ecocycle.bin_role_context')::jsonb->>'missing') is not null,
    'effective_role',public.current_app_role(),'visible',visible,'expected',0
  )))::text,true) is not null as check_recorded from (select count(*) as visible from public.smart_bin) counts;

select set_config('role',current_setting('ecocycle.bin_role_context')::jsonb->>'root_role',true) is not null as role_restored;
select jsonb_build_object('checks',current_setting('ecocycle.bin_role_checks')::jsonb,
  'all_passed',not exists(select 1 from jsonb_array_elements(current_setting('ecocycle.bin_role_checks')::jsonb) r
    where (r->>'visible')::bigint<>(r->>'expected')::bigint
      or (r->>'identity_present')::boolean and r->>'case' in ('admin','customer','collector')
        and r->>'effective_role' is distinct from r->>'case'
      or r->>'case' in ('inactive','missing') and r->>'effective_role' is not null),
  'persistent_data_changed',false,
  'enforced_read_only',current_setting('transaction_read_only')) as role_verification;
