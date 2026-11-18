-- Backend-enforced read-only verification. Does not return account identities.
begin;
set transaction read only;
select set_config('ecocycle.disposals.context',jsonb_build_object(
  'root_role',current_user,
  'admin',(select id from public.profiles where role::text='admin' and status='active' and deleted_at is null order by id limit 1),
  'customer',(select id from public.profiles where role::text='customer' and status='active' and deleted_at is null order by id limit 1),
  'collector',(select id from public.profiles where role::text='collector' and status='active' and deleted_at is null order by id limit 1),
  'inactive',(select id from public.profiles where status<>'active' or deleted_at is not null order by id limit 1)
)::text,true) is not null as context_ready;

do $check$
declare ctx jsonb:=current_setting('ecocycle.disposals.context')::jsonb;
  identity_kind text; role_name text; uid text; result jsonb; mode text;
  checks jsonb:='{}'; sort_count integer:=0; response_count integer;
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
      result:=public.admin_list_smart_bin_disposals();
      if identity_kind<>'admin' then raise exception 'Unexpected disposal access for %',identity_kind; end if;
      if jsonb_typeof(result)<>'array' or jsonb_array_length(result)>26 then
        raise exception 'Invalid disposal response';
      end if;
      response_count:=jsonb_array_length(result);
      checks:=checks||jsonb_build_object('admin_list',true);
    exception when insufficient_privilege then
      if identity_kind='admin' then raise; end if;
      checks:=checks||jsonb_build_object(identity_kind||'_denied',true);
    end;
  end loop;

  perform set_config('role',ctx->>'root_role',true);
  perform set_config('request.jwt.claim.sub',ctx->>'admin',true);
  perform set_config('request.jwt.claim.role','authenticated',true);
  perform set_config('role','authenticated',true);
  foreach mode in array array['recorded_desc','recorded_asc','item_asc','item_desc','points_desc','points_asc'] loop
    result:=public.admin_list_smart_bin_disposals('','all',0,mode,'all');
    if jsonb_typeof(result)<>'array' or jsonb_array_length(result)>26
      or exists(select 1 from jsonb_array_elements(result) r where
        not(r ?& array['disposal_id','customer_id','bin_code','qr_session_id','item_type','disposal_status','disposed_at','recorded_by_device_id','device_event_id','verified_at','customer_name','location_name','awarded_points','reversed_points'])
        or jsonb_typeof(r->'awarded_points') is distinct from 'number'
        or jsonb_typeof(r->'reversed_points') is distinct from 'number'
        or r ? 'sort_rank' or r ? 'secret_hash') then
      raise exception 'Invalid disposal shape for %',mode;
    end if;
    sort_count:=sort_count+1;
  end loop;
  result:=public.admin_list_smart_bin_disposals('','accepted',0,'recorded_desc','7days');
  result:=public.admin_list_smart_bin_disposals('','pending',0,'recorded_asc','30days');
  begin
    perform public.admin_list_smart_bin_disposals('','all',0,'points desc;drop table public.smart_bin','all');
    raise exception 'Unexpected unsafe sort access';
  exception when invalid_parameter_value then
    checks:=checks||jsonb_build_object('invalid_sort_denied',true);
  end;
  begin
    perform 1 from public.reward_transaction limit 1;
    raise exception 'Unexpected direct reward-table access';
  exception when insufficient_privilege then
    checks:=checks||jsonb_build_object('direct_reward_read_denied',true);
  end;
  perform set_config('role',ctx->>'root_role',true);
  perform set_config('ecocycle.disposals.checks',checks::text,true);
  perform set_config('ecocycle.disposals.result',jsonb_build_object('sorts_checked',sort_count,'returned_count',response_count)::text,true);
end $check$;

select jsonb_build_object(
  'enforced_read_only',current_setting('transaction_read_only'),
  'identities_present',jsonb_build_object(
    'admin',current_setting('ecocycle.disposals.context')::jsonb->>'admin' is not null,
    'customer',current_setting('ecocycle.disposals.context')::jsonb->>'customer' is not null,
    'collector',current_setting('ecocycle.disposals.context')::jsonb->>'collector' is not null,
    'inactive',current_setting('ecocycle.disposals.context')::jsonb->>'inactive' is not null),
  'checks',current_setting('ecocycle.disposals.checks')::jsonb,
  'result',current_setting('ecocycle.disposals.result')::jsonb,
  'all_passed',current_setting('transaction_read_only')='on'
    and (current_setting('ecocycle.disposals.result')::jsonb->>'sorts_checked')::integer=6
    and current_setting('ecocycle.disposals.checks')::jsonb @>
      '{"admin_list":true,"customer_denied":true,"collector_denied":true,"inactive_denied":true,"missing_denied":true,"anonymous_denied":true,"service_role_denied":true,"invalid_sort_denied":true,"direct_reward_read_denied":true}'::jsonb
) as disposal_roles;
rollback;
