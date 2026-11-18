-- LOCAL ONLY: owner approval is required before applying to shared Supabase.
-- Read-only connection projection; no tables, columns, devices or bin data change.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';

create or replace function public.admin_smart_bin_connections(p_bin_codes text[])
returns jsonb
language plpgsql stable security definer set search_path=''
as $$
declare checked_at timestamptz := statement_timestamp();
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501';
  end if;
  if p_bin_codes is null or cardinality(p_bin_codes) not between 1 and 25
    or array_ndims(p_bin_codes) is distinct from 1
    or exists(select 1 from unnest(p_bin_codes) code
      where code is null or code !~ '^[A-Z0-9][A-Z0-9_-]{0,49}$') then
    raise exception 'Provide between 1 and 25 valid bin codes.' using errcode='22023';
  end if;
  return jsonb_build_object(
    'server_time',checked_at,
    'connections',coalesce((
      select jsonb_agg(jsonb_build_object(
        'bin_code',b.bin_code,
        'connected_until',(
          select max(d.last_seen_at) + interval '90 seconds'
          from smart_bin_private.device d
          where d.bin_code=b.bin_code and d.revoked_at is null
            and d.last_seen_at > checked_at - interval '90 seconds'
            and d.last_seen_at <= checked_at
        )
      ) order by b.bin_code)
      from public.smart_bin b where b.bin_code=any(p_bin_codes)
    ),'[]'::jsonb)
  );
end $$;

revoke all on function public.admin_smart_bin_connections(text[]) from public,anon,authenticated,service_role;
grant execute on function public.admin_smart_bin_connections(text[]) to authenticated;
comment on function public.admin_smart_bin_connections(text[]) is
  'Admin-only read projection of recent authenticated device contact; returns no device identifiers or credentials.';
notify pgrst,'reload schema';
commit;
