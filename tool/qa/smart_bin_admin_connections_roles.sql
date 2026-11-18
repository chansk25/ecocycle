-- Read-only role checks. Wrap in BEGIN; SET TRANSACTION READ ONLY; ... ROLLBACK.
-- Account IDs remain in transaction-local settings and are never returned.
select set_config('ecocycle.connection.context',jsonb_build_object(
  'root_role',current_user,
  'admin',(select id from public.profiles where role::text='admin' and status='active' and deleted_at is null order by id limit 1),
  'customer',(select id from public.profiles where role::text='customer' and status='active' and deleted_at is null order by id limit 1),
  'collector',(select id from public.profiles where role::text='collector' and status='active' and deleted_at is null order by id limit 1),
  'inactive',(select id from public.profiles where status<>'active' or deleted_at is not null order by id limit 1),
  'codes',(select coalesce(jsonb_agg(bin_code order by bin_code),'["NO-BIN"]'::jsonb) from (select bin_code from public.smart_bin order by bin_code limit 25) bins)
)::text,true) is not null as context_ready;
select set_config('ecocycle.connection.denials','{}',true) is not null as checks_ready;
select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.connection.context')::jsonb->>'admin',''),true) is not null as identity_set;
select set_config('request.jwt.claim.role','authenticated',true) is not null as claim_set;
select set_config('role','authenticated',true) is not null as role_set;
select set_config('ecocycle.connection.admin_result',public.admin_smart_bin_connections(
  array(select jsonb_array_elements_text(current_setting('ecocycle.connection.context')::jsonb->'codes'))
)::text,true) is not null as admin_read_passed;

select set_config('role',current_setting('ecocycle.connection.context')::jsonb->>'root_role',true) is not null as role_restored;
select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.connection.context')::jsonb->>'customer',''),true) is not null as identity_set;
select set_config('request.jwt.claim.role','authenticated',true) is not null as claim_set;
select set_config('role','authenticated',true) is not null as role_set;
do $check$ begin
  begin
    perform public.admin_smart_bin_connections(array(select jsonb_array_elements_text(current_setting('ecocycle.connection.context')::jsonb->'codes')));
    raise exception 'Connection metadata unexpectedly allowed for customer';
  exception when insufficient_privilege then
    perform set_config('ecocycle.connection.denials',(
      current_setting('ecocycle.connection.denials')::jsonb||jsonb_build_object('customer',true)
    )::text,true);
  end;
end $check$;

select set_config('role',current_setting('ecocycle.connection.context')::jsonb->>'root_role',true) is not null as role_restored;
select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.connection.context')::jsonb->>'collector',''),true) is not null as identity_set;
select set_config('request.jwt.claim.role','authenticated',true) is not null as claim_set;
select set_config('role','authenticated',true) is not null as role_set;
do $check$ begin
  begin
    perform public.admin_smart_bin_connections(array(select jsonb_array_elements_text(current_setting('ecocycle.connection.context')::jsonb->'codes')));
    raise exception 'Connection metadata unexpectedly allowed for collector';
  exception when insufficient_privilege then
    perform set_config('ecocycle.connection.denials',(
      current_setting('ecocycle.connection.denials')::jsonb||jsonb_build_object('collector',true)
    )::text,true);
  end;
end $check$;

select set_config('role',current_setting('ecocycle.connection.context')::jsonb->>'root_role',true) is not null as role_restored;
select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.connection.context')::jsonb->>'inactive',''),true) is not null as identity_set;
select set_config('request.jwt.claim.role','authenticated',true) is not null as claim_set;
select set_config('role','authenticated',true) is not null as role_set;
do $check$ begin
  begin
    perform public.admin_smart_bin_connections(array(select jsonb_array_elements_text(current_setting('ecocycle.connection.context')::jsonb->'codes')));
    raise exception 'Connection metadata unexpectedly allowed for inactive';
  exception when insufficient_privilege then
    perform set_config('ecocycle.connection.denials',(
      current_setting('ecocycle.connection.denials')::jsonb||jsonb_build_object('inactive',true)
    )::text,true);
  end;
