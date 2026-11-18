-- Read-only aggregates and public collection-point information only.
-- No customer identities, session tokens, device secrets/hashes or ledger rows.
select jsonb_build_object(
  'checked_at',clock_timestamp(),
  'bins',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
    select b.bin_code,l.location_name,b.status,l.operating_status,b.fill_level,
      b.last_updated,count(*) over() as total_bins,
      (select count(*) from public.qr_code_session s where s.bin_id=b.bin_id
        and ((s.session_status='active' and s.closed_at is null and s.expired_at>clock_timestamp())
          or (s.session_status='used' and s.closed_at is null and s.evidence_deadline>clock_timestamp()))) as open_operations
    from public.smart_bin b join public.bin_location l using(location_id) order by b.bin_code
  ) x),
  'duplicate_addresses',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
    select array_agg(b.bin_code order by b.bin_code) as bin_codes,count(*) as bins
    from public.smart_bin b join public.bin_location l using(location_id)
    group by regexp_replace(lower(btrim(l.address)),'\s+',' ','g') having count(*)>1
  ) x),
  'duplicate_points',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
    select array_agg(b.bin_code order by b.bin_code) as bin_codes,count(*) as bins
    from public.smart_bin b join public.bin_location l using(location_id)
    group by l.latitude,l.longitude having count(*)>1
  ) x),
  'shared_locations',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
    select array_agg(bin_code order by bin_code) as bin_codes,count(*) as bins
    from public.smart_bin group by location_id having count(*)>1
  ) x),
  'unused_locations',(select coalesce(jsonb_agg(location_name order by location_name),'[]'::jsonb)
    from public.bin_location l where not exists(select 1 from public.smart_bin b where b.location_id=l.location_id)),
  'unmatched_bins',(select count(*) from public.smart_bin b left join public.bin_location l using(location_id) where l.location_id is null),
  'invalid_codes',(select coalesce(jsonb_agg(bin_code),'[]'::jsonb) from public.smart_bin
    where bin_code is null or bin_code !~ '^[A-Z0-9][A-Z0-9_-]{0,49}$'),
  'counts',jsonb_build_object(
    'locations',(select count(*) from public.bin_location),
    'qr_sessions',(select count(*) from public.qr_code_session),
    'disposals',(select count(*) from public.disposal_record),
    'devices',(select count(*) from smart_bin_private.device),
    'active_devices',(select count(*) from smart_bin_private.device where revoked_at is null)),
  'fingerprints',jsonb_build_object(
    'bin_rows',(select md5(coalesce(jsonb_agg(to_jsonb(b) order by b.bin_id)::text,'[]')) from public.smart_bin b),
    'location_rows',(select md5(coalesce(jsonb_agg(to_jsonb(l) order by l.location_id)::text,'[]')) from public.bin_location l),
    'wallet_rows',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by r.reward_account_id)::text,'[]')) from public.reward_account r),
    'reward_ledger',(select md5(coalesce(jsonb_agg(to_jsonb(r) order by r.reward_transaction_id)::text,'[]')) from public.reward_transaction r),
    'profile_point_projection',(select md5(coalesce(jsonb_agg(jsonb_build_array(id,reward_points) order by id)::text,'[]')) from public.profiles))
) as data_preflight;
