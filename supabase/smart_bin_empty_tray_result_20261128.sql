-- Keep the existing uncertain stage and accept a verified empty-tray label.
begin;

create or replace function smart_bin_private.valid_tray_recognition(r jsonb)
returns boolean language sql immutable strict set search_path='' as $$
  select case when jsonb_typeof(r)='object' then
    r ?& array['model_version','label','confidence']
    and (r - array['model_version','label','confidence']) = '{}'::jsonb
    and r->>'model_version' = 'bin_item_v2'
    and r->>'label' in ('computer_mouse','phone_charger','unknown','empty_tray')
    and case when jsonb_typeof(r->'confidence')='number' then
      (r->>'confidence')::numeric between 0 and 1
      and (r->>'label' <> 'empty_tray' or (r->>'confidence')::numeric = 0)
      else false end
  else false end is true;
$$;

commit;