end $check$;

select set_config('role',current_setting('ecocycle.connection.context')::jsonb->>'root_role',true) is not null as role_restored;
select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.connection.context')::jsonb->>'missing',''),true) is not null as identity_set;
select set_config('request.jwt.claim.role','authenticated',true) is not null as claim_set;
select set_config('role','authenticated',true) is not null as role_set;
do $check$ begin
  begin
    perform public.admin_smart_bin_connections(array(select jsonb_array_elements_text(current_setting('ecocycle.connection.context')::jsonb->'codes')));
    raise exception 'Connection metadata unexpectedly allowed for missing';
  exception when insufficient_privilege then
    perform set_config('ecocycle.connection.denials',(
      current_setting('ecocycle.connection.denials')::jsonb||jsonb_build_object('missing',true)
    )::text,true);
  end;
end $check$;

select set_config('role',current_setting('ecocycle.connection.context')::jsonb->>'root_role',true) is not null as role_restored;
select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.connection.context')::jsonb->>'anonymous',''),true) is not null as identity_set;
select set_config('request.jwt.claim.role','anon',true) is not null as claim_set;
select set_config('role','anon',true) is not null as role_set;
do $check$ begin
  begin
    perform public.admin_smart_bin_connections(array(select jsonb_array_elements_text(current_setting('ecocycle.connection.context')::jsonb->'codes')));
    raise exception 'Connection metadata unexpectedly allowed for anonymous';
  exception when insufficient_privilege then
    perform set_config('ecocycle.connection.denials',(
      current_setting('ecocycle.connection.denials')::jsonb||jsonb_build_object('anonymous',true)
    )::text,true);
  end;
end $check$;

select set_config('role',current_setting('ecocycle.connection.context')::jsonb->>'root_role',true) is not null as role_restored;
select set_config('request.jwt.claim.sub',coalesce(current_setting('ecocycle.connection.context')::jsonb->>'service_role',''),true) is not null as identity_set;
select set_config('request.jwt.claim.role','service_role',true) is not null as claim_set;
select set_config('role','service_role',true) is not null as role_set;
do $check$ begin
  begin
    perform public.admin_smart_bin_connections(array(select jsonb_array_elements_text(current_setting('ecocycle.connection.context')::jsonb->'codes')));
    raise exception 'Connection metadata unexpectedly allowed for service_role';
  exception when insufficient_privilege then
    perform set_config('ecocycle.connection.denials',(
      current_setting('ecocycle.connection.denials')::jsonb||jsonb_build_object('service_role',true)
    )::text,true);
  end;
end $check$;

select set_config('role',current_setting('ecocycle.connection.context')::jsonb->>'root_role',true) is not null as role_restored;
select jsonb_build_object(
  'enforced_read_only',current_setting('transaction_read_only'),
  'identities_present',jsonb_build_object(
    'admin',current_setting('ecocycle.connection.context')::jsonb->>'admin' is not null,
    'customer',current_setting('ecocycle.connection.context')::jsonb->>'customer' is not null,
    'collector',current_setting('ecocycle.connection.context')::jsonb->>'collector' is not null,
    'inactive',current_setting('ecocycle.connection.context')::jsonb->>'inactive' is not null),
  'admin_result',current_setting('ecocycle.connection.admin_result')::jsonb,
  'denials',current_setting('ecocycle.connection.denials')::jsonb,
  'all_passed',current_setting('ecocycle.connection.context')::jsonb->>'admin' is not null
    and current_setting('ecocycle.connection.denials')::jsonb=
      '{"customer":true,"collector":true,"inactive":true,"missing":true,"anonymous":true,"service_role":true}'::jsonb
) as connection_roles;
