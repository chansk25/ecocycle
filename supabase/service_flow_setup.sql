-- Phase 1-2 service flow. Run AFTER precise_tracking_setup.sql, as the LAST
-- file. If an older file is re-run later, run this file again afterwards.
-- Adds: in-app notifications (automatic events, reminders, admin notices and
-- settings), privacy-notice consent, data-wipe consent and certificate,
-- start-on-pickup-date rule, handover code verification, buyback payout,
-- 7-day quote validity and pickup slot capacity.
-- Every Project 1 section 4.2.2 attribute is kept; this file only adds.
-- Re-running is safe.
begin;

create schema if not exists private;

-- 1. Small shared helpers ---------------------------------------------------

create or replace function private.kl_today()
returns date language sql stable set search_path = '' as $$
  select (now() at time zone 'Asia/Kuala_Lumpur')::date;
$$;

-- Display references used by the app: BK-1A2B3C4D, ORD-..., RC-...
create or replace function private.ref_code(p_prefix text, p_id uuid)
returns text language sql immutable set search_path = '' as $$
  select p_prefix || '-' || upper(left(p_id::text, 8));
$$;

create or replace function private.rm(p_amount numeric)
returns text language sql immutable set search_path = '' as $$
  select 'RM ' || to_char(coalesce(p_amount, 0), 'FM999,999,990.00');
$$;

create or replace function private.visit_text(p_date date, p_slot text)
returns text language sql immutable set search_path = '' as $$
  select to_char(p_date, 'FMDD Mon') || ', ' || replace(coalesce(p_slot, ''), '-', ' - ');
$$;

-- The demo switch from precise_tracking_setup.sql also covers a demo start
-- and a demo handover check. Turn it off before real use:
-- update private.app_setting set enabled = false where setting_key = 'demo_arrival';
create or replace function private.demo_enabled()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select enabled from private.app_setting
    where setting_key = 'demo_arrival'), false);
$$;

create or replace function private.booking_people(
  p_booking_id uuid,
  out customer_user uuid, out device text,
  out collector_user uuid, out collector_name text
)
language sql stable security definer set search_path = '' as $$
  select c.user_id, trim(e.brand || ' ' || e.model || ' ' || coalesce(e.capacity, '')),
    col.user_id, cp.display_name
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  join public.e_waste_item e on e.item_id = b.item_id
  left join public.pickup_task t on t.booking_id = b.booking_id
  left join public.collector col on col.collector_id = t.collector_id
  left join public.profiles cp on cp.id = col.user_id
  where b.booking_id = p_booking_id;
$$;

-- 2. Notifications ----------------------------------------------------------

create table if not exists public.notification_setting (
  event_key text primary key,
  category text not null
    check (category in ('collection', 'market', 'reward', 'announcement')),
  audience text not null check (audience in ('customer', 'collector', 'admin')),
  label text not null,
  enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id)
);

insert into public.notification_setting(event_key, category, audience, label) values
  ('booking_received', 'collection', 'customer', 'Pickup request received'),
  ('booking_confirmed', 'collection', 'customer', 'Pickup confirmed'),
  ('booking_declined', 'collection', 'customer', 'Pickup request declined'),
  ('collector_assigned', 'collection', 'customer', 'Collector assigned'),
  ('collector_en_route', 'collection', 'customer', 'Collector on the way'),
  ('collector_arrived', 'collection', 'customer', 'Collector arrived'),
  ('offer_ready', 'collection', 'customer', 'Final offer ready'),
  ('collection_completed', 'collection', 'customer', 'Collection completed'),
  ('visit_report', 'collection', 'customer', 'Visit report needs a response'),
  ('visit_report_closed', 'collection', 'customer', 'Visit report closed'),
  ('payout_paid', 'collection', 'customer', 'Buyback payout sent'),
  ('wipe_certificate', 'collection', 'customer', 'Data wipe certificate issued'),
  ('pickup_reminder', 'collection', 'customer', 'Reminder: pickup tomorrow'),
  ('quote_expiring', 'collection', 'customer', 'Reminder: quote expiring'),
  ('order_paid', 'market', 'customer', 'Payment receipt ready'),
  ('order_shipped', 'market', 'customer', 'Order shipped'),
  ('order_delivered', 'market', 'customer', 'Order delivered'),
  ('task_assigned', 'collection', 'collector', 'New pickup assigned'),
  ('task_reassigned', 'collection', 'collector', 'Pickup moved to another collector'),
  ('task_cancelled', 'collection', 'collector', 'Pickup cancelled'),
  ('offer_accepted', 'collection', 'collector', 'Customer accepted the offer'),
  ('offer_declined', 'collection', 'collector', 'Customer declined the offer'),
  ('collector_reminder', 'collection', 'collector', 'Reminder: pickups tomorrow'),
  ('admin_new_booking', 'collection', 'admin', 'New pickup request'),
  ('admin_booking_changed', 'collection', 'admin', 'Pickup rescheduled'),
  ('admin_booking_cancelled', 'collection', 'admin', 'Pickup cancelled by customer'),
  ('admin_exception', 'collection', 'admin', 'Visit exception to review'),
  ('admin_payout_due', 'collection', 'admin', 'Transfer payout due'),
  ('admin_new_order', 'market', 'admin', 'New marketplace order')
on conflict (event_key) do update set category = excluded.category,
  audience = excluded.audience, label = excluded.label;

create table if not exists public.announcement (
  announcement_id uuid primary key default gen_random_uuid(),
  subsystem text not null
    check (subsystem in ('home_collection', 'smart_bin', 'general')),
  audience text not null
    check (audience in ('everyone', 'customers', 'collectors', 'active_pickups')),
  title text not null check (length(trim(title)) between 3 and 80),
  body text not null check (length(trim(body)) between 5 and 500),
  recipient_count integer not null default 0 check (recipient_count >= 0),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);
create index if not exists announcement_created_idx
  on public.announcement(created_at desc);

