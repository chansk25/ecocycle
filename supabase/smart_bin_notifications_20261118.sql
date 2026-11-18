-- Review locally; separate owner approval is required before live installation.
-- In-app events only. No business records, balances or hardware guards are changed.
begin;
set local lock_timeout='10s';
set local statement_timeout='60s';
do $$
declare definition text; allowed text[]; constraint_name text; table_name text;
begin
  if to_regclass('smart_bin_private.device') is null
    or to_regclass('public.reward_offer') is null
    or to_regclass('public.notification_email_delivery') is null
    or to_regprocedure('public.admin_save_reward_offer(jsonb,uuid,jsonb)') is null
    or exists(select 1 from public.notification_setting where left(event_key,3) in ('sb_','rw_'))
    or to_regnamespace('smart_bin_notification_private') is not null then
    raise exception 'Unexpected notification prerequisites. Review before installing.';
  end if;
  foreach constraint_name in array array['notification_category_check','notification_setting_category_check','notification_related_type_check'] loop
    table_name:=case when constraint_name='notification_setting_category_check' then 'notification_setting' else 'notification' end;
    select pg_get_constraintdef(c.oid) into definition from pg_constraint c where c.conrelid=('public.'||table_name)::regclass and c.conname=constraint_name;
    select array_agg(m[1] order by m[1]) into allowed from regexp_matches(definition,'''([^'']*)''','g') m;
    if allowed is distinct from (case when constraint_name='notification_related_type_check' then array['announcement','booking','order']
      else array['announcement','collection','market','reward'] end) then
      raise exception 'Unexpected notification constraint %. Review existing values before extending.',constraint_name;
    end if;
  end loop;
  if not exists(select 1 from pg_trigger where tgrelid='public.notification'::regclass and tgname='queue_notification_email'
    and tgfoid='private.queue_notification_email()'::regprocedure and tgqual is null and tgenabled='O' and tgtype=5) then
    raise exception 'Unexpected email trigger. Review before adding in-app-only events.';
  end if;
end $$;

alter table public.notification add column related_code text
  check(related_code is null or related_code ~ '^[A-Z0-9][A-Z0-9_-]{0,49}$');
alter table public.notification drop constraint notification_category_check;
alter table public.notification add constraint notification_category_check
  check(category in ('collection','market','reward','announcement','smart_bin'));
alter table public.notification_setting drop constraint notification_setting_category_check;
alter table public.notification_setting add constraint notification_setting_category_check
  check(category in ('collection','market','reward','announcement','smart_bin'));
alter table public.notification drop constraint notification_related_type_check;
alter table public.notification add constraint notification_related_type_check
  check(related_type in ('booking','order','announcement','smart_bin','disposal','qr_session','reward_transaction','reward_voucher'));

create schema smart_bin_notification_private;
revoke all on schema smart_bin_notification_private from public,anon,authenticated,service_role;
create table smart_bin_notification_private.bin_state (
  bin_code varchar primary key references public.smart_bin(bin_code) on delete cascade,
  fill_band smallint not null check(fill_band between 0 and 2),
  connected boolean not null,
  ever_connected boolean not null,
  episode bigint not null default 0 check(episode>=0),
  last_contact_at timestamptz,
  updated_at timestamptz not null default now()
);
create table smart_bin_notification_private.runtime (
  singleton boolean primary key default true check(singleton),
  started_at timestamptz not null default now(),
  last_run_at timestamptz
);
revoke all on all tables in schema smart_bin_notification_private from public,anon,authenticated,service_role;
insert into smart_bin_notification_private.runtime(singleton) values(true);

