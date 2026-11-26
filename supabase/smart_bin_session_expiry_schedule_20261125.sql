-- Schedule the existing expiry routine. Installation itself does not close sessions.
begin;
set local lock_timeout='8s';
set local statement_timeout='30s';

do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is null
    or to_regprocedure('public.expire_smart_bin_sessions()') is null then
    raise exception 'The existing expiry function and database scheduler are required.';
  end if;
  if exists(select 1 from cron.job where jobname='ecocycle-smart-bin-session-expiry'
    or (active and command ilike '%expire_smart_bin_sessions%')) then
    raise exception 'A Smart Bin session expiry schedule already exists.';
  end if;
  perform cron.schedule('ecocycle-smart-bin-session-expiry','* * * * *',
    'select public.expire_smart_bin_sessions()');
end $$;
commit;
