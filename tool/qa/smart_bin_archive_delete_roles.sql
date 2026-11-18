-- Wrap in BEGIN; SET TRANSACTION READ ONLY; ... ROLLBACK before hosted use.
-- CLI --read-only's parser excludes DO blocks; the SQL transaction enforces it.
-- Never calls live archive/delete mutations.
-- Account identities stay in transaction-local settings and are not returned.
select set_config('ecocycle.archive.context',jsonb_build_object(
  'root_role',current_user,
  'admin',(select id from public.profiles where role::text='admin' and status='active' and deleted_at is null order by id limit 1),
  'customer',(select id from public.profiles where role::text='customer' and status='active' and deleted_at is null order by id limit 1),
  'collector',(select id from public.profiles where role::text='collector' and status='active' and deleted_at is null order by id limit 1),
  'inactive',(select id from public.profiles where status<>'active' or deleted_at is not null order by id limit 1)
)::text,true) is not null as context_ready;

do $check$
declare ctx jsonb:=current_setting('ecocycle.archive.context')::jsonb;
  identity_kind text; role_name text; uid text; result jsonb; checks jsonb:='{}';
begin
  if ctx->>'admin' is null then raise exception 'No active admin identity available for read-only verification.'; end if;
  foreach identity_kind in array array['admin','customer','collector','inactive','missing','anonymous','service_role'] loop
    perform set_config('role',ctx->>'root_role',true);
    role_name:=case identity_kind when 'anonymous' then 'anon' when 'service_role' then 'service_role' else 'authenticated' end;
    uid:=coalesce(ctx->>identity_kind,'');
    perform set_config('request.jwt.claim.sub',uid,true);
    perform set_config('request.jwt.claim.role',role_name,true);
    perform set_config('role',role_name,true);
    begin
      result:=public.admin_list_smart_bins('','all',0);
      if identity_kind<>'admin' then raise exception 'Unexpected archive-list access for %',identity_kind; end if;
      if jsonb_typeof(result)<>'array' or jsonb_array_length(result)>26
        or exists(select 1 from jsonb_array_elements(result) r
          where jsonb_typeof(r->'can_delete') is distinct from 'boolean'
            or (r->>'archived_at' is not null and r->'can_delete'<>'false'::jsonb)) then
        raise exception 'Invalid All-bin response';
      end if;
      checks:=checks||jsonb_build_object('admin_list',true,'all_bin_count',jsonb_array_length(result));
      result:=public.admin_list_smart_bins('','archived',0);
      if jsonb_typeof(result)<>'array' or exists(select 1 from jsonb_array_elements(result) r
        where r->>'archived_at' is null or r->'can_delete'<>'false'::jsonb) then
        raise exception 'Invalid archived-bin response';
      end if;
      checks:=checks||jsonb_build_object('admin_archive_view',true,'archived_bin_count',jsonb_array_length(result));
    exception when insufficient_privilege then
      if identity_kind='admin' then raise; end if;
      checks:=checks||jsonb_build_object(identity_kind||'_denied',true);
    end;
  end loop;
  perform set_config('role',ctx->>'root_role',true);
  perform set_config('ecocycle.archive.checks',checks::text,true);
end $check$;
select jsonb_build_object(
  'enforced_read_only',current_setting('transaction_read_only'),
  'identities_present',jsonb_build_object(
    'admin',current_setting('ecocycle.archive.context')::jsonb->>'admin' is not null,
    'customer',current_setting('ecocycle.archive.context')::jsonb->>'customer' is not null,
    'collector',current_setting('ecocycle.archive.context')::jsonb->>'collector' is not null,
    'inactive',current_setting('ecocycle.archive.context')::jsonb->>'inactive' is not null),
  'checks',current_setting('ecocycle.archive.checks')::jsonb,
  'all_passed',current_setting('transaction_read_only')='on'
    and current_setting('ecocycle.archive.checks')::jsonb @>
      '{"admin_list":true,"admin_archive_view":true,"customer_denied":true,"collector_denied":true,"inactive_denied":true,"missing_denied":true,"anonymous_denied":true,"service_role_denied":true}'::jsonb
) as archive_delete_roles;