insert into public.notification_setting(event_key,category,audience,label) values
 ('sb_disposal_accepted','smart_bin','customer','Smart Bin: item accepted'),
 ('sb_disposal_rejected','smart_bin','customer','Smart Bin: item rejected'),
 ('sb_disposal_reviewed','smart_bin','customer','Smart Bin: disposal reviewed'),
 ('sb_deposit_missing','smart_bin','customer','Smart Bin: deposit not detected'),
 ('sb_bin_almost_full','smart_bin','admin','Smart Bin: almost full'),
 ('sb_bin_full','smart_bin','admin','Smart Bin: full'),
 ('sb_bin_space','smart_bin','admin','Smart Bin: space available again'),
 ('sb_bin_connected','smart_bin','admin','Smart Bin: connected or reconnected'),
 ('sb_bin_disconnected','smart_bin','admin','Smart Bin: disconnected'),
 ('sb_pending_disposal','smart_bin','admin','Smart Bin: disposal awaiting a result'),
 ('sb_reward_missing','smart_bin','admin','Smart Bin: accepted disposal without reward credit'),
 ('rw_points_earned','reward','customer','Rewards: points earned'),
 ('rw_points_corrected','reward','customer','Rewards: points corrected'),
 ('rw_tier_changed','reward','customer','Rewards: level changed'),
 ('rw_voucher_redeemed','reward','customer','Vouchers: redemption successful'),
 ('rw_voucher_used','reward','customer','Vouchers: used for an order'),
 ('rw_voucher_restored','reward','customer','Vouchers: restored after refund'),
 ('rw_voucher_cancelled','reward','customer','Vouchers: cancelled'),
 ('rw_voucher_expiring','reward','customer','Vouchers: expire within three days'),
 ('rw_voucher_expired','reward','customer','Vouchers: expired'),
 ('rw_voucher_stock','reward','admin','Vouchers: out of stock')
on conflict(event_key) do nothing;

-- Retain the existing email worker and all its previous events. New events are
-- in-app only and must not silently generate outbound emails.
drop trigger queue_notification_email on public.notification;
create trigger queue_notification_email after insert on public.notification
for each row when (left(new.event_key,3) not in ('sb_','rw_'))
execute function private.queue_notification_email();

create function smart_bin_notification_private.emit(
  p_user uuid,p_event text,p_title text,p_body text,p_type text,p_id uuid,p_code text,p_key text,
  p_subsystem text default 'smart_bin'
) returns void language plpgsql security definer set search_path='' as $$
begin
  insert into public.notification(recipient_id,subsystem,category,event_key,title,body,related_type,related_id,related_code,dedupe_key)
  select p.id,p_subsystem,s.category,p_event,left(p_title,120),left(p_body,600),p_type,p_id,p_code,p_key
  from public.profiles p join public.notification_setting s on s.event_key=p_event and s.enabled
  where p.id=p_user and p.status='active' and p.deleted_at is null and p.role::text=s.audience
  on conflict do nothing;
end $$;

create function smart_bin_notification_private.admins(p_event text,p_title text,p_body text,p_type text,p_id uuid,p_code text,p_key text)
returns void language plpgsql security definer set search_path='' as $$
declare person uuid;
begin
  for person in select id from public.profiles where role='admin' and status='active' and deleted_at is null loop
    perform smart_bin_notification_private.emit(person,p_event,p_title,p_body,p_type,p_id,p_code,p_key);
  end loop;
end $$;

create function smart_bin_notification_private.item_label(p_item text)
returns text language sql immutable set search_path='' as $$
  select case p_item when 'usb_cable' then 'USB cable' when 'phone_charger' then 'Phone charger'
    when 'wired_earphones' then 'Wired earphones' when 'computer_mouse' then 'Computer mouse' else 'Item' end
$$;

create function smart_bin_notification_private.disposal_event()
returns trigger language plpgsql security definer set search_path='' as $$
declare person uuid; place text; prefix text:=case when new.is_demo then 'Demo: ' else '' end;
begin
  if new.disposal_status not in ('accepted','rejected','reviewed') then return null; end if;
  if tg_op='UPDATE' and old.disposal_status=new.disposal_status then return null; end if;
  select user_id into person from public.customer where customer_id=new.customer_id;
  select location_name into place from public.smart_bin where bin_code=new.bin_code;
  perform smart_bin_notification_private.emit(person,'sb_disposal_'||new.disposal_status,
    prefix||case new.disposal_status when 'accepted' then 'Item accepted' when 'reviewed' then 'Disposal reviewed' else 'Item rejected' end,
    prefix||smart_bin_notification_private.item_label(new.item_type)||' at '||coalesce(place,new.bin_code)||
      case when new.disposal_status='accepted' then ' was accepted. View Rewards for any points awarded.'
      when new.disposal_status='reviewed' then ' has been reviewed. Open your disposal activity to see its result.'
      else ' was not accepted. No points were awarded for this disposal.' end,
    'disposal',new.disposal_id,new.bin_code,'disposal:'||new.disposal_id||':'||new.disposal_status);
  return null;