create table if not exists public.notification (
  notification_id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  subsystem text not null default 'home_collection'
    check (subsystem in ('home_collection', 'smart_bin', 'general')),
  category text not null
    check (category in ('collection', 'market', 'reward', 'announcement')),
  event_key text not null,
  title text not null check (length(title) between 1 and 120),
  body text not null check (length(body) between 1 and 600),
  related_type text check (related_type in ('booking', 'order', 'announcement')),
  related_id uuid,
  announcement_id uuid
    references public.announcement(announcement_id) on delete cascade,
  dedupe_key text,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create unique index if not exists notification_recipient_dedupe_idx
  on public.notification(recipient_id, dedupe_key) where dedupe_key is not null;
create index if not exists notification_recipient_time_idx
  on public.notification(recipient_id, created_at desc);
create index if not exists notification_announcement_idx
  on public.notification(announcement_id);

alter table public.notification_setting enable row level security;
alter table public.announcement enable row level security;
alter table public.notification enable row level security;
drop policy if exists "Recipients read own notifications" on public.notification;
create policy "Recipients read own notifications" on public.notification
for select to authenticated using (recipient_id = auth.uid());
drop policy if exists "Admins read notification settings" on public.notification_setting;
create policy "Admins read notification settings" on public.notification_setting
for select to authenticated using (public.current_app_role() = 'admin'::public.app_role);
drop policy if exists "Admins read announcements" on public.announcement;
create policy "Admins read announcements" on public.announcement
for select to authenticated using (public.current_app_role() = 'admin'::public.app_role);
revoke all on public.notification, public.notification_setting, public.announcement
  from public, anon, authenticated;
-- Reads only; every write goes through the functions below.
grant select on public.notification, public.notification_setting, public.announcement
  to authenticated;

-- Creates one notification if its event is switched on. A repeated
-- dedupe_key for the same person is ignored.
create or replace function private.notify(
  p_recipient uuid, p_event text, p_title text, p_body text,
  p_related_type text default null, p_related_id uuid default null,
  p_dedupe text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare setting_category text;
declare setting_enabled boolean;
begin
  if p_recipient is null or p_title is null or p_body is null then return; end if;
  select category, enabled into setting_category, setting_enabled
  from public.notification_setting where event_key = p_event;
  if setting_category is null or not setting_enabled then return; end if;
  insert into public.notification(recipient_id, category, event_key, title, body,
    related_type, related_id, dedupe_key)
  values (p_recipient, setting_category, p_event, left(p_title, 120),
    left(p_body, 600), p_related_type, p_related_id, p_dedupe)
  on conflict do nothing;
end;
$$;

create or replace function private.notify_admins(
  p_event text, p_title text, p_body text,
  p_related_type text default null, p_related_id uuid default null,
  p_dedupe text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare admin_user uuid;
begin
  for admin_user in select id from public.profiles
      where role = 'admin'::public.app_role and status = 'active' loop
    perform private.notify(admin_user, p_event, p_title, p_body,
      p_related_type, p_related_id, p_dedupe);
  end loop;
end;
$$;

create or replace function private.payout_method_text(p_method text)
returns text language sql immutable set search_path = '' as $$
  select case p_method
    when 'cash' then 'cash on collection'
    when 'duitnow' then 'DuitNow transfer'
    when 'bank_transfer' then 'bank transfer'
    else 'payout' end;
$$;

-- 2a. Booking events. Notification failures never block the booking change.
create or replace function private.notify_booking_created()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ctx record;
declare ref text;
declare visit text;
begin
  -- Customer requests always start as pending; rows inserted directly in
  -- another state (for example marketplace_demo_seed.sql) are not news.
  if new.booking_status is distinct from 'pending' then return null; end if;
  begin
    ref := private.ref_code('BK', new.booking_id);
    visit := private.visit_text(new.pickup_date, new.pickup_time);
    select * into ctx from private.booking_people(new.booking_id);
    perform private.notify(ctx.customer_user, 'booking_received',
      'Pickup request received',
      ref || ' · ' || visit || '. We will confirm your slot soon.',
      'booking', new.booking_id, 'booking_received:' || new.booking_id);
    perform private.notify_admins('admin_new_booking', 'New pickup request',
      ref || ' · ' || coalesce(ctx.device, 'Device') || ' · ' || visit ||
        '. Confirm or decline it.',
      'booking', new.booking_id, 'admin_new_booking:' || new.booking_id);
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;

create or replace function private.notify_booking_updated()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ctx record;
declare ref text;
declare visit text;
declare actor uuid := auth.uid();
declare offer numeric;
declare payout_method text;
declare collector text;
begin
  if new.booking_status is not distinct from old.booking_status and
     new.pickup_date is not distinct from old.pickup_date and
     new.pickup_time is not distinct from old.pickup_time then
    return null;
  end if;
  begin
    ref := private.ref_code('BK', new.booking_id);
    visit := private.visit_text(new.pickup_date, new.pickup_time);
    select * into ctx from private.booking_people(new.booking_id);
    collector := coalesce(ctx.collector_name, 'Your collector');
    if new.booking_status = 'pending' and
       (new.pickup_date is distinct from old.pickup_date or
        new.pickup_time is distinct from old.pickup_time) then
      perform private.notify_admins('admin_booking_changed', 'Pickup rescheduled',
        ref || ' moved to ' || visit || '. Confirm the new slot.',
        'booking', new.booking_id,
        'admin_booking_changed:' || new.booking_id || ':' || new.pickup_date ||
          ':' || new.pickup_time);
    elsif new.booking_status is distinct from old.booking_status then
      case new.booking_status
      when 'confirmed' then
        perform private.notify(ctx.customer_user, 'booking_confirmed',
          'Pickup confirmed',
          ref || ' is confirmed for ' || visit || '. A collector will be assigned soon.',
          'booking', new.booking_id,
          'booking_confirmed:' || new.booking_id || ':' || new.pickup_date ||
            ':' || new.pickup_time);
      when 'rejected' then
        perform private.notify(ctx.customer_user, 'booking_declined',
          'Pickup request declined',
          ref || ' for ' || visit || ' could not be accepted. You can book another slot.',
          'booking', new.booking_id, 'booking_declined:' || new.booking_id);
      when 'en_route' then
        perform private.notify(ctx.customer_user, 'collector_en_route',
          'Collector on the way',
          collector || ' started the journey for ' || ref ||
            '. Track the live location in Activity.',
          'booking', new.booking_id, 'collector_en_route:' || new.booking_id);
      when 'arrived' then
        perform private.notify(ctx.customer_user, 'collector_arrived',
          'Collector has arrived',
          collector || ' is at your pickup point for ' || ref ||
            '. Open Activity to show your handover code.',
          'booking', new.booking_id, 'collector_arrived:' || new.booking_id);
      when 'awaiting_customer' then
        select proposed_price into offer from public.pickup_inspection
        where booking_id = new.booking_id;
        perform private.notify(ctx.customer_user, 'offer_ready',
          'Final offer ready',
          private.rm(offer) || ' for your ' || coalesce(ctx.device, 'device') ||
            ' after inspection (' || ref || '). Review and respond in Activity.',
          'booking', new.booking_id, 'offer_ready:' || new.booking_id);
      when 'completed' then
        select p.payout_method, coalesce(p.amount, i.proposed_price)
        into payout_method, offer
        from public.pickup_inspection i
        left join public.buyback_payout p on p.booking_id = i.booking_id
        where i.booking_id = new.booking_id;
        perform private.notify(ctx.customer_user, 'collection_completed',
          'Collection completed',
          ref || ' is complete. Final price ' || private.rm(offer) || '.' ||
            case payout_method
              when 'cash' then ' Your collector pays you in cash.'
              when 'duitnow' then ' EcoCycle will send it by DuitNow transfer.'
              when 'bank_transfer' then ' EcoCycle will send it by bank transfer.'
              else '' end,
          'booking', new.booking_id, 'collection_completed:' || new.booking_id);
      when 'cancelled' then
        if old.booking_status in ('assigned', 'en_route', 'arrived') and
           ctx.collector_user is not null and
           actor is distinct from ctx.collector_user then
          perform private.notify(ctx.collector_user, 'task_cancelled',
            'Pickup cancelled', ref || ' (' || visit || ') was cancelled.',
            'booking', new.booking_id, 'task_cancelled:' || new.booking_id);
        end if;
        if old.booking_status in ('pending', 'confirmed', 'assigned', 'en_route', 'arrived') and
           actor is not distinct from ctx.customer_user then
          perform private.notify_admins('admin_booking_cancelled',
            'Pickup cancelled by customer',
            ref || ' (' || visit || ') was cancelled by the customer.',
            'booking', new.booking_id, 'admin_booking_cancelled:' || new.booking_id);
        end if;
      else
        null;
      end case;
    end if;
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;

drop trigger if exists notify_booking_created on public.booking_appointment;
create trigger notify_booking_created after insert on public.booking_appointment
for each row execute function private.notify_booking_created();
drop trigger if exists notify_booking_updated on public.booking_appointment;
create trigger notify_booking_updated
after update of booking_status, pickup_date, pickup_time on public.booking_appointment
for each row execute function private.notify_booking_updated();

-- 2b. Collector assignment (also reassignment, where the booking status
-- stays 'assigned').
create or replace function private.notify_task_assignment()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ref text;
declare visit text;
declare target record;
declare new_user uuid;
declare new_name text;
declare old_user uuid;
begin
  if tg_op = 'UPDATE' and new.collector_id is not distinct from old.collector_id then
    return null;
  end if;
  -- Seeded or historical tasks inserted as completed are not assignments.
  if new.task_status is distinct from 'assigned' then return null; end if;
  begin
    select b.pickup_date, b.pickup_time, c.user_id as customer_user,
      trim(e.brand || ' ' || e.model || ' ' || coalesce(e.capacity, '')) as device
    into target
    from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    join public.e_waste_item e on e.item_id = b.item_id
    where b.booking_id = new.booking_id;
    ref := private.ref_code('BK', new.booking_id);
    visit := private.visit_text(target.pickup_date, target.pickup_time);
    select col.user_id, p.display_name into new_user, new_name
    from public.collector col join public.profiles p on p.id = col.user_id
    where col.collector_id = new.collector_id;
    perform private.notify(new_user, 'task_assigned', 'New pickup assigned',
      ref || ' · ' || coalesce(target.device, 'Device') || ' · ' || visit || '.',
      'booking', new.booking_id, null);
    if tg_op = 'UPDATE' then
      select col.user_id into old_user from public.collector col
      where col.collector_id = old.collector_id;
      perform private.notify(old_user, 'task_reassigned',
        'Pickup moved to another collector',
        ref || ' (' || visit || ') is no longer on your list.',
        'booking', new.booking_id, null);
    end if;
    perform private.notify(target.customer_user, 'collector_assigned',
      'Collector assigned',
      coalesce(new_name, 'A collector') || ' will arrive between ' ||
        replace(target.pickup_time, '-', ' and ') || ' on ' ||
        to_char(target.pickup_date, 'FMDD Mon') || ' for ' || ref || '.',
      'booking', new.booking_id, null);
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;
drop trigger if exists notify_task_assignment on public.pickup_task;
create trigger notify_task_assignment
after insert or update of collector_id on public.pickup_task
for each row execute function private.notify_task_assignment();

-- 2c. Customer's answer to the inspected offer, for the collector.
create or replace function private.notify_offer_response()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ctx record;
declare ref text;
declare method text;
begin
  if new.offer_status is not distinct from old.offer_status then return null; end if;
  begin
    ref := private.ref_code('BK', new.booking_id);
    select * into ctx from private.booking_people(new.booking_id);
    select payout_method into method from public.buyback_payout
    where booking_id = new.booking_id;
    if new.offer_status = 'accepted' then
      perform private.notify(ctx.collector_user, 'offer_accepted',
        'Offer accepted',
        'The customer accepted ' || private.rm(new.proposed_price) || ' for ' || ref ||
          case method
            when 'cash' then '. Pay in cash, then tap Mark cash paid.'
            when 'duitnow' then '. Collect the device; EcoCycle pays by transfer.'
            when 'bank_transfer' then '. Collect the device; EcoCycle pays by transfer.'
            -- Booked before payout records existed: settled outside the app.
            else '. Collect the device.' end,
        'booking', new.booking_id, 'offer_accepted:' || new.booking_id);
    elsif new.offer_status = 'declined' then
      perform private.notify(ctx.collector_user, 'offer_declined',
        'Offer declined',
        'The customer declined ' || private.rm(new.proposed_price) || ' for ' || ref ||
          '. Leave the device with the customer.',
        'booking', new.booking_id, 'offer_declined:' || new.booking_id);
    end if;
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;
drop trigger if exists notify_offer_response on public.pickup_inspection;
create trigger notify_offer_response after update of offer_status on public.pickup_inspection
for each row execute function private.notify_offer_response();

-- 2d. Visit exceptions.
create or replace function private.exception_reason_text(p_reason text)
returns text language sql immutable set search_path = '' as $$
  select case p_reason
    when 'customer_refused' then 'the customer refused the handover'
    when 'no_show' then 'no one answered at the pickup point'
    when 'address_unreachable' then 'the address could not be reached'
    when 'customer_cancelled' then 'the customer cancelled'
    else 'the visit could not continue' end;
$$;

create or replace function private.exception_resolution_text(p_resolution text)
returns text language sql immutable set search_path = '' as $$
  select case p_resolution
    when 'customer_confirmed' then 'the customer confirmed the report'
    when 'admin_no_show' then 'an admin recorded a customer no-show'
    when 'admin_not_customer_fault' then 'an admin found it was not the customer''s fault'
    when 'admin_mutual_cancellation' then 'an admin closed it as a mutual cancellation'
    when 'customer_cancelled' then 'the customer cancelled'
    else 'the case was closed' end;
$$;

create or replace function private.notify_exception_created()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ctx record;
declare ref text;
begin
  begin
    ref := private.ref_code('BK', new.booking_id);
    select * into ctx from private.booking_people(new.booking_id);
    if new.reason_code = 'customer_cancelled' then
      perform private.notify(ctx.collector_user, 'task_cancelled',
        'Pickup cancelled',
        ref || ' was cancelled by the customer.' ||
          coalesce(' Reason: ' || nullif(trim(new.customer_note), ''), ''),
        'booking', new.booking_id, 'task_cancelled:' || new.booking_id);
      perform private.notify_admins('admin_booking_cancelled',
        'Pickup cancelled by customer',
        ref || ' was cancelled after a collector was assigned.',
        'booking', new.booking_id, 'admin_booking_cancelled:' || new.booking_id);
    else
      perform private.notify(ctx.customer_user, 'visit_report',
        'Visit report needs your response',
        coalesce(ctx.collector_name, 'Your collector') || ' reported that ' ||
          private.exception_reason_text(new.reason_code) || ' (' || ref ||
          '). Confirm or dispute it in Activity.',
        'booking', new.booking_id, 'visit_report:' || new.booking_id);
      perform private.notify_admins('admin_exception', 'Visit exception reported',
        ref || ': ' || private.exception_reason_text(new.reason_code) || '.',
        'booking', new.booking_id, 'admin_exception:' || new.booking_id);
    end if;
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;

create or replace function private.notify_exception_updated()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ctx record;
declare ref text;
declare closing text;
begin
  if new.case_status is not distinct from old.case_status then return null; end if;
  begin
    ref := private.ref_code('BK', new.booking_id);
    select * into ctx from private.booking_people(new.booking_id);
    if new.case_status = 'disputed' then
      perform private.notify_admins('admin_exception', 'Visit report disputed',
        ref || ': the customer disputed the collector''s report. Review it.',
        'booking', new.booking_id, 'admin_exception_disputed:' || new.booking_id);
    elsif new.case_status = 'closed' then
      closing := ref || ': ' || private.exception_resolution_text(new.resolution) || '.';
      if auth.uid() is distinct from ctx.customer_user then
        perform private.notify(ctx.customer_user, 'visit_report_closed',
          'Visit report closed', closing || ' You can book a new visit in Activity.',
          'booking', new.booking_id, 'visit_report_closed:' || new.booking_id);
      end if;
      perform private.notify(ctx.collector_user, 'visit_report_closed',
        'Visit report closed', closing,
        'booking', new.booking_id, 'visit_report_closed:' || new.booking_id);
    end if;
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;
drop trigger if exists notify_exception_created on public.pickup_exception;
create trigger notify_exception_created after insert on public.pickup_exception
for each row execute function private.notify_exception_created();
drop trigger if exists notify_exception_updated on public.pickup_exception;
create trigger notify_exception_updated after update of case_status on public.pickup_exception
for each row execute function private.notify_exception_updated();

-- 2e. Marketplace orders. The receipt exists once the payment row is stored.
create or replace function private.notify_payment_created()
returns trigger language plpgsql security definer set search_path = '' as $$
declare buyer uuid;
declare order_ref text;
begin
  begin
    select c.user_id into buyer from public.orders o
    join public.customer c on c.customer_id = o.customer_id
    where o.order_id = new.order_id;
    order_ref := private.ref_code('ORD', new.order_id);
    perform private.notify(buyer, 'order_paid', 'Payment receipt ready',
      'Receipt ' || private.ref_code('RC', new.payment_id) || ' for ' || order_ref ||
        ' (' || private.rm(new.amount) || ') is saved under My orders.',
      'order', new.order_id, 'order_paid:' || new.order_id);
    perform private.notify_admins('admin_new_order', 'New marketplace order',
      order_ref || ' was paid (' || private.rm(new.amount) || '). Prepare it for shipping.',
      'order', new.order_id, 'admin_new_order:' || new.order_id);
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;

create or replace function private.notify_order_updated()
returns trigger language plpgsql security definer set search_path = '' as $$
declare buyer uuid;
declare order_ref text;
begin
  if new.order_status is not distinct from old.order_status then return null; end if;
  begin
    select c.user_id into buyer from public.customer c
    where c.customer_id = new.customer_id;
    order_ref := private.ref_code('ORD', new.order_id);
    if new.order_status = 'shipped' then
      perform private.notify(buyer, 'order_shipped', 'Order shipped',
        order_ref || ' is on its way to your delivery address.',
        'order', new.order_id, 'order_shipped:' || new.order_id);
    elsif new.order_status = 'completed' then
      perform private.notify(buyer, 'order_delivered', 'Order delivered',
        order_ref || ' has been delivered. Your receipt and warranty are in My orders.',
        'order', new.order_id, 'order_delivered:' || new.order_id);
    end if;
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;
drop trigger if exists notify_payment_created on public.payment;
create trigger notify_payment_created after insert on public.payment
for each row execute function private.notify_payment_created();
drop trigger if exists notify_order_updated on public.orders;
create trigger notify_order_updated after update of order_status on public.orders
for each row execute function private.notify_order_updated();

-- 2f. Reminders: pickups tomorrow and quotes about to expire. Run daily by
-- pg_cron when that extension is enabled, and also whenever the app opens
-- (sync_my_notifications), so reminders work without pg_cron.
create or replace function private.queue_reminders(p_user uuid default null)
returns void language plpgsql security definer set search_path = '' as $$
declare tomorrow date := private.kl_today() + 1;
declare r record;
begin
  for r in
    select b.booking_id, b.pickup_time, c.user_id
    from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    where b.pickup_date = tomorrow and b.booking_status in ('confirmed', 'assigned')
      and (p_user is null or c.user_id = p_user)
  loop
    perform private.notify(r.user_id, 'pickup_reminder', 'Pickup tomorrow',
      private.ref_code('BK', r.booking_id) || ' is tomorrow, ' ||
        replace(r.pickup_time, '-', ' - ') ||
        '. Back up and remove your data before the collector arrives.',
      'booking', r.booking_id, 'pickup_reminder:' || r.booking_id || ':' || tomorrow);
  end loop;

  for r in
    select col.user_id, count(*) as jobs, min(b.pickup_time) as first_slot
    from public.pickup_task t
    join public.booking_appointment b on b.booking_id = t.booking_id
    join public.collector col on col.collector_id = t.collector_id
    where b.pickup_date = tomorrow and t.task_status = 'assigned'
      and b.booking_status = 'assigned'
      and (p_user is null or col.user_id = p_user)
    group by col.user_id
  loop
    perform private.notify(r.user_id, 'collector_reminder', 'Pickups tomorrow',
      r.jobs || case when r.jobs = 1 then ' pickup' else ' pickups' end ||
        ' tomorrow. First slot ' || replace(r.first_slot, '-', ' - ') || '.',
      null, null, 'collector_reminder:' || r.user_id || ':' || tomorrow);
  end loop;

  for r in
    select a.appraisal_id, a.appraised_at, c.user_id,
      trim(e.brand || ' ' || e.model || ' ' || coalesce(e.capacity, '')) as device
    from public.price_appraisal a
    join public.e_waste_item e on e.item_id = a.item_id
    join public.customer c on c.customer_id = e.customer_id
    where a.estimated_price is not null and a.appraisal_status = 'estimated'
      and a.appraised_at + interval '7 days' between now() and now() + interval '1 day'
      and a.appraised_at = (select max(a2.appraised_at) from public.price_appraisal a2
        where a2.item_id = a.item_id)
      and not exists (select 1 from public.booking_appointment b
        where b.item_id = a.item_id and b.booking_status not in ('cancelled', 'rejected'))
      and (p_user is null or c.user_id = p_user)
  loop
    perform private.notify(r.user_id, 'quote_expiring', 'Quote expires soon',
      'Your estimate for ' || r.device || ' is valid until ' ||
        to_char((r.appraised_at + interval '7 days') at time zone 'Asia/Kuala_Lumpur',
          'FMDD Mon, HH24:MI') || '. Book a pickup before then.',
      null, null, 'quote_expiring:' || r.appraisal_id);
  end loop;
end;
$$;

create or replace function public.sync_my_notifications()
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or public.current_app_role() is null then
    raise exception 'Active account required.';
  end if;
  perform private.queue_reminders(auth.uid());
end;
$$;

create or replace function public.mark_notifications_read(
  p_notification_ids uuid[] default null
)
returns integer language plpgsql security definer set search_path = '' as $$
declare changed integer;
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  update public.notification set read_at = now()
  where recipient_id = auth.uid() and read_at is null
    and (p_notification_ids is null or notification_id = any(p_notification_ids));
  get diagnostics changed = row_count;
  return changed;
end;
$$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('ecocycle-daily-reminders', '0 1 * * *',
      'select private.queue_reminders()');
  end if;
end $$;

-- 2g. Admin notices and automatic-notification settings.
create or replace function private.announcement_recipients(p_audience text)
returns table(user_id uuid) language sql stable security definer set search_path = '' as $$
  select p.id from public.profiles p
  where p.status = 'active' and (
    (p_audience = 'everyone' and p.role in ('customer', 'collector')) or
    (p_audience = 'customers' and p.role = 'customer') or
    (p_audience = 'collectors' and p.role = 'collector') or
    (p_audience = 'active_pickups' and p.role = 'customer' and exists (
      select 1 from public.customer c
      join public.booking_appointment b on b.customer_id = c.customer_id
      where c.user_id = p.id and b.booking_status in ('pending', 'confirmed',
        'assigned', 'en_route', 'arrived', 'awaiting_customer', 'exception_review')))
  );
$$;

create or replace function public.admin_announcement_audience_count(p_audience text)
returns integer language plpgsql stable security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_audience not in ('everyone', 'customers', 'collectors', 'active_pickups') then
    raise exception 'Choose an audience.';
  end if;
  return (select count(*) from private.announcement_recipients(p_audience));
end;
$$;

create or replace function public.admin_send_announcement(
  p_subsystem text, p_audience text, p_title text, p_body text
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare new_id uuid;
declare delivered integer;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_subsystem not in ('home_collection', 'smart_bin', 'general') then
    raise exception 'Choose a subsystem.';
  end if;
  if p_audience not in ('everyone', 'customers', 'collectors', 'active_pickups') then
    raise exception 'Choose an audience.';
  end if;
  if p_title is null or length(trim(p_title)) not between 3 and 80 then
    raise exception 'Enter a title of 3 to 80 characters.';
  end if;
  if p_body is null or length(trim(p_body)) not between 5 and 500 then
    raise exception 'Enter a message of 5 to 500 characters.';
  end if;
  insert into public.announcement(subsystem, audience, title, body, created_by)
  values (p_subsystem, p_audience, trim(p_title), trim(p_body), auth.uid())
  returning announcement_id into new_id;
  insert into public.notification(recipient_id, subsystem, category, event_key,
    title, body, related_type, related_id, announcement_id)
  select r.user_id, p_subsystem, 'announcement', 'announcement', trim(p_title),
    trim(p_body), 'announcement', new_id, new_id
  from private.announcement_recipients(p_audience) r;
  get diagnostics delivered = row_count;
  update public.announcement set recipient_count = delivered
  where announcement_id = new_id;
  return jsonb_build_object('announcement_id', new_id, 'recipient_count', delivered);
end;
$$;

-- Deleting a notice also removes it from every recipient's notification list.
create or replace function public.admin_delete_announcement(p_announcement_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  delete from public.announcement where announcement_id = p_announcement_id;
  if not found then raise exception 'Notice not found.'; end if;
end;
$$;

create or replace function public.admin_set_notification_setting(
  p_event_key text, p_enabled boolean
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_enabled is null then raise exception 'Choose on or off.'; end if;
  update public.notification_setting
  set enabled = p_enabled, updated_at = now(), updated_by = auth.uid()
  where event_key = p_event_key;
  if not found then raise exception 'Unknown notification type.'; end if;
end;
$$;

-- 3. Privacy notice consent (PDPA) -----------------------------------------

alter table public.profiles add column if not exists privacy_notice_version text;
alter table public.profiles add column if not exists privacy_accepted_at timestamptz;

create or replace function public.accept_privacy_notice(p_version text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Authentication required.'; end if;
  if p_version is null or length(trim(p_version)) not between 1 and 20 then
    raise exception 'Unknown privacy notice version.';
  end if;
  update public.profiles
  set privacy_notice_version = trim(p_version), privacy_accepted_at = now()
  where id = auth.uid() and status = 'active';
  if not found then raise exception 'Active account required.'; end if;
end;
$$;

-- 4. Data-wipe consent (Project 1 Figure 4.8) ------------------------------

create table if not exists public.data_wipe_consent (
  booking_id uuid primary key
    references public.booking_appointment(booking_id) on delete cascade,
  data_removal_confirmed boolean not null,
  factory_reset_allowed boolean not null,
  certificate_requested boolean not null default false,
  consented_at timestamptz not null default now(),
  certified_at timestamptz,
  certified_by uuid references public.profiles(id),
  constraint data_wipe_consent_given
    check (data_removal_confirmed and factory_reset_allowed),
  constraint data_wipe_certificate_requested
    check (certified_at is null or certificate_requested),
  constraint data_wipe_certificate_by
    check ((certified_at is null) = (certified_by is null))
);
alter table public.data_wipe_consent enable row level security;
drop policy if exists "Owners and admins read data wipe consent" on public.data_wipe_consent;
create policy "Owners and admins read data wipe consent" on public.data_wipe_consent
for select to authenticated using (
  public.current_app_role() = 'admin'::public.app_role or
  exists (select 1 from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    where b.booking_id = data_wipe_consent.booking_id and c.user_id = auth.uid())
);
revoke all on public.data_wipe_consent from public, anon, authenticated;
grant select on public.data_wipe_consent to authenticated;

-- Issued after the device was reset at the facility, if the customer asked.
create or replace function public.admin_issue_wipe_certificate(p_booking_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  update public.data_wipe_consent w
  set certified_at = now(), certified_by = auth.uid()
  from public.booking_appointment b
  where w.booking_id = p_booking_id and b.booking_id = w.booking_id
    and b.booking_status = 'completed' and w.certificate_requested
    and w.certified_at is null;
  if not found then
    raise exception 'Only a completed pickup with a requested certificate can be certified.';
  end if;
end;
$$;

create or replace function private.notify_wipe_certificate()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ctx record;
begin
  if new.certified_at is null or old.certified_at is not null then return null; end if;
  begin
    select * into ctx from private.booking_people(new.booking_id);
    perform private.notify(ctx.customer_user, 'wipe_certificate',
      'Data wipe certificate issued',
      'Your ' || coalesce(ctx.device, 'device') || ' (' ||
        private.ref_code('BK', new.booking_id) ||
        ') was factory reset and erased. View the certificate in Activity.',
      'booking', new.booking_id, 'wipe_certificate:' || new.booking_id);
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;
drop trigger if exists notify_wipe_certificate on public.data_wipe_consent;
create trigger notify_wipe_certificate after update of certified_at on public.data_wipe_consent
for each row execute function private.notify_wipe_certificate();

-- 5. Buyback payout ---------------------------------------------------------

create table if not exists public.buyback_payout (
  payout_id uuid primary key default gen_random_uuid(),
  booking_id uuid not null unique
    references public.booking_appointment(booking_id) on delete cascade,
  customer_id uuid not null references public.customer(customer_id),
  payout_method text not null
    check (payout_method in ('cash', 'duitnow', 'bank_transfer')),
  account_name text
    check (account_name is null or length(trim(account_name)) between 3 and 100),
  account_ref text
    check (account_ref is null or account_ref ~ '^[A-Z0-9]{6,20}$'),
  bank_name text
    check (bank_name is null or length(trim(bank_name)) between 2 and 60),
  amount numeric(10,2) check (amount is null or amount > 0),
  payout_status text not null default 'awaiting_offer'
    check (payout_status in ('awaiting_offer', 'pending', 'paid', 'cancelled')),
  payout_ref text
    check (payout_ref is null or length(trim(payout_ref)) between 4 and 60),
  paid_by uuid references public.profiles(id),
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint buyback_payout_details check (
    (payout_method = 'cash' and account_ref is null and bank_name is null) or
    (payout_method = 'duitnow' and account_name is not null and
      account_ref is not null and bank_name is null) or
    (payout_method = 'bank_transfer' and account_name is not null and
      account_ref is not null and bank_name is not null)
  ),
  constraint buyback_payout_amount_set
    check (payout_status not in ('pending', 'paid') or amount is not null),
  constraint buyback_payout_paid_record check (
    (payout_status = 'paid') =
      (paid_at is not null and paid_by is not null and payout_ref is not null)
  )
);
create index if not exists buyback_payout_status_idx
  on public.buyback_payout(payout_status, created_at);
alter table public.buyback_payout enable row level security;
drop policy if exists "Owners and admins read payouts" on public.buyback_payout;
create policy "Owners and admins read payouts" on public.buyback_payout
for select to authenticated using (
  public.current_app_role() = 'admin'::public.app_role or
  customer_id in (select c.customer_id from public.customer c where c.user_id = auth.uid())
);
revoke all on public.buyback_payout from public, anon, authenticated;
grant select on public.buyback_payout to authenticated;

-- Returns the normalized account reference; raises a readable message.
create or replace function private.check_payout_details(
  p_method text, p_account_name text, p_account_ref text, p_bank_name text
)
returns text language plpgsql immutable set search_path = '' as $$
declare normalized text := upper(regexp_replace(coalesce(p_account_ref, ''), '[^A-Za-z0-9]', '', 'g'));
begin
  if p_method is null or p_method not in ('cash', 'duitnow', 'bank_transfer') then
    raise exception 'Choose how you want to receive the buyback payment.';
  end if;
  if p_method = 'cash' then return null; end if;
  if p_account_name is null or length(trim(p_account_name)) not between 3 and 100 then
    raise exception 'Enter the account holder name (3-100 characters).';
  end if;
  if p_method = 'duitnow' and normalized !~ '^[A-Z0-9]{6,20}$' then
    raise exception 'Enter a DuitNow ID: mobile number, NRIC or business number.';
  end if;
  if p_method = 'bank_transfer' then
    if p_bank_name is null or length(trim(p_bank_name)) not between 2 and 60 then
      raise exception 'Choose your bank.';
    end if;
    if normalized !~ '^[0-9]{6,20}$' then
      raise exception 'Enter a bank account number of 6 to 20 digits.';
    end if;
  end if;
  return normalized;
end;
$$;

-- The final price becomes the payout amount when the customer accepts.
create or replace function private.sync_payout_with_offer()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.offer_status is distinct from old.offer_status then
    if new.offer_status = 'accepted' then
      update public.buyback_payout
      set amount = new.proposed_price, payout_status = 'pending', updated_at = now()
      where booking_id = new.booking_id and payout_status = 'awaiting_offer';
    elsif new.offer_status = 'declined' then
      update public.buyback_payout set payout_status = 'cancelled', updated_at = now()
      where booking_id = new.booking_id and payout_status = 'awaiting_offer';
    end if;
  end if;
  return null;
end;
$$;
drop trigger if exists sync_payout_with_offer on public.pickup_inspection;
create trigger sync_payout_with_offer after update of offer_status on public.pickup_inspection
for each row execute function private.sync_payout_with_offer();

create or replace function private.sync_payout_with_booking()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.booking_status in ('cancelled', 'rejected') and
     new.booking_status is distinct from old.booking_status then
    update public.buyback_payout set payout_status = 'cancelled', updated_at = now()
    where booking_id = new.booking_id and payout_status = 'awaiting_offer';
  end if;
  return null;
end;
$$;
drop trigger if exists sync_payout_with_booking on public.booking_appointment;
create trigger sync_payout_with_booking after update of booking_status on public.booking_appointment
for each row execute function private.sync_payout_with_booking();

-- A rebooked visit keeps the same consent and payout choice.
create or replace function private.copy_rebook_preferences()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.rescheduled_from_booking_id is not null and
     old.rescheduled_from_booking_id is null then
    insert into public.data_wipe_consent(booking_id, data_removal_confirmed,
      factory_reset_allowed, certificate_requested, consented_at)
    select new.booking_id, w.data_removal_confirmed, w.factory_reset_allowed,
      w.certificate_requested, w.consented_at
    from public.data_wipe_consent w where w.booking_id = new.rescheduled_from_booking_id
    on conflict (booking_id) do nothing;
    insert into public.buyback_payout(booking_id, customer_id, payout_method,
      account_name, account_ref, bank_name)
    select new.booking_id, new.customer_id, p.payout_method, p.account_name,
      p.account_ref, p.bank_name
    from public.buyback_payout p where p.booking_id = new.rescheduled_from_booking_id
    on conflict (booking_id) do nothing;
  end if;
  return null;
end;
$$;
drop trigger if exists copy_rebook_preferences on public.booking_appointment;
create trigger copy_rebook_preferences
after update of rescheduled_from_booking_id on public.booking_appointment
for each row execute function private.copy_rebook_preferences();

create or replace function public.collector_mark_cash_paid(p_pickup_task_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare target public.buyback_payout%rowtype;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select p.* into target from public.buyback_payout p
  join public.pickup_task t on t.booking_id = p.booking_id
  join public.collector c on c.collector_id = t.collector_id
  where t.pickup_task_id = p_pickup_task_id and c.user_id = auth.uid()
  for update of p;
  if target.payout_id is null then raise exception 'No payout is recorded for this pickup.'; end if;
  if target.payout_method <> 'cash' then
    raise exception 'This customer is paid by transfer, not in cash.';
  end if;
  if target.payout_status = 'paid' then return; end if;
  if target.payout_status <> 'pending' then
    raise exception 'Pay cash only after the customer accepts the final offer.';
  end if;
  update public.buyback_payout
  set payout_status = 'paid', paid_at = now(), paid_by = auth.uid(),
    payout_ref = private.ref_code('CASH', payout_id), updated_at = now()
  where payout_id = target.payout_id;
end;
$$;

create or replace function public.admin_mark_payout_paid(
  p_booking_id uuid, p_reference text
)
returns void language plpgsql security definer set search_path = '' as $$
declare current_status text;
declare current_method text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_reference is null or length(trim(p_reference)) not between 4 and 60 then
    raise exception 'Enter the transfer reference (4-60 characters).';
  end if;
  select payout_status, payout_method into current_status, current_method
  from public.buyback_payout where booking_id = p_booking_id for update;
  if current_status is null then raise exception 'No payout is recorded for this pickup.'; end if;
  -- Cash is handed over at the door, so only the collector records it.
  if current_method = 'cash' then
    raise exception 'Cash payouts are recorded by the collector.';
  end if;
  if current_status <> 'pending' then
    raise exception 'Only an accepted, unpaid payout can be marked as paid.';
  end if;
  update public.buyback_payout
  set payout_status = 'paid', paid_at = now(), paid_by = auth.uid(),
    payout_ref = trim(p_reference), updated_at = now()
  where booking_id = p_booking_id;
end;
$$;

create or replace function private.notify_payout_updated()
returns trigger language plpgsql security definer set search_path = '' as $$
declare ref text;
declare buyer uuid;
begin
  if new.payout_status is not distinct from old.payout_status then return null; end if;
  begin
    ref := private.ref_code('BK', new.booking_id);
    select c.user_id into buyer from public.customer c
    where c.customer_id = new.customer_id;
    if new.payout_status = 'paid' then
      perform private.notify(buyer, 'payout_paid',
        case when new.payout_method = 'cash' then 'Cash payout recorded'
          else 'Payout sent' end,
        private.rm(new.amount) || ' for ' || ref || ' was paid by ' ||
          private.payout_method_text(new.payout_method) || '. Reference ' ||
          new.payout_ref || '.',
        'booking', new.booking_id, 'payout_paid:' || new.booking_id);
    elsif new.payout_status = 'pending' and new.payout_method <> 'cash' then
      perform private.notify_admins('admin_payout_due', 'Transfer payout due',
        private.rm(new.amount) || ' to ' || coalesce(new.account_name, 'the customer') ||
          ' by ' || private.payout_method_text(new.payout_method) || ' for ' || ref || '.',
        'booking', new.booking_id, 'admin_payout_due:' || new.booking_id);
    end if;
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;
drop trigger if exists notify_payout_updated on public.buyback_payout;
create trigger notify_payout_updated after update of payout_status on public.buyback_payout
for each row execute function private.notify_payout_updated();

-- 6. Pickup slot capacity ---------------------------------------------------
-- One collector serves one booking per date and slot (admin_assign_pickup
-- enforces that), so a slot holds at most one booking per collector with a
-- vehicle and area set. Availability toggles describe today, not future
-- days, so they are not counted.
create or replace function private.slot_capacity()
returns integer language sql stable security definer set search_path = '' as $$
  select greatest(1, count(*))::integer
  from public.collector c join public.profiles p on p.id = c.user_id
  where p.role = 'collector'::public.app_role and p.status = 'active'
    and nullif(trim(c.vehicle_no), '') is not null
    and nullif(trim(c.assigned_area), '') is not null;
$$;

create or replace function private.enforce_slot_capacity()
returns trigger language plpgsql security definer set search_path = '' as $$
declare cap integer;
declare taken integer;
begin
  if new.booking_status in ('cancelled', 'rejected', 'completed') then return new; end if;
  if tg_op = 'UPDATE' and new.pickup_date is not distinct from old.pickup_date and
     new.pickup_time is not distinct from old.pickup_time then
    return new;
  end if;
  -- Serialize bookings for the same slot so two requests cannot both take
  -- the last place.
  perform pg_advisory_xact_lock(
    hashtext('ecocycle-slot:' || new.pickup_date || ':' || new.pickup_time));
  cap := private.slot_capacity();
  select count(*) into taken from public.booking_appointment b
  where b.pickup_date = new.pickup_date and b.pickup_time = new.pickup_time
    and b.booking_status not in ('cancelled', 'rejected')
    and b.booking_id <> new.booking_id;
  if taken >= cap then
    raise exception 'The % slot on % is fully booked. Choose another time.',
      replace(new.pickup_time, '-', ' - '), to_char(new.pickup_date, 'FMDD Mon YYYY');
  end if;
  return new;
end;
$$;
drop trigger if exists enforce_slot_capacity on public.booking_appointment;
create trigger enforce_slot_capacity
before insert or update of pickup_date, pickup_time on public.booking_appointment
for each row execute function private.enforce_slot_capacity();

create or replace function public.pickup_slot_availability(p_date date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare cap integer;
declare result jsonb;
begin
  if auth.uid() is null or public.current_app_role() is null then
    raise exception 'Active account required.';
  end if;
  cap := private.slot_capacity();
  select jsonb_agg(jsonb_build_object(
    'slot', s.slot, 'capacity', cap, 'booked', coalesce(b.booked, 0),
    'available', greatest(cap - coalesce(b.booked, 0), 0)) order by s.ord)
  into result
  from unnest(array['09:00-11:00', '11:00-13:00', '14:00-16:00', '16:00-18:00'])
    with ordinality as s(slot, ord)
  left join (
    select pickup_time, count(*) as booked from public.booking_appointment
    where pickup_date = p_date and booking_status not in ('cancelled', 'rejected')
    group by pickup_time
  ) b on b.pickup_time = s.slot;
  return result;
end;
$$;

-- 7. Booking with consent, payout choice and a quote valid for 7 days -------

create or replace function public.create_customer_pickup_booking(
  p_item_id uuid, p_pickup_address text, p_pickup_date date, p_pickup_time text,
  p_pickup_lat double precision, p_pickup_lng double precision,
  p_data_removal_confirmed boolean, p_factory_reset_allowed boolean,
  p_wipe_certificate_requested boolean, p_payout_method text,
  p_payout_account_name text default null, p_payout_account_ref text default null,
  p_payout_bank_name text default null
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare new_booking uuid;
declare account_ref text;
declare quoted_at timestamptz;
declare owner_id uuid;
begin
  if p_pickup_lat is null or p_pickup_lng is null or
      p_pickup_lat not between -90 and 90 or p_pickup_lng not between -180 and 180 then
    raise exception 'Select a valid pickup point on the map.';
  end if;
  if not coalesce(p_data_removal_confirmed, false) or
     not coalesce(p_factory_reset_allowed, false) then
    raise exception 'Confirm the data wipe consent before booking.';
  end if;
  account_ref := private.check_payout_details(p_payout_method,
    p_payout_account_name, p_payout_account_ref, p_payout_bank_name);
  -- Checks the customer, address, date, slot, device ownership and estimate.
  new_booking := private.create_customer_booking(
    p_item_id, p_pickup_address, p_pickup_date, p_pickup_time);
  select b.customer_id, a.appraised_at into owner_id, quoted_at
  from public.booking_appointment b
  join lateral (select pa.appraised_at from public.price_appraisal pa
    where pa.item_id = b.item_id order by pa.appraised_at desc limit 1) a on true
  where b.booking_id = new_booking;
  if quoted_at < now() - interval '7 days' then
    raise exception 'This estimate expired on %. Get a new estimate to book.',
      to_char((quoted_at + interval '7 days') at time zone 'Asia/Kuala_Lumpur', 'FMDD Mon YYYY');
  end if;
  update public.booking_appointment
  set pickup_lat = p_pickup_lat, pickup_lng = p_pickup_lng
  where booking_id = new_booking;
  insert into public.data_wipe_consent(booking_id, data_removal_confirmed,
    factory_reset_allowed, certificate_requested)
  values (new_booking, true, true, coalesce(p_wipe_certificate_requested, false));
  insert into public.buyback_payout(booking_id, customer_id, payout_method,
    account_name, account_ref, bank_name)
  values (new_booking, owner_id, p_payout_method,
    case when p_payout_method = 'cash' then null else trim(p_payout_account_name) end,
    account_ref,
    case when p_payout_method = 'bank_transfer' then trim(p_payout_bank_name) end);
  return new_booking;
end;
$$;

-- Older app builds booked without consent or a payout choice.
create or replace function public.create_customer_booking(
  p_item_id uuid, p_pickup_address text, p_pickup_date date, p_pickup_time text
)
returns uuid language plpgsql security invoker set search_path = '' as $$
begin
  raise exception 'Update the EcoCycle app: bookings now need data-wipe consent and a payout method.';
end;
$$;
create or replace function public.create_customer_booking_with_point(
  p_item_id uuid, p_pickup_address text, p_pickup_date date,
  p_pickup_time text, p_pickup_lat double precision, p_pickup_lng double precision
)
returns uuid language plpgsql security invoker set search_path = '' as $$
begin
  raise exception 'Update the EcoCycle app: bookings now need data-wipe consent and a payout method.';
end;
$$;

-- 8. Start the journey only on the pickup date ------------------------------
-- The old 3-argument version must go, or PostgREST cannot choose between it
-- and this one with an extra defaulted argument.
drop function if exists public.collector_advance_pickup(uuid, text, text);
create or replace function public.collector_advance_pickup(
  p_pickup_task_id uuid, p_next_status text, p_proof_image_url text default null,
  p_demo boolean default false
)
returns void language plpgsql security definer set search_path = '' as $$
declare previous_status text;
declare linked_booking uuid;
declare scheduled date;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select t.task_status, t.booking_id, b.pickup_date
  into previous_status, linked_booking, scheduled
  from public.pickup_task t
  join public.collector c on c.collector_id = t.collector_id
  join public.booking_appointment b on b.booking_id = t.booking_id
  where t.pickup_task_id = p_pickup_task_id and c.user_id = auth.uid()
  for update of t;
  if previous_status is null then raise exception 'Assigned task not found.'; end if;
  if p_next_status = 'arrived' then
    raise exception 'Update the app: arrival now needs a verified GPS reading.';
  end if;
  if p_proof_image_url is not null or
      not (previous_status = 'assigned' and p_next_status = 'en_route') then
    raise exception 'Complete pickup steps in order, then submit an inspection.';
  end if;
  -- Overdue pickups may still start; only early starts are blocked.
  if scheduled > private.kl_today() then
    if not coalesce(p_demo, false) then
      raise exception 'This pickup is on %. Start the journey on that day.',
        to_char(scheduled, 'FMDD Mon YYYY');
    elsif not private.demo_enabled() then
      raise exception 'Demo start is turned off on the server.';
    end if;
  end if;
  update public.pickup_task set task_status = 'en_route', started_at = now()
  where pickup_task_id = p_pickup_task_id;
  update public.booking_appointment set booking_status = 'en_route'
  where booking_id = linked_booking;
end;
$$;

-- 9. Handover code (Project 1 Figure 4.12) ----------------------------------
-- A 6-digit code is issued when the journey starts. Only the customer can
-- read it; the collector must type it in (plus the device serial or IMEI)
-- before the inspection can be submitted.
create table if not exists public.pickup_handover (
  pickup_task_id uuid primary key
    references public.pickup_task(pickup_task_id) on delete cascade,
  booking_id uuid not null unique
    references public.booking_appointment(booking_id) on delete cascade,
  handover_code text not null check (handover_code ~ '^[0-9]{6}$'),
  code_issued_at timestamptz not null default now(),
  failed_attempts smallint not null default 0 check (failed_attempts between 0 and 5),
  device_serial text check (device_serial is null or device_serial ~ '^[A-Z0-9-]{4,40}$'),
  verified_at timestamptz,
  verified_by uuid references public.profiles(id),
  verify_method text check (verify_method is null or verify_method in ('code', 'demo')),
  constraint pickup_handover_verified_record check (
    (verified_at is null and verified_by is null and verify_method is null) or
    (verified_at is not null and verified_by is not null and
      verify_method is not null and device_serial is not null)
  )
);
alter table public.pickup_handover enable row level security;
-- No direct table access: the code is read only through the customer RPC.
revoke all on public.pickup_handover from public, anon, authenticated;

-- gen_random_uuid() uses a strong random source; 8 hex digits give 32 bits.
create or replace function private.new_handover_code()
returns text language sql volatile set search_path = '' as $$
  select lpad(((('x' || left(replace(gen_random_uuid()::text, '-', ''), 8))::bit(32)
    ::bigint) % 1000000)::text, 6, '0');
$$;

create or replace function private.issue_handover_code()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.task_status in ('en_route', 'arrived') then
    insert into public.pickup_handover(pickup_task_id, booking_id, handover_code)
    values (new.pickup_task_id, new.booking_id, private.new_handover_code())
    on conflict (pickup_task_id) do nothing;
  end if;
  return null;
end;
$$;
drop trigger if exists issue_handover_code on public.pickup_task;
create trigger issue_handover_code after insert or update of task_status on public.pickup_task
for each row execute function private.issue_handover_code();

-- Pickups already on the way when this file runs.
insert into public.pickup_handover(pickup_task_id, booking_id, handover_code)
select t.pickup_task_id, t.booking_id, private.new_handover_code()
from public.pickup_task t where t.task_status in ('en_route', 'arrived')
on conflict (pickup_task_id) do nothing;

create or replace function public.customer_handover_codes()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'booking_id', h.booking_id,
    'handover_code', case when h.verified_at is null and
      t.task_status in ('en_route', 'arrived') then h.handover_code end,
    'attempts_left', 5 - h.failed_attempts,
    'verified_at', h.verified_at,
    'verify_method', h.verify_method,
    'device_serial', h.device_serial)), '[]'::jsonb)
  into result
  from public.pickup_handover h
  join public.pickup_task t on t.pickup_task_id = h.pickup_task_id
  join public.booking_appointment b on b.booking_id = h.booking_id
  join public.customer c on c.customer_id = b.customer_id
  where c.user_id = auth.uid();
  return result;
end;
$$;

create or replace function public.customer_refresh_handover_code(p_booking_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  update public.pickup_handover h
  set handover_code = private.new_handover_code(), code_issued_at = now(),
    failed_attempts = 0
  from public.pickup_task t, public.booking_appointment b, public.customer c
  where h.booking_id = p_booking_id and t.pickup_task_id = h.pickup_task_id
    and b.booking_id = h.booking_id and c.customer_id = b.customer_id
    and c.user_id = auth.uid() and h.verified_at is null
    and t.task_status in ('en_route', 'arrived');
  if not found then
    raise exception 'A new code is available only before the handover is verified.';
  end if;
end;
$$;

-- Wrong codes return a result instead of an error so the attempt counter is
-- saved. Five wrong codes lock the code until the customer issues a new one.
create or replace function public.collector_verify_handover(
  p_pickup_task_id uuid, p_code text, p_device_serial text,
  p_demo boolean default false
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare current_status text;
declare linked_booking uuid;
declare handover public.pickup_handover%rowtype;
declare serial text := upper(regexp_replace(coalesce(p_device_serial, ''), '\s', '', 'g'));
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select t.task_status, t.booking_id into current_status, linked_booking
  from public.pickup_task t join public.collector c on c.collector_id = t.collector_id
  where t.pickup_task_id = p_pickup_task_id and c.user_id = auth.uid()
  for update of t;
  if current_status is null then raise exception 'Assigned task not found.'; end if;
  select * into handover from public.pickup_handover
  where pickup_task_id = p_pickup_task_id for update;
  if handover.verified_at is not null then
    return jsonb_build_object('verified', true, 'verified_at', handover.verified_at,
      'verify_method', handover.verify_method, 'device_serial', handover.device_serial,
      'attempts_left', 5 - handover.failed_attempts);
  end if;
  if current_status <> 'arrived' then
    raise exception 'Mark arrival before verifying the handover.';
  end if;
  if handover.pickup_task_id is null then
    insert into public.pickup_handover(pickup_task_id, booking_id, handover_code)
    values (p_pickup_task_id, linked_booking, private.new_handover_code())
    returning * into handover;
  end if;
  if serial !~ '^[A-Z0-9-]{4,40}$' then
    raise exception 'Enter the device serial number or IMEI (4-40 letters or digits).';
  end if;
  if coalesce(p_demo, false) then
    if not private.demo_enabled() then
      raise exception 'Demo verification is turned off on the server.';
    end if;
    update public.pickup_handover set verified_at = now(), verified_by = auth.uid(),
      verify_method = 'demo', device_serial = serial
    where pickup_task_id = p_pickup_task_id returning * into handover;
  elsif handover.failed_attempts >= 5 then
    raise exception 'Too many wrong codes. Ask the customer to tap New code in the app.';
  elsif coalesce(trim(p_code), '') = handover.handover_code then
    update public.pickup_handover set verified_at = now(), verified_by = auth.uid(),
      verify_method = 'code', device_serial = serial
    where pickup_task_id = p_pickup_task_id returning * into handover;
  else
    update public.pickup_handover set failed_attempts = failed_attempts + 1
    where pickup_task_id = p_pickup_task_id returning * into handover;
    return jsonb_build_object('verified', false,
      'attempts_left', 5 - handover.failed_attempts);
  end if;
  return jsonb_build_object('verified', true, 'verified_at', handover.verified_at,
    'verify_method', handover.verify_method, 'device_serial', handover.device_serial,
    'attempts_left', 5 - handover.failed_attempts);
end;
$$;

-- The inspection needs a verified handover and the data-removal check.
create or replace function private.require_handover_before_inspection()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  -- The app inserts inspections only through collector_submit_inspection,
  -- as a signed-in collector. Trusted SQL Editor scripts (for example
  -- marketplace_demo_seed.sql) have no auth.uid() and are not checked.
  if auth.uid() is null then return new; end if;
  if not exists (select 1 from public.pickup_handover h
      where h.pickup_task_id = new.pickup_task_id and h.verified_at is not null) then
    raise exception 'Verify the customer''s handover code before the inspection.';
  end if;
  if coalesce(new.condition_answers->>'data_removal', '') not in
      ('customer_removed', 'reset_at_facility') then
    raise exception 'Record whether the customer removed their personal data.';
  end if;
  return new;
end;
$$;
drop trigger if exists require_handover_before_inspection on public.pickup_inspection;
create trigger require_handover_before_inspection
before insert on public.pickup_inspection
for each row execute function private.require_handover_before_inspection();

-- 10. Staff job list with handover, payout and data-wipe details -------------
-- Collectors never receive the customer's bank or DuitNow details.
create or replace function public.home_collection_jobs()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare actor_role public.app_role := public.current_app_role();
declare result jsonb;
begin
  if actor_role is null or actor_role not in ('admin', 'collector') then
    raise exception 'Active staff account required.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'booking_id', b.booking_id, 'customer_id', b.customer_id,
    'item_id', b.item_id, 'pickup_address', b.pickup_address,
    'pickup_lat', b.pickup_lat, 'pickup_lng', b.pickup_lng,
    'pickup_date', b.pickup_date, 'pickup_time', b.pickup_time,
    'booking_status', b.booking_status, 'created_at', b.created_at,
    'customer_name', p.display_name, 'customer_phone', p.phone,
    'device_name', trim(e.brand || ' ' || e.model || ' ' || e.capacity),
    'estimated_price', a.estimated_price, 'final_price', a.final_price,
    'pickup_task_id', t.pickup_task_id, 'collector_id', t.collector_id,
    'task_status', t.task_status, 'started_at', t.started_at,
    'completed_at', t.completed_at, 'proof_image_url', t.proof_image_url,
    'collector_name', cp.display_name,
    'inspection_status', i.offer_status, 'proposed_price', i.proposed_price,
    'inspection_report', i.inspection_report,
    'decline_reason', i.decline_reason,
    'process_rating', f.process_rating, 'collector_rating', f.collector_rating
  ) || jsonb_build_object(
    'handover_verified_at', h.verified_at, 'handover_method', h.verify_method,
    'device_serial', h.device_serial,
    'wipe_consented_at', w.consented_at,
    'wipe_certificate_requested', w.certificate_requested,
    'wipe_certified_at', w.certified_at,
    'payout_method', po.payout_method, 'payout_status', po.payout_status,
    'payout_amount', po.amount, 'payout_paid_at', po.paid_at,
    'payout_ref', po.payout_ref,
    'payout_account_name', case when actor_role = 'admin' then po.account_name end,
    'payout_account_ref', case when actor_role = 'admin' then po.account_ref end,
    'payout_bank_name', case when actor_role = 'admin' then po.bank_name end
  ) order by b.pickup_date desc, b.pickup_time, b.created_at desc), '[]'::jsonb)
  into result
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  join public.profiles p on p.id = c.user_id
  join public.e_waste_item e on e.item_id = b.item_id
  left join lateral (
    select pa.estimated_price, pa.final_price from public.price_appraisal pa
    where pa.item_id = b.item_id order by pa.appraised_at desc limit 1
  ) a on true
  left join public.pickup_task t on t.booking_id = b.booking_id
  left join public.collector col on col.collector_id = t.collector_id
  left join public.profiles cp on cp.id = col.user_id
  left join public.pickup_inspection i on i.booking_id = b.booking_id
  left join public.collection_feedback f on f.booking_id = b.booking_id
  left join public.pickup_handover h on h.pickup_task_id = t.pickup_task_id
  left join public.data_wipe_consent w on w.booking_id = b.booking_id
  left join public.buyback_payout po on po.booking_id = b.booking_id
  where actor_role = 'admin' or
    (actor_role = 'collector' and col.user_id = auth.uid());
  return result;
end;
$$;

-- 11. Grants and Realtime ---------------------------------------------------

-- Private helpers run only inside the functions and triggers above.
revoke execute on function private.kl_today(), private.ref_code(text, uuid),
  private.rm(numeric), private.visit_text(date, text), private.demo_enabled(),
  private.booking_people(uuid),
  private.notify(uuid, text, text, text, text, uuid, text),
  private.notify_admins(text, text, text, text, uuid, text),
  private.payout_method_text(text), private.notify_booking_created(),
  private.notify_booking_updated(), private.notify_task_assignment(),
  private.notify_offer_response(), private.exception_reason_text(text),
  private.exception_resolution_text(text), private.notify_exception_created(),
  private.notify_exception_updated(), private.notify_payment_created(),
  private.notify_order_updated(), private.queue_reminders(uuid),
  private.announcement_recipients(text), private.notify_wipe_certificate(),
  private.check_payout_details(text, text, text, text),
  private.sync_payout_with_offer(), private.sync_payout_with_booking(),
  private.copy_rebook_preferences(), private.notify_payout_updated(),
  private.slot_capacity(), private.enforce_slot_capacity(),
  private.new_handover_code(), private.issue_handover_code(),
  private.require_handover_before_inspection()
  from public, anon, authenticated;

revoke execute on function public.sync_my_notifications(),
  public.mark_notifications_read(uuid[]),
  public.admin_announcement_audience_count(text),
  public.admin_send_announcement(text, text, text, text),
  public.admin_delete_announcement(uuid),
  public.admin_set_notification_setting(text, boolean),
  public.accept_privacy_notice(text),
  public.admin_issue_wipe_certificate(uuid),
  public.collector_mark_cash_paid(uuid),
  public.admin_mark_payout_paid(uuid, text),
  public.pickup_slot_availability(date),
  public.create_customer_pickup_booking(uuid, text, date, text, double precision,
    double precision, boolean, boolean, boolean, text, text, text, text),
  public.collector_advance_pickup(uuid, text, text, boolean),
  public.customer_handover_codes(),
  public.customer_refresh_handover_code(uuid),
  public.collector_verify_handover(uuid, text, text, boolean),
  public.home_collection_jobs()
  from public, anon;
grant execute on function public.sync_my_notifications(),
  public.mark_notifications_read(uuid[]),
  public.admin_announcement_audience_count(text),
  public.admin_send_announcement(text, text, text, text),
  public.admin_delete_announcement(uuid),
  public.admin_set_notification_setting(text, boolean),
  public.accept_privacy_notice(text),
  public.admin_issue_wipe_certificate(uuid),
  public.collector_mark_cash_paid(uuid),
  public.admin_mark_payout_paid(uuid, text),
  public.pickup_slot_availability(date),
  public.create_customer_pickup_booking(uuid, text, date, text, double precision,
    double precision, boolean, boolean, boolean, text, text, text, text),
  public.collector_advance_pickup(uuid, text, text, boolean),
  public.customer_handover_codes(),
  public.customer_refresh_handover_code(uuid),
  public.collector_verify_handover(uuid, text, text, boolean),
  public.home_collection_jobs()
  to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
    and not exists (select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public'
        and tablename = 'notification') then
    alter publication supabase_realtime add table public.notification;
  end if;
end $$;

notify pgrst, 'reload schema';
commit;
