-- Apply after smart_bin_tray_recognition_20261122.sql.
begin;
set local lock_timeout='8s';

create or replace function smart_bin_private.tray_recognition_stage(declared text, r jsonb)
returns text language sql immutable set search_path='' as $$
  select case
    when declared is null then 'category_missing'
    when r is null or r->>'model_version' <> 'bin_item_v2' or r->>'label' = 'unknown'
      or (r->>'confidence')::numeric < case r->>'label'
        when 'computer_mouse' then 0.80 when 'phone_charger' then 0.80 else 2 end
      then 'item_uncertain'
    when r->>'label' = declared then 'item_matched'
    else 'item_mismatch' end;
$$;

commit;