exception when others then raise warning 'Smart Bin disposal notification unavailable.'; return null;
end $$;
create trigger smart_bin_disposal_notification after insert or update of disposal_status on public.disposal_record
for each row execute function smart_bin_notification_private.disposal_event();

create function smart_bin_notification_private.reward_event()
returns trigger language plpgsql security definer set search_path='' as $$
declare person uuid; demo boolean:=false; code text; prefix text; subsystem text;
begin
  if not ((new.transaction_type='earn' and new.points>0) or
    (new.transaction_type='adjust' and new.points<>0 and (new.reverses_transaction_id is not null or new.source_type='admin_adjustment'))) then return null; end if;
  select c.user_id into person from public.reward_account a join public.customer c using(customer_id) where a.reward_account_id=new.reward_account_id;
  if new.source_type='smart_bin_disposal' then
    select d.is_demo,d.bin_code into demo,code from public.disposal_record d where d.disposal_id=new.source_id;
  end if;
  prefix:=case when coalesce(demo,false) then 'Demo: ' else '' end;
  subsystem:=case when new.source_type='smart_bin_disposal' then 'smart_bin' else 'general' end;
  perform smart_bin_notification_private.emit(person,
    case when new.transaction_type='earn' then 'rw_points_earned' else 'rw_points_corrected' end,
    prefix||case when new.transaction_type='earn' then new.points||' points earned' else 'Points corrected' end,
    prefix||case when new.points>0 then new.points||' points were added to your wallet.' else abs(new.points::bigint)||' points were deducted from your wallet.' end,
    'reward_transaction',new.reward_transaction_id,code,'reward:'||new.reward_transaction_id,subsystem);
  return null;
exception when others then raise warning 'Reward notification unavailable.'; return null;
end $$;
create trigger reward_movement_notification after insert on public.reward_transaction
for each row execute function smart_bin_notification_private.reward_event();

create function smart_bin_notification_private.tier_event()
returns trigger language plpgsql security definer set search_path='' as $$
declare person uuid;
begin
  if old.tier_level is not distinct from new.tier_level then return null; end if;
  select user_id into person from public.customer where customer_id=new.customer_id;
  perform smart_bin_notification_private.emit(person,'rw_tier_changed','Reward level updated',
    'Your reward level is now '||initcap(new.tier_level)||'. View Rewards for your progress.',
    'reward_transaction',null,null,'tier:'||new.reward_account_id||':'||new.tier_level||':'||txid_current(),'general');
  return null;
exception when others then raise warning 'Reward level notification unavailable.'; return null;
end $$;
create trigger reward_level_notification after update of tier_level on public.reward_account
for each row execute function smart_bin_notification_private.tier_event();

