-- Wrap in BEGIN; SET TRANSACTION READ ONLY; ... ROLLBACK before hosted use.
-- CLI --read-only's parser excludes DO blocks; the SQL transaction enforces it.
-- Never calls live archive/delete mutations.
-- Account identities stay in transaction-local settings and are not returned.
select set_config('ecocycle.sorting.context',jsonb_build_object(
  'root_role',current_user,
  'admin',(select id from public.profiles where role::text='admin' and status='active' and deleted_at is null order by id limit 1),
  'customer',(select id from public.profiles where role::text='customer' and status='active' and deleted_at is null order by id limit 1),
  'collector',(select id from public.profiles where role::text='collector' and status='active' and deleted_at is null order by id limit 1),
  'inactive',(select id from public.profiles where status<>'active' or deleted_at is not null order by id limit 1)
)::text,true) is not null as context_ready;

do $check$
declare ctx jsonb:=current_setting('ecocycle.sorting.context')::jsonb;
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
      result:=public.admin_list_smart_bins_sorted('','all',0,'fill_desc');
      if identity_kind<>'admin' then raise exception 'Unexpected archive-list access for %',identity_kind; end if;
      if jsonb_typeof(result)<>'array' or jsonb_array_length(result)>26
        or exists(select 1 from jsonb_array_elements(result) r
          where jsonb_typeof(r->'can_delete') is distinct from 'boolean'
            or (r->>'archived_at' is not null and r->'can_delete'<>'false'::jsonb)) then
        raise exception 'Invalid All-bin response';
      end if;
      checks:=checks||jsonb_build_object('admin_list',true,'all_bin_count',jsonb_array_length(result));
      result:=public.admin_list_smart_bins_sorted('','archived',0,'name_asc');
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
  perform set_config('ecocycle.sorting.checks',checks::text,true);
end $check$;
do $ordering$
declare ctx jsonb:=current_setting('ecocycle.sorting.context')::jsonb;
  mode text; rows jsonb; item jsonb; previous jsonb; comparison integer; descending boolean; checked integer:=0;
begin
  perform set_config('request.jwt.claim.sub',ctx->>'admin',true);
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('role','authenticated',true);
  foreach mode in array array['code_asc','code_desc','name_asc','name_desc','fill_asc','fill_desc','updated_desc','updated_asc'] loop
    rows:=public.admin_list_smart_bins_sorted('','all',0,mode);
    previous:=null;descending:=mode like '%_desc';
    for item in select value from jsonb_array_elements(rows) with ordinality e(value,n) order by n loop
      if item ? '_sort_rank' then raise exception 'Internal sort rank was exposed'; end if;
      if previous is not null then
        if mode like 'code_%' then
          comparison:=case when previous->>'bin_code'<item->>'bin_code' then -1 when previous->>'bin_code'>item->>'bin_code' then 1 else 0 end;
        elsif mode like 'name_%' then
          comparison:=case when lower(previous->>'location_name')<lower(item->>'location_name') then -1 when lower(previous->>'location_name')>lower(item->>'location_name') then 1 else 0 end;
        elsif mode like 'fill_%' then
          comparison:=case when (previous->>'fill_level')::numeric<(item->>'fill_level')::numeric then -1 when (previous->>'fill_level')::numeric>(item->>'fill_level')::numeric then 1 else 0 end;
        else
          comparison:=case when (previous->>'last_updated')::timestamptz<(item->>'last_updated')::timestamptz then -1 when (previous->>'last_updated')::timestamptz>(item->>'last_updated')::timestamptz then 1 else 0 end;
        end if;
        if (descending and comparison<0) or (not descending and comparison>0)
          or (comparison=0 and previous->>'bin_code'>item->>'bin_code') then
          raise exception 'Incorrect bin ordering for %',mode;
        end if;
      end if;
      previous:=item;
    end loop;
    checked:=checked+1;
  end loop;
  perform set_config('role',ctx->>'root_role',true);
  perform set_config('ecocycle.sorting.order_checks',jsonb_build_object('sorts_checked',checked,'passed',true)::text,true);
end $ordering$;
select jsonb_build_object(
  'enforced_read_only',current_setting('transaction_read_only'),
  'identities_present',jsonb_build_object(
    'admin',current_setting('ecocycle.sorting.context')::jsonb->>'admin' is not null,
    'customer',current_setting('ecocycle.sorting.context')::jsonb->>'customer' is not null,
    'collector',current_setting('ecocycle.sorting.context')::jsonb->>'collector' is not null,
    'inactive',current_setting('ecocycle.sorting.context')::jsonb->>'inactive' is not null),
  'checks',current_setting('ecocycle.sorting.checks')::jsonb,
  'ordering',current_setting('ecocycle.sorting.order_checks')::jsonb,
  'all_passed',current_setting('transaction_read_only')='on'
    and current_setting('ecocycle.sorting.order_checks')::jsonb @> '{"sorts_checked":8,"passed":true}'::jsonb
    and current_setting('ecocycle.sorting.checks')::jsonb @>
      '{"admin_list":true,"admin_archive_view":true,"customer_denied":true,"collector_denied":true,"inactive_denied":true,"missing_denied":true,"anonymous_denied":true,"service_role_denied":true}'::jsonb
) as sorting_roles;
