-- Run AFTER notification_email_20261102.sql and deploying notification-email
-- with --no-verify-jwt (the handler checks its own worker secret/admin JWT).
-- Vault must contain ecocycle_notification_worker_key, matching the Edge secret
-- NOTIFICATION_WORKER_KEY. Never paste that value into application source code.
begin;
create extension if not exists pg_cron;
create extension if not exists pg_net with schema extensions;
create or replace function private.dispatch_notification_emails()
returns void language plpgsql security definer set search_path='' as $$
declare worker_key text;
begin
  if not exists(select 1 from public.notification_email_delivery
    where (delivery_status in ('pending','failed') and attempt_count<5 and next_attempt_at<=now())
       or (delivery_status='sending' and claimed_at<now()-interval '5 minutes')) then return; end if;
  select decrypted_secret into worker_key from vault.decrypted_secrets
    where name='ecocycle_notification_worker_key' limit 1;
  if worker_key is null then raise exception 'Notification worker Vault secret is missing.'; end if;
  perform net.http_post(
    url:='https://knhzluuoldxpvipzdmdr.supabase.co/functions/v1/notification-email',
    headers:=jsonb_build_object('Content-Type','application/json','x-notification-worker-key',worker_key),
    body:='{}'::jsonb,timeout_milliseconds:=110000);
end $$;
revoke all on function private.dispatch_notification_emails() from public,anon,authenticated;
do $$ begin
  if exists(select 1 from cron.job where jobname='ecocycle-business-email') then
    perform cron.unschedule('ecocycle-business-email');
  end if;
end $$;
select cron.schedule('ecocycle-business-email','* * * * *','select private.dispatch_notification_emails()');
commit;
