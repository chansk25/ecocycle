-- Run after approved installation. No demo switch/account/workspace mutations.
begin;
set transaction read only;
select set_config('ecocycle.demo.context',jsonb_build_object(
  'root_role',current_user,
  'admin',(select id from public.profiles where role::text='admin' and status='active' and deleted_at is null order by id limit 1),
  'customer',(select id from public.profiles where role::text='customer' and status='active' and deleted_at is null order by id limit 1),
  'collector',(select id from public.profiles where role::text='collector' and status='active' and deleted_at is null order by id limit 1),
  'inactive',(select id from public.profiles where status<>'active' or deleted_at is not null order by id limit 1)
)::text,true) is not null as context_ready;
do $check$
declare ctx jsonb:=current_setting('ecocycle.demo.context')::jsonb; kind text; role_name text;
  result jsonb; checks jsonb:='{}';
begin
  if ctx->>'admin' is null or ctx->>'customer' is null then raise exception 'Active admin/customer identities required for read checks.'; end if;
  foreach kind in array array['admin','customer','collector','inactive','missing','anonymous','service_role'] loop
    perform set_config('role',ctx->>'root_role',true);
    role_name:=case kind when 'anonymous' then 'anon' when 'service_role' then 'service_role' else 'authenticated' end;
    perform set_config('request.jwt.claim.sub',coalesce(ctx->>kind,''),true);
    perform set_config('request.jwt.claim.role',role_name,true);
    perform set_config('role',role_name,true);
    begin
      result:=public.get_smart_bin_demo();
      if kind not in ('admin','customer') then raise exception 'Unexpected demo access for %',kind; end if;
      if result ? 'qr_payload' or (result->'state') ? 'qr_hash' then raise exception 'Unexpected secret in demo read'; end if;
      if kind='customer' and (jsonb_array_length(result->'accounts')<>0 or result->'is_admin'<>'false'::jsonb) then
        raise exception 'Unexpected customer admin metadata'; end if;
      checks:=checks||jsonb_build_object(kind||'_read',true);
    exception when insufficient_privilege then
      if kind in ('admin','customer') then raise; end if;
      checks:=checks||jsonb_build_object(kind||'_denied',true);
    end;
    -- These calls must reject before reaching any writes or row locks.
    if kind<>'customer' then
      begin
        perform public.smart_bin_demo_step('reset');
        raise exception 'Unexpected step access for %',kind;
      exception when insufficient_privilege then checks:=checks||jsonb_build_object(kind||'_step_denied',true);
      end;
    end if;
    if kind<>'admin' then
      begin
        perform public.admin_set_smart_bin_demo_access('not-a-real-test-account@example.invalid',true);
        raise exception 'Unexpected admin access for %',kind;
      exception when insufficient_privilege then checks:=checks||jsonb_build_object(kind||'_approval_denied',true);
      end;
    end if;
  end loop;
  perform set_config('role',ctx->>'root_role',true);
  perform set_config('ecocycle.demo.checks',checks::text,true);
end $check$;
select jsonb_build_object('enforced_read_only',current_setting('transaction_read_only'),
  'storage',jsonb_build_object(
    'approved_accounts',(select count(*) from smart_bin_demo_private.access where enabled),
    'access_rows',(select count(*) from smart_bin_demo_private.access),
    'workspaces',(select count(*) from smart_bin_demo_private.workspace),
    'rls_enabled',(select bool_and(relrowsecurity) from pg_class where oid in ('smart_bin_demo_private.access'::regclass,'smart_bin_demo_private.workspace'::regclass)),
    'app_direct_access_denied',(select bool_and(not has_schema_privilege(r.name,'smart_bin_demo_private','USAGE')
      and not has_table_privilege(r.name,'smart_bin_demo_private.access','SELECT,INSERT,UPDATE,DELETE')
      and not has_table_privilege(r.name,'smart_bin_demo_private.workspace','SELECT,INSERT,UPDATE,DELETE'))
      from (values('anon'),('authenticated'),('service_role')) r(name))),
  'checks',current_setting('ecocycle.demo.checks')::jsonb,
  'all_passed',current_setting('transaction_read_only')='on' and
    not exists(select 1 from jsonb_each(current_setting('ecocycle.demo.checks')::jsonb) x where x.value<>'true'::jsonb)
) as connected_demo_roles;
rollback;
