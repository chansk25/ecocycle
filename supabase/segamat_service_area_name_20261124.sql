-- Rename the existing area in place. Safe to rerun after a dashboard edit.
update public.collection_service_area
set name = 'Segamat town & surroundings', updated_at = now()
where name = 'Segamat town & surroundings (FYP)';