create function smart_bin_notification_private.voucher_event()
returns trigger language plpgsql security definer set search_path='' as $$
declare person uuid; offer public.reward_offer%rowtype; event text; title text; message text; key text;
begin
  if tg_op='UPDATE' and old.redemption_status=new.redemption_status then return null; end if;
  select c.user_id into person from public.reward_account a join public.customer c using(customer_id) where a.reward_account_id=new.reward_account_id;
  select * into offer from public.reward_offer where offer_id=new.offer_id;
  if tg_op='INSERT' and new.redemption_status='issued' then
    event:='rw_voucher_redeemed'; title:='Voucher redeemed';
    message:=offer.title||' is in your vouchers. '||offer.points_cost||' points were spent. Valid until '||to_char(new.expires_at at time zone 'Asia/Kuala_Lumpur','DD Mon YYYY, HH24:MI')||'.';
    key:='redeemed:'||new.redemption_id;
  elsif new.redemption_status='used' then
    event:='rw_voucher_used'; title:='Voucher used'; message:=offer.title||' was applied to your order.';
    key:='used:'||new.redemption_id||':'||coalesce(new.used_at,now());
  elsif tg_op='UPDATE' and old.redemption_status='used' and new.redemption_status='issued' then
    event:='rw_voucher_restored'; title:='Voucher restored'; message:=offer.title||' was restored after your refund. Its original expiry still applies; points were not refunded.';
    key:='restored:'||new.redemption_id||':'||coalesce(old.used_at,now());
  elsif new.redemption_status='cancelled' then
    event:='rw_voucher_cancelled'; title:='Voucher cancelled'; message:=offer.title||' was cancelled. View your reward history for any points correction.';
    key:='cancelled:'||new.redemption_id;
  elsif new.redemption_status='expired' then
    event:='rw_voucher_expired'; title:='Voucher expired'; message:=offer.title||' has expired and can no longer be used. Points are not refunded on expiry.';
    key:='voucher:'||new.redemption_id||':expired';
  else return null; end if;
  perform smart_bin_notification_private.emit(person,event,title,message,'reward_voucher',new.redemption_id,null,key,'general');
  return null;
exception when others then raise warning 'Voucher notification unavailable.'; return null;
end $$;
create trigger voucher_activity_notification after insert or update of redemption_status on public.reward_redemption
for each row execute function smart_bin_notification_private.voucher_event();

create function smart_bin_notification_private.stock_event()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.is_active and new.deleted_at is null and new.stock_limit is not null
    and old.redeemed_count<new.stock_limit and new.redeemed_count>=new.stock_limit then
    perform smart_bin_notification_private.admins('rw_voucher_stock','Voucher out of stock',new.title||' has reached its redemption limit. Review the voucher catalogue.',
      'reward_voucher',null,null,'stock:'||new.offer_id);
  end if;
  return null;
exception when others then raise warning 'Voucher stock notification unavailable.'; return null;
end $$;
create trigger voucher_stock_notification after update of redeemed_count on public.reward_offer
for each row execute function smart_bin_notification_private.stock_event();

create index sb_notification_pending_disposal on public.disposal_record(disposed_at) where disposal_status='pending';
create index sb_notification_voucher_expiry on public.reward_redemption(expires_at) where redemption_status='issued';

create function smart_bin_notification_private.qr_event()
returns trigger language plpgsql security definer set search_path='' as $$
declare person uuid;
begin
  if new.failure_reason is distinct from 'no_disposal_event' or old.failure_reason is not distinct from new.failure_reason then return null; end if;
  select user_id into person from public.customer where customer_id=new.customer_id;
  perform smart_bin_notification_private.emit(person,'sb_deposit_missing',case when new.is_demo then 'Demo: deposit not detected' else 'Deposit not detected' end,
    'No deposit was recorded for your attempt at '||new.bin_code||'. Check your disposal activity before trying again.',
    'qr_session',new.qr_session_id,new.bin_code,'missing:'||new.qr_session_id);
  return null;
exception when others then raise warning 'Smart Bin QR notification unavailable.'; return null;
end $$;
create trigger smart_bin_qr_notification after update of failure_reason on public.qr_code_session
for each row execute function smart_bin_notification_private.qr_event();

create function smart_bin_notification_private.check_bin(p_code text)
returns void language plpgsql security definer set search_path='' as $$
declare b public.smart_bin%rowtype; prior smart_bin_notification_private.bin_state%rowtype;
  stamp timestamptz:=clock_timestamp(); contact timestamptz; live boolean; band smallint; event text; title text; next_episode bigint;
