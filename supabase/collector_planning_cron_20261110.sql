-- Run AFTER collector_planning_20261110.sql, as postgres in Supabase SQL Editor.
-- Supabase cron timezone must be UTC (the hosted default).
-- 16:10 UTC = 00:10 Asia/Kuala_Lumpur on the next calendar day.
begin;
create extension if not exists pg_cron with schema pg_catalog;
do $$ begin
  if coalesce(current_setting('cron.timezone',true),'GMT') not in ('GMT','UTC','Etc/UTC') then
    raise exception 'Cron timezone is not UTC. Set the job time for 00:10 Asia/Kuala_Lumpur before enabling it.';
  end if;
end $$;
select cron.schedule('ecocycle-extend-collector-schedules','10 16 * * *',
  'select private.extend_collection_schedules();');
commit;
-- Named job is updated, not duplicated, on rerun. No generated working hours
-- until an administrator saves an active template with auto_extend enabled.
select jobname,schedule,active from cron.job where jobname='ecocycle-extend-collector-schedules';
