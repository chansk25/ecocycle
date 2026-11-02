-- Business emails are independent of Supabase Auth SMTP.
-- Run after feedback_security_20261102.sql and marketplace_feedback_20261102.sql.
-- No historical notifications are emailed by this migration.
begin;
create table if not exists public.notification_email_delivery (
  delivery_id uuid primary key default gen_random_uuid(),
  notification_id uuid not null unique references public.notification(notification_id) on delete cascade,
  recipient_id uuid not null references public.profiles(id),
  recipient_email text not null,
  delivery_status text not null default 'pending' check(delivery_status in
    ('pending','sending','sent','failed','delivery_unknown','skipped')),
  attempt_count integer not null default 0 check(attempt_count between 0 and 5),
  next_attempt_at timestamptz not null default now(),
  claimed_at timestamptz,
  claim_token uuid,
  sent_at timestamptz,
  provider_message_id text,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists notification_email_pending_idx
  on public.notification_email_delivery(delivery_status,next_attempt_at);
alter table public.notification_email_delivery enable row level security;
revoke all on public.notification_email_delivery from public,anon,authenticated;
grant select on public.notification_email_delivery to authenticated;
drop policy if exists "Admins inspect email delivery" on public.notification_email_delivery;
create policy "Admins inspect email delivery" on public.notification_email_delivery
  for select to authenticated using(public.current_app_role()='admin'::public.app_role);
grant select,insert,update on public.notification_email_delivery to service_role;

create or replace function private.queue_notification_email()
returns trigger language plpgsql security definer set search_path='' as $$
declare target_email text;
begin
  select u.email into target_email from auth.users u join public.profiles p on p.id=u.id
  where p.id=new.recipient_id and p.status='active' and p.deleted_at is null
    and u.email_confirmed_at is not null
    and (p.role='customer' or (new.event_key='email_test' and p.role='admin'))
    and u.email not like '%@deleted.invalid';
  if target_email is null then return null; end if;
  insert into public.notification_email_delivery(notification_id,recipient_id,recipient_email)
    values(new.notification_id,new.recipient_id,target_email)
    on conflict(notification_id) do nothing;
  return null;
exception when others then
  -- Email infrastructure must never roll back an order/payment/booking.
  raise warning 'Business email queue unavailable.';
  return null;
end $$;
drop trigger if exists queue_notification_email on public.notification;
create trigger queue_notification_email after insert on public.notification
  for each row execute function private.queue_notification_email();

create or replace function public.claim_notification_emails(p_limit integer default 5)
returns table(delivery_id uuid,claim_token uuid,to_email text,subject text,message text,
  event_key text,related_type text,related_id uuid,recipient_id uuid)
language plpgsql security definer set search_path='' as $$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  -- A crash after SMTP acceptance cannot safely be retried automatically.
  update public.notification_email_delivery d set delivery_status='delivery_unknown',
    last_error='Worker stopped before delivery confirmation. Check the sender mailbox before retrying.',
    updated_at=now()
    where d.delivery_status='sending' and d.claimed_at<now()-interval '5 minutes';
  update public.notification_email_delivery d set delivery_status='skipped',
    last_error='Recipient inactive or ineligible, email unverified, or notification disabled.',updated_at=now()
    where d.delivery_status in ('pending','failed') and (
      not exists(select 1 from public.profiles p join auth.users u on u.id=p.id
        where p.id=d.recipient_id and p.status='active' and p.deleted_at is null
          and u.email_confirmed_at is not null and u.email is not null
          and (p.role='customer' or (p.role='admin' and exists(
            select 1 from public.notification n where n.notification_id=d.notification_id
              and n.event_key='email_test')))
          and u.email not like '%@deleted.invalid')
      or exists(select 1 from public.notification n join public.notification_setting s using(event_key)
        where n.notification_id=d.notification_id and not s.enabled));
  return query
  with picked as (
    select d.delivery_id from public.notification_email_delivery d
    where d.delivery_status in ('pending','failed') and d.next_attempt_at<=now()
      and d.attempt_count<5 order by d.created_at,d.delivery_id
    for update skip locked limit greatest(1,least(coalesce(p_limit,5),5))
  ), claimed as (
    update public.notification_email_delivery d set delivery_status='sending',
      attempt_count=d.attempt_count+1,claimed_at=now(),claim_token=gen_random_uuid(),updated_at=now(),
      recipient_email=(select u.email from auth.users u where u.id=d.recipient_id)
    from picked where picked.delivery_id=d.delivery_id
    returning d.*
  ) select d.delivery_id,d.claim_token,d.recipient_email,n.title,n.body,
      n.event_key,n.related_type,n.related_id,d.recipient_id
    from claimed d join public.notification n using(notification_id);
end $$;

create or replace function public.finish_notification_email(
  p_delivery_id uuid,p_claim_token uuid,p_status text,
  p_message_id text default null,p_error text default null
) returns void language plpgsql security definer set search_path='' as $$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  if p_status not in ('sent','failed','delivery_unknown') then raise exception 'Invalid delivery result.'; end if;
  update public.notification_email_delivery d set delivery_status=p_status,
    sent_at=case when p_status='sent' then now() else null end,
    provider_message_id=left(p_message_id,200),last_error=left(p_error,300),updated_at=now(),
    next_attempt_at=now()+least(3600,power(2,d.attempt_count)::integer*60)*interval '1 second'
    where d.delivery_id=p_delivery_id and d.claim_token=p_claim_token and d.delivery_status='sending';
  if not found then raise exception 'Email claim expired or already completed.'; end if;
end $$;

create or replace function public.admin_retry_notification_email(
  p_delivery_id uuid,p_confirm_unknown boolean default false
) returns void language plpgsql security definer set search_path='' as $$
declare current_status text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active admin account required.'; end if;
  select delivery_status into current_status from public.notification_email_delivery where delivery_id=p_delivery_id for update;
  if current_status is null then raise exception 'Email delivery not found.'; end if;
  if current_status='delivery_unknown' and not coalesce(p_confirm_unknown,false) then
    raise exception 'Check the sender mailbox first: delivery may already have succeeded.';
  end if;
  if current_status not in ('failed','delivery_unknown') then raise exception 'Only failed or uncertain deliveries can be retried.'; end if;
  update public.notification_email_delivery set delivery_status='pending',attempt_count=0,
    next_attempt_at=now(),claim_token=null,claimed_at=null,last_error=null,updated_at=now()
    where delivery_id=p_delivery_id;
  perform private.audit('notification.email_retry','email_delivery',p_delivery_id::text,'Administrator requested an email retry.');
end $$;

create or replace function public.owner_queue_email_test()
returns uuid language plpgsql security definer set search_path='' as $$
declare notice uuid;
begin
  if not public.is_owner_admin() then raise exception 'Owner administrator required.'; end if;
  if exists(select 1 from public.notification where recipient_id=auth.uid()
    and event_key='email_test' and created_at>now()-interval '1 minute') then
    raise exception 'Wait one minute before sending another test email.';
  end if;
  insert into public.notification(recipient_id,category,event_key,title,body)
    values(auth.uid(),'announcement','email_test','EcoCycle email delivery test',
      'The EcoCycle business notification service is connected. This message does not change a booking or order.')
    returning notification_id into notice;
  return notice;
end $$;

revoke all on function private.queue_notification_email() from public,anon,authenticated;
revoke all on function public.claim_notification_emails(integer),
  public.finish_notification_email(uuid,uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.claim_notification_emails(integer),
  public.finish_notification_email(uuid,uuid,text,text,text) to service_role;
revoke all on function public.admin_retry_notification_email(uuid,boolean),public.owner_queue_email_test() from public,anon;
grant execute on function public.admin_retry_notification_email(uuid,boolean),public.owner_queue_email_test() to authenticated;
notify pgrst,'reload schema';
commit;