begin
  select * into b from public.smart_bin where bin_code=p_code;
  if b.bin_code is null then return; end if;
  band:=case when b.fill_level>=90 then 2 when b.fill_level>=70 then 1 else 0 end;
  insert into smart_bin_notification_private.bin_state(bin_code,fill_band,connected,ever_connected,last_contact_at)
    values(p_code,band,false,false,null) on conflict do nothing;
  select * into prior from smart_bin_notification_private.bin_state where bin_code=p_code for update;
  -- Read the source after acquiring the checkpoint lock, so a waiting heartbeat
  -- cannot roll back a newer fill/connection checkpoint with an older snapshot.
  stamp:=clock_timestamp();
  select * into b from public.smart_bin where bin_code=p_code;
  if b.bin_code is null then return; end if;
  select max(last_seen_at) into contact from smart_bin_private.device where bin_code=p_code and revoked_at is null and last_seen_at<=stamp;
  live:=contact is not null and contact>stamp-interval '90 seconds';
  band:=case when b.fill_level>=90 then 2 when b.fill_level>=70 then 1 else 0 end;
  if b.archived_at is not null then
    update smart_bin_notification_private.bin_state set fill_band=band,connected=false,ever_connected=false,last_contact_at=contact,updated_at=stamp where bin_code=p_code;
    return;
  end if;
  next_episode:=prior.episode+1;
  if prior.fill_band<>band then
    event:=case band when 2 then 'sb_bin_full' when 1 then 'sb_bin_almost_full' else 'sb_bin_space' end;
    title:=case band when 2 then 'Smart Bin full' when 1 then 'Smart Bin almost full' else 'Smart Bin has space again' end;
    perform smart_bin_notification_private.admins(event,title,b.location_name||' ('||b.bin_code||') has a fill level of '||b.fill_level||'%.',
      'smart_bin',null,p_code,'bin:'||p_code||':'||next_episode||':fill');
  end if;
  if prior.connected<>live and (live or prior.ever_connected) then
    perform smart_bin_notification_private.admins(case when live then 'sb_bin_connected' else 'sb_bin_disconnected' end,
      case when live then 'Smart Bin connected' else 'Smart Bin disconnected' end,
      b.location_name||' ('||b.bin_code||') '||case when live then 'is connected to its ESP32.' else 'has lost its ESP32 connection. Check the device and network.' end,
      'smart_bin',null,p_code,'bin:'||p_code||':'||next_episode||':connection');
  end if;
  update smart_bin_notification_private.bin_state set fill_band=band,connected=live,ever_connected=prior.ever_connected or live,
    last_contact_at=contact,episode=case when prior.fill_band<>band or prior.connected<>live then next_episode else prior.episode end,updated_at=stamp where bin_code=p_code;
end $$;

-- Silent baseline: installation does not broadcast existing readings or devices.
insert into smart_bin_notification_private.bin_state(bin_code,fill_band,connected,ever_connected,last_contact_at)
select b.bin_code,case when b.fill_level>=90 then 2 when b.fill_level>=70 then 1 else 0 end,
  coalesce(d.contact>now()-interval '90 seconds',false),d.contact is not null,d.contact
from public.smart_bin b left join lateral(select max(last_seen_at) contact from smart_bin_private.device d
  where d.bin_code=b.bin_code and d.revoked_at is null and d.last_seen_at<=now()) d on true;

create function smart_bin_notification_private.bin_event()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  perform smart_bin_notification_private.check_bin(new.bin_code); return null;
exception when others then raise warning 'Smart Bin monitoring notification unavailable.'; return null;
end $$;
create trigger smart_bin_capacity_notification after insert or update of fill_level,archived_at on public.smart_bin
for each row execute function smart_bin_notification_private.bin_event();
create trigger smart_bin_connection_notification after insert or update of last_seen_at,revoked_at on smart_bin_private.device
for each row execute function smart_bin_notification_private.bin_event();

