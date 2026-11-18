-- Read-only post-installation role checks. Never runs a successful mutation.
begin;
set transaction read only;
select set_config('ecocycle.rule.context',jsonb_build_object('root',current_user,
  'admin',(select id from public.profiles where role::text='admin' and status='active' and deleted_at is null order by id limit 1),
  'customer',(select id from public.profiles where role::text='customer' and status='active' and deleted_at is null order by id limit 1),
  'collector',(select id from public.profiles where role::text='collector' and status='active' and deleted_at is null order by id limit 1),
  'inactive',(select id from public.profiles where status<>'active' or deleted_at is not null order by id limit 1)
)::text,true) is not null as context_ready;
do $checks$
declare ctx jsonb:=current_setting('ecocycle.rule.context')::jsonb; kind text; role_name text;
  result jsonb; checks jsonb:='{}';
begin
  if ctx->>'admin' is null then raise exception 'An active admin is required for read checks.'; end if;
  foreach kind in array array['admin','customer','collector','inactive','missing','anonymous','service_role'] loop
    perform set_config('role',ctx->>'root',true);
    role_name:=case kind when 'anonymous' then 'anon' when 'service_role' then 'service_role' else 'authenticated' end;
    perform set_config('request.jwt.claim.sub',coalesce(ctx->>kind,''),true);
    perform set_config('request.jwt.claim.role',role_name,true);
    perform set_config('role',role_name,true);
    begin
      result:=public.admin_list_reward_rules();
      if kind<>'admin' or jsonb_typeof(result)<>'array' then raise exception 'Unexpected rule read access'; end if;
      checks:=checks||jsonb_build_object('admin_read',true);
    exception when insufficient_privilege then
      if kind='admin' then raise; end if;
      checks:=checks||jsonb_build_object(kind||'_read_denied',true);
    end;
    if kind<>'admin' then
      begin
        perform public.admin_save_reward_rule('{}'::jsonb);
        raise exception 'Unexpected rule save access';
      exception when insufficient_privilege then checks:=checks||jsonb_build_object(kind||'_save_denied',true); end;
      begin
        perform public.admin_change_reward_rule_state(null,true,'{}'::jsonb);
        raise exception 'Unexpected rule publication access';
      exception when insufficient_privilege then checks:=checks||jsonb_build_object(kind||'_publish_denied',true); end;
      begin
        perform public.admin_delete_reward_rule(null,'{}'::jsonb);
        raise exception 'Unexpected rule deletion access';
      exception when insufficient_privilege then checks:=checks||jsonb_build_object(kind||'_delete_denied',true); end;
    end if;
  end loop;
  perform set_config('role',ctx->>'root',true);
  perform set_config('ecocycle.rule.checks',checks::text,true);
end $checks$;
select jsonb_build_object('read_only',current_setting('transaction_read_only'),
  'checks',current_setting('ecocycle.rule.checks')::jsonb,
  'all_passed',current_setting('transaction_read_only')='on' and not exists(
    select 1 from jsonb_each(current_setting('ecocycle.rule.checks')::jsonb) c where c.value<>'true'::jsonb)
) as rule_delete_roles;
rollback;