create function smart_bin_notification_private.voucher_reminders(p_user uuid default null)
returns void language plpgsql security definer set search_path='' as $$
declare r record; started timestamptz;
begin
  select started_at into started from smart_bin_notification_private.runtime where singleton;
  for r in select v.*,o.title,c.user_id from public.reward_redemption v join public.reward_offer o using(offer_id)
    join public.reward_account a using(reward_account_id) join public.customer c using(customer_id)
    where v.redemption_status='issued' and v.expires_at<=now()+interval '3 days' and v.expires_at>=started
      and (p_user is null or c.user_id=p_user) loop
    perform smart_bin_notification_private.emit(r.user_id,
      case when r.expires_at>now() then 'rw_voucher_expiring' else 'rw_voucher_expired' end,
      case when r.expires_at>now() then 'Voucher expires soon' else 'Voucher expired' end,
      r.title||case when r.expires_at>now() then ' expires on '||to_char(r.expires_at at time zone 'Asia/Kuala_Lumpur','DD Mon YYYY, HH24:MI')||'. Use it before it expires.'
        else ' has expired and can no longer be used. Points are not refunded on expiry.' end,
      'reward_voucher',r.redemption_id,null,'voucher:'||r.redemption_id||case when r.expires_at>now() then ':expiring' else ':expired' end,'general');
  end loop;
end $$;

create function smart_bin_notification_private.monitor()
returns void language plpgsql security definer set search_path='' as $$
declare r record; started timestamptz;
begin
  if not pg_try_advisory_xact_lock(735040) then return; end if;
  select started_at into started from smart_bin_notification_private.runtime where singleton;
  for r in select bin_code from public.smart_bin where archived_at is null order by bin_code loop
    perform smart_bin_notification_private.check_bin(r.bin_code);
  end loop;
  for r in select d.*,b.location_name from public.disposal_record d join public.smart_bin b using(bin_code)
    where d.disposed_at>=started and d.disposed_at<now()-interval '5 minutes' and d.disposal_status='pending' loop
    perform smart_bin_notification_private.admins('sb_pending_disposal','Disposal needs attention',
      case when r.is_demo then 'Demo: ' else '' end||'A disposal at '||r.location_name||' ('||r.bin_code||') has been waiting more than five minutes for a result.',
      'disposal',r.disposal_id,r.bin_code,'pending:'||r.disposal_id);
  end loop;
  for r in select d.*,b.location_name from public.disposal_record d join public.smart_bin b using(bin_code)
    where d.verified_at>=started and d.verified_at<now()-interval '5 minutes' and d.disposal_status='accepted'
      and not exists(select 1 from public.reward_transaction t where t.source_type='smart_bin_disposal' and t.source_id=d.disposal_id and t.transaction_type='earn')
      and not exists(select 1 from public.reward_rule z where z.source_type='smart_bin_disposal' and z.item_category=d.item_type and z.base_points=0
        and z.effective_from<=d.verified_at and (z.effective_to is null or z.effective_to>d.verified_at)) loop
    perform smart_bin_notification_private.admins('sb_reward_missing','Disposal points need attention',
      case when r.is_demo then 'Demo: ' else '' end||'An accepted disposal at '||r.location_name||' ('||r.bin_code||') has no reward credit. Review its record and reward rule.',
      'disposal',r.disposal_id,r.bin_code,'reward-missing:'||r.disposal_id);
  end loop;
  perform smart_bin_notification_private.voucher_reminders();
  update smart_bin_notification_private.runtime set last_run_at=clock_timestamp() where singleton;
end $$;

create function public.sync_smart_bin_notifications()
returns void language plpgsql security definer set search_path='' as $$
begin
  if public.current_app_role()='admin'::public.app_role then
    perform smart_bin_notification_private.monitor();
  elsif public.current_app_role()='customer'::public.app_role then
    perform smart_bin_notification_private.voucher_reminders(auth.uid());
  else raise exception 'Active customer or administrator required.' using errcode='42501'; end if;
end $$;
revoke all on all functions in schema smart_bin_notification_private from public,anon,authenticated,service_role;
revoke all on function public.sync_smart_bin_notifications() from public,anon,authenticated,service_role;
grant execute on function public.sync_smart_bin_notifications() to authenticated;

-- No extension installation or Edge deployment. If pg_cron is available,
-- existing devices are checked in the background even when the app is closed.
do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    if exists(select 1 from cron.job where jobname='ecocycle-smart-bin-notifications') then
      raise exception 'A Smart Bin notification job already exists. Review before replacing it.';
    end if;
    perform cron.schedule('ecocycle-smart-bin-notifications','* * * * *','select smart_bin_notification_private.monitor()');
  end if;
end $$;
notify pgrst,'reload schema';
commit;
