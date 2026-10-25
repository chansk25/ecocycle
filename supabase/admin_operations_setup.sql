-- Phases 4-6: admin operations, marketplace logistics and account privacy.
-- Run AFTER service_flow_setup.sql, as the LAST file. If an older file is
-- re-run later, run service_flow_setup.sql and then this file again.
-- Adds: audit log; user role/status management; editable pricing factors and
-- catalog; reports; security overview and demo switch; courier tracking;
-- return and refund requests; private documents bucket (PDF receipts, CSV
-- exports); self-service account deletion.
-- Every Project 1 section 4.2.2 attribute is kept; this file only adds.
-- Re-running is safe.
begin;

create schema if not exists private;

-- 1. Audit log ----------------------------------------------------------------

create table if not exists public.audit_log (
  audit_id bigint generated always as identity primary key,
  actor_id uuid references public.profiles(id) on delete set null,
  actor_role text,
  action text not null,
  target_type text not null,
  target_id text,
  summary text not null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists audit_log_created_idx on public.audit_log(created_at desc);
create index if not exists audit_log_target_idx on public.audit_log(target_type, target_id);
alter table public.audit_log enable row level security;
drop policy if exists "Admins read audit log" on public.audit_log;
create policy "Admins read audit log" on public.audit_log
for select to authenticated using (public.current_app_role() = 'admin'::public.app_role);
revoke all on public.audit_log from public, anon, authenticated;
grant select on public.audit_log to authenticated;

-- Records who did what. Best effort: an audit failure never blocks the action.
create or replace function private.audit(
  p_action text, p_target_type text, p_target_id text, p_summary text,
  p_details jsonb default '{}'::jsonb
)
returns void language plpgsql security definer set search_path = '' as $$
declare actor uuid := auth.uid();
begin
  insert into public.audit_log(actor_id, actor_role, action, target_type,
    target_id, summary, details)
  values (actor,
    coalesce((select p.role::text from public.profiles p where p.id = actor),
      case when actor is null then 'system' end),
    p_action, p_target_type, p_target_id, left(p_summary, 300),
    coalesce(p_details, '{}'::jsonb));
exception when others then
  raise warning 'EcoCycle audit skipped: %', sqlerrm;
end;
$$;

create or replace function private.is_admin_actor()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce(public.current_app_role() = 'admin'::public.app_role, false);
$$;

create or replace function private.audit_profile_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  -- Account deletion writes its own entry.
  if coalesce(current_setting('ecocycle.account_change', true), '') = 'self_delete' then
    return null;
  end if;
  if new.role is distinct from old.role then
    perform private.audit('user.role_changed', 'user', new.id::text,
      new.display_name || ': ' || old.role || ' to ' || new.role,
      jsonb_build_object('from', old.role, 'to', new.role));
  end if;
  if new.status is distinct from old.status then
    perform private.audit('user.status_changed', 'user', new.id::text,
      new.display_name || ': ' || old.status || ' to ' || new.status,
      jsonb_build_object('from', old.status, 'to', new.status));
  end if;
  return null;
end;
$$;
drop trigger if exists audit_profile_change on public.profiles;
create trigger audit_profile_change after update of role, status on public.profiles
for each row execute function private.audit_profile_change();

create or replace function private.audit_booking_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.booking_status is distinct from old.booking_status and private.is_admin_actor() then
    perform private.audit('booking.' || new.booking_status, 'booking',
      new.booking_id::text,
      private.ref_code('BK', new.booking_id) || ': ' || old.booking_status ||
        ' to ' || new.booking_status,
      jsonb_build_object('from', old.booking_status, 'to', new.booking_status));
  end if;
  return null;
end;
$$;
drop trigger if exists audit_booking_change on public.booking_appointment;
create trigger audit_booking_change after update of booking_status on public.booking_appointment
for each row execute function private.audit_booking_change();

create or replace function private.audit_task_assignment()
returns trigger language plpgsql security definer set search_path = '' as $$
declare collector_name text;
begin
  if tg_op = 'UPDATE' and new.collector_id is not distinct from old.collector_id then
    return null;
  end if;
  select p.display_name into collector_name from public.collector c
  join public.profiles p on p.id = c.user_id where c.collector_id = new.collector_id;
  perform private.audit(
    case when tg_op = 'INSERT' then 'pickup.assigned' else 'pickup.reassigned' end,
    'booking', new.booking_id::text,
    private.ref_code('BK', new.booking_id) || ' assigned to ' ||
      coalesce(collector_name, 'a collector'),
    jsonb_build_object('collector_id', new.collector_id));
  return null;
end;
$$;
drop trigger if exists audit_task_assignment on public.pickup_task;
create trigger audit_task_assignment after insert or update of collector_id on public.pickup_task
for each row execute function private.audit_task_assignment();

create or replace function private.audit_payout_paid()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.payout_status = 'paid' and old.payout_status is distinct from 'paid' then
    perform private.audit('payout.paid', 'booking', new.booking_id::text,
      private.ref_code('BK', new.booking_id) || ': ' || private.rm(new.amount) ||
        ' paid by ' || private.payout_method_text(new.payout_method),
      jsonb_build_object('method', new.payout_method, 'amount', new.amount,
        'reference', new.payout_ref));
  end if;
  return null;
end;
$$;
drop trigger if exists audit_payout_paid on public.buyback_payout;
create trigger audit_payout_paid after update of payout_status on public.buyback_payout
for each row execute function private.audit_payout_paid();

create or replace function private.audit_wipe_certificate()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.certified_at is not null and old.certified_at is null then
    perform private.audit('wipe.certified', 'booking', new.booking_id::text,
      private.ref_code('BK', new.booking_id) || ': data wipe certificate issued');
  end if;
  return null;
end;
$$;
drop trigger if exists audit_wipe_certificate on public.data_wipe_consent;
create trigger audit_wipe_certificate after update of certified_at on public.data_wipe_consent
for each row execute function private.audit_wipe_certificate();

create or replace function private.audit_exception_resolved()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.case_status = 'closed' and old.case_status is distinct from 'closed'
     and new.resolved_by is not null then
    perform private.audit('exception.resolved', 'booking', new.booking_id::text,
      private.ref_code('BK', new.booking_id) || ': ' ||
        private.exception_resolution_text(new.resolution),
      jsonb_build_object('resolution', new.resolution, 'note', new.admin_note));
  end if;
  return null;
end;
$$;
drop trigger if exists audit_exception_resolved on public.pickup_exception;
create trigger audit_exception_resolved after update of case_status on public.pickup_exception
for each row execute function private.audit_exception_resolved();

create or replace function private.audit_announcement()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    perform private.audit('notice.sent', 'announcement', new.announcement_id::text,
      'Notice sent: ' || new.title, jsonb_build_object('audience', new.audience));
  else
    perform private.audit('notice.deleted', 'announcement', old.announcement_id::text,
      'Notice deleted: ' || old.title,
      jsonb_build_object('recipients', old.recipient_count));
  end if;
  return null;
end;
$$;
drop trigger if exists audit_announcement on public.announcement;
create trigger audit_announcement after insert or delete on public.announcement
for each row execute function private.audit_announcement();

create or replace function private.audit_notification_setting()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.enabled is distinct from old.enabled then
    perform private.audit('setting.notification', 'setting', new.event_key,
      new.label || ' turned ' || case when new.enabled then 'on' else 'off' end);
  end if;
  return null;
end;
$$;
drop trigger if exists audit_notification_setting on public.notification_setting;
create trigger audit_notification_setting after update of enabled on public.notification_setting
for each row execute function private.audit_notification_setting();

create or replace function private.audit_app_setting()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    if new.enabled is not distinct from old.enabled then return null; end if;
  end if;
  perform private.audit('setting.' || new.setting_key, 'setting', new.setting_key,
    new.setting_key || ' turned ' || case when new.enabled then 'on' else 'off' end);
  return null;
end;
$$;
drop trigger if exists audit_app_setting on private.app_setting;
create trigger audit_app_setting after insert or update of enabled on private.app_setting
for each row execute function private.audit_app_setting();

-- 2. User roles and account status --------------------------------------------

alter table public.profiles add column if not exists deleted_at timestamptz;

-- Same rule as auth_setup.sql, plus one exception: delete_my_account() may
-- deactivate the caller's own profile.
create or replace function public.prevent_profile_role_escalation()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.id is distinct from old.id then
    raise exception 'Profile identity cannot be changed.';
  end if;
  -- SQL Editor and trusted service-role administration have no auth.uid().
  if auth.uid() is not null
     and public.current_app_role() is distinct from 'admin'::public.app_role
     and coalesce(current_setting('ecocycle.account_change', true), '') <> 'self_delete'
     and (old.role is distinct from new.role
       or old.status is distinct from new.status
       or old.reward_points is distinct from new.reward_points) then
    raise exception 'Account permissions and reward balances require administrator access.';
  end if;
  return new;
end;
$$;

create or replace function private.has_open_work(p_user_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
begin
  if exists (select 1 from public.pickup_task t
      join public.collector c on c.collector_id = t.collector_id
      where c.user_id = p_user_id
        and t.task_status in ('assigned', 'en_route', 'arrived',
          'awaiting_customer', 'exception_review')) then
    return 'This collector still has active pickups. Reassign them first.';
  end if;
  if exists (select 1 from public.booking_appointment b
      join public.customer c on c.customer_id = b.customer_id
      where c.user_id = p_user_id
        and b.booking_status not in ('completed', 'cancelled', 'rejected')) then
    return 'This account has an open pickup booking.';
  end if;
  if exists (select 1 from public.orders o
      join public.customer c on c.customer_id = o.customer_id
      where c.user_id = p_user_id and o.order_status in ('processing', 'shipped')) then
    return 'This account has a marketplace order that is not delivered yet.';
  end if;
  return null;
end;
$$;

create or replace function public.admin_set_user_role(p_user_id uuid, p_role text)
returns void language plpgsql security definer set search_path = '' as $$
declare current_role_value text;
declare current_status text;
declare deleted timestamptz;
declare blocker text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_role is null or p_role not in ('customer', 'collector', 'admin') then
    raise exception 'Choose customer, collector or admin.';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'You cannot change your own role.';
  end if;
  -- One admin-access change at a time, so two admins cannot remove each
  -- other at the same moment and leave no active admin.
  perform pg_advisory_xact_lock(hashtext('ecocycle.admin_access'));
  select role::text, status, deleted_at into current_role_value, current_status, deleted
  from public.profiles where id = p_user_id for update;
  if current_role_value is null then raise exception 'Account not found.'; end if;
  if deleted is not null then raise exception 'This account was deleted by its owner.'; end if;
  if current_role_value = p_role then return; end if;
  if current_role_value = 'admin' and not exists (select 1 from public.profiles
      where role = 'admin' and status = 'active' and id <> p_user_id) then
    raise exception 'Keep at least one active admin.';
  end if;
  blocker := private.has_open_work(p_user_id);
  if blocker is not null then raise exception '%', blocker; end if;
  update public.profiles set role = p_role::public.app_role where id = p_user_id;
  -- Staff rows are kept for history; mark the old one as no longer in use.
  update public.admin set status = case when p_role = 'admin' then 'active' else 'inactive' end
  where user_id = p_user_id;
  if current_role_value = 'collector' then
    update public.collector set availability_status = 'unavailable' where user_id = p_user_id;
  end if;
end;
$$;

create or replace function public.admin_set_user_status(p_user_id uuid, p_active boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare current_role_value text;
declare current_status text;
declare deleted timestamptz;
declare blocker text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_active is null then raise exception 'Choose active or inactive.'; end if;
  if p_user_id = auth.uid() then
    raise exception 'You cannot deactivate your own account.';
  end if;
  perform pg_advisory_xact_lock(hashtext('ecocycle.admin_access'));
  select role::text, status, deleted_at into current_role_value, current_status, deleted
  from public.profiles where id = p_user_id for update;
  if current_role_value is null then raise exception 'Account not found.'; end if;
  if deleted is not null then
    raise exception 'This account was deleted by its owner and cannot be reactivated.';
  end if;
  if (current_status = 'active') = p_active then return; end if;
  if not p_active then
    if current_role_value = 'admin' and not exists (select 1 from public.profiles
        where role = 'admin' and status = 'active' and id <> p_user_id) then
      raise exception 'Keep at least one active admin.';
    end if;
    blocker := private.has_open_work(p_user_id);
    if blocker is not null then raise exception '%', blocker; end if;
  end if;
  update public.profiles
  set status = case when p_active then 'active' else 'inactive' end
  where id = p_user_id;
  update public.admin
  set status = case when p_active and current_role_value = 'admin' then 'active' else 'inactive' end
  where user_id = p_user_id;
  if not p_active then
    update public.collector set availability_status = 'unavailable' where user_id = p_user_id;
  end if;
end;
$$;

-- 3. Self-service account deletion (PDPA) ----------------------------------------
-- Transaction records (bookings, orders, payouts) are kept for legal and
-- accounting purposes; personal profile details are erased. The Supabase Auth
-- row cannot be deleted (customer records reference it), so its email, phone,
-- metadata, password, identities and sessions are cleared and it is banned.

-- An Auth email change is copied to the profile, except for deleted accounts.
create or replace function public.sync_profile_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.profiles set email = new.email
  where id = new.id and deleted_at is null;
  return new;
end;
$$;

create or replace function private.account_deletion_blocker(p_user_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare blocker text;
begin
  blocker := private.has_open_work(p_user_id);
  if blocker is null and exists (select 1 from public.buyback_payout p
      join public.customer c on c.customer_id = p.customer_id
      where c.user_id = p_user_id and p.payout_status = 'pending') then
    blocker := 'A buyback payout to you is still pending.';
  end if;
  if blocker is null and exists (select 1 from public.return_request r
      join public.customer c on c.customer_id = r.customer_id
      where c.user_id = p_user_id and r.status in ('requested', 'approved')) then
    blocker := 'A return or refund request is still open.';
  end if;
  -- A Stripe payment link that can still be paid would create an order for
  -- an erased account.
  if blocker is null and exists (select 1 from public.marketplace_checkout ch
      join public.customer c on c.customer_id = ch.customer_id
      where c.user_id = p_user_id and ch.checkout_status in ('creating', 'open')
        and ch.expires_at > now()) then
    blocker := 'A marketplace checkout is still open (pay or cancel it).';
  end if;
  return case when blocker is null then null
    else blocker || ' Finish it before deleting your account.' end;
end;
$$;

-- Lets the app explain a refusal before it removes the profile photo.
create or replace function public.my_account_deletion_blocker()
returns text language plpgsql stable security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    return 'Only an active customer account can be deleted here.';
  end if;
  return private.account_deletion_blocker(auth.uid());
end;
$$;

-- Returns whether the Auth login was closed too. If the project does not allow
-- it, the profile is still erased and the audit entry says so.
drop function if exists public.delete_my_account();
create function public.delete_my_account()
returns boolean language plpgsql security definer set search_path = '' as $$
declare me uuid := auth.uid();
declare my_role text;
declare blocker text;
declare login_closed boolean := false;
begin
  if me is null then raise exception 'Authentication required.'; end if;
  select role::text into my_role from public.profiles
  where id = me and status = 'active' and deleted_at is null for update;
  if my_role is null then raise exception 'Active account required.'; end if;
  if my_role <> 'customer' then
    raise exception 'Staff accounts are closed by an admin.';
  end if;
  blocker := private.account_deletion_blocker(me);
  if blocker is not null then raise exception '%', blocker; end if;
  perform set_config('ecocycle.account_change', 'self_delete', true);
  update public.profiles
  set display_name = 'Deleted user', phone = null, address = null,
    avatar_path = null, email = null, status = 'inactive', deleted_at = now(),
    privacy_notice_version = null, privacy_accepted_at = null
  where id = me;
  update public.customer
  set default_address = null, preferred_contact = null, pickup_lat = null,
    pickup_lng = null, customer_status = 'inactive'
  where user_id = me;
  delete from public.notification where recipient_id = me;
  begin
    update auth.users
    set email = 'deleted+' || me::text || '@deleted.invalid', phone = null,
      raw_user_meta_data = '{}'::jsonb, encrypted_password = '',
      banned_until = 'infinity', updated_at = now()
    where id = me;
    delete from auth.identities where user_id = me;
    delete from auth.sessions where user_id = me;
    login_closed := true;
  exception when others then
    raise warning 'EcoCycle could not close the Auth login: %', sqlerrm;
  end;
  perform private.audit('user.account_deleted', 'user', me::text,
    'Customer deleted their own account' ||
      case when login_closed then '' else ' (Auth login still open)' end,
    jsonb_build_object('login_closed', login_closed));
  perform set_config('ecocycle.account_change', '', true);
  return login_closed;
end;
$$;

-- 4. Pricing rules and catalog ---------------------------------------------------

drop policy if exists "Admins read condition rules" on public.appraisal_condition_rule;
create policy "Admins read condition rules" on public.appraisal_condition_rule
for select to authenticated using (public.current_app_role() = 'admin'::public.app_role);
grant select on public.appraisal_condition_rule to authenticated;
drop policy if exists "Admins read whole catalog" on public.appraisal_price_reference;
create policy "Admins read whole catalog" on public.appraisal_price_reference
for select to authenticated using (public.current_app_role() = 'admin'::public.app_role);

-- New quotes use the changed factor at once; saved quotes keep the factors
-- recorded in their calculation_breakdown.
create or replace function public.admin_set_condition_factor(
  p_condition_key text, p_answer_key text, p_factor numeric
)
returns void language plpgsql security definer set search_path = '' as $$
declare old_factor numeric;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_factor is null or p_factor < 0.01 or p_factor > 1 then
    raise exception 'Enter a factor between 0.01 and 1.00.';
  end if;
  select factor into old_factor from public.appraisal_condition_rule
  where rule_version = 2 and condition_key = p_condition_key
    and answer_key = p_answer_key for update;
  if old_factor is null then raise exception 'Pricing rule not found.'; end if;
  update public.appraisal_condition_rule set factor = round(p_factor, 3)
  where rule_version = 2 and condition_key = p_condition_key
    and answer_key = p_answer_key;
  perform private.audit('pricing.factor_changed', 'pricing_rule',
    p_condition_key || '=' || p_answer_key,
    p_condition_key || ' / ' || p_answer_key || ': ' || old_factor || ' to ' ||
      round(p_factor, 3),
    jsonb_build_object('from', old_factor, 'to', round(p_factor, 3)));
end;
$$;

create or replace function public.admin_update_price_reference(
  p_reference_id integer, p_trade_in_reference_rm numeric, p_active boolean
)
returns void language plpgsql security definer set search_path = '' as $$
declare old_row public.appraisal_price_reference%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_trade_in_reference_rm is null or p_trade_in_reference_rm < 0
     or p_trade_in_reference_rm > 99999 then
    raise exception 'Enter a reference price between RM 0 and RM 99,999.';
  end if;
  if p_active is null then raise exception 'Choose whether the model is offered.'; end if;
  select * into old_row from public.appraisal_price_reference
  where reference_id = p_reference_id for update;
  if old_row.reference_id is null then raise exception 'Catalog entry not found.'; end if;
  update public.appraisal_price_reference
  set trade_in_reference_rm = round(p_trade_in_reference_rm, 2), active = p_active
  where reference_id = p_reference_id;
  perform private.audit('pricing.reference_changed', 'price_reference',
    p_reference_id::text,
    old_row.brand || ' ' || old_row.model || ' ' || old_row.capacity || ': ' ||
      private.rm(old_row.trade_in_reference_rm) || ' to ' ||
      private.rm(p_trade_in_reference_rm) ||
      case when old_row.active is distinct from p_active
        then case when p_active then ', offered again' else ', no longer offered' end
        else '' end,
    jsonb_build_object('from', old_row.trade_in_reference_rm,
      'to', p_trade_in_reference_rm, 'active', p_active));
end;
$$;

-- 5. Marketplace courier tracking -------------------------------------------------

alter table public.orders add column if not exists courier_name text;
alter table public.orders add column if not exists tracking_no text;
alter table public.orders drop constraint if exists orders_order_status_check;
alter table public.orders add constraint orders_order_status_check check (
  order_status in ('processing', 'shipped', 'completed', 'cancelled', 'refunded'));
alter table public.orders drop constraint if exists orders_tracking_valid;
alter table public.orders add constraint orders_tracking_valid check (
  (courier_name is null or length(trim(courier_name)) between 2 and 60) and
  (tracking_no is null or length(trim(tracking_no)) between 4 and 60));

create table if not exists public.return_request (
  return_id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(order_id),
  customer_id uuid not null references public.customer(customer_id),
  request_type text not null check (request_type in ('cancel', 'return')),
  reason_code text not null check (reason_code in ('changed_mind',
    'not_as_described', 'defective', 'damaged_in_delivery', 'other')),
  details text not null check (length(trim(details)) between 10 and 1000),
  status text not null default 'requested'
    check (status in ('requested', 'approved', 'rejected', 'refunded')),
  admin_note text check (admin_note is null or length(admin_note) <= 500),
  decided_by uuid references public.profiles(id),
  decided_at timestamptz,
  refund_amount numeric(10,2) check (refund_amount is null or refund_amount > 0),
  refund_ref text check (refund_ref is null or length(trim(refund_ref)) between 4 and 100),
  refunded_at timestamptz,
  requested_at timestamptz not null default now(),
  constraint return_request_refund_record check (
    (status = 'refunded') = (refund_ref is not null and refunded_at is not null
      and refund_amount is not null))
);
-- A declined cancellation must not block a later return, so the limit is one
-- request of each type per order.
alter table public.return_request drop constraint if exists return_request_order_id_key;
create unique index if not exists return_request_order_type_idx
  on public.return_request(order_id, request_type);
alter table public.return_request enable row level security;
drop policy if exists "Owners and admins read return requests" on public.return_request;
create policy "Owners and admins read return requests" on public.return_request
for select to authenticated using (
  public.current_app_role() = 'admin'::public.app_role or
  customer_id in (select c.customer_id from public.customer c where c.user_id = auth.uid())
);
revoke all on public.return_request from public, anon, authenticated;
grant select on public.return_request to authenticated;

create or replace function private.open_return_exists(p_order_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.return_request
    where order_id = p_order_id and status in ('requested', 'approved'));
$$;

create or replace function public.admin_ship_marketplace_order(
  p_order_id uuid, p_courier text, p_tracking_no text
)
returns void language plpgsql security definer set search_path = '' as $$
declare current_status text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_courier is null or length(trim(p_courier)) not between 2 and 60 then
    raise exception 'Enter the courier name.';
  end if;
  if p_tracking_no is null or length(trim(p_tracking_no)) not between 4 and 60 then
    raise exception 'Enter the tracking number (4-60 characters).';
  end if;
  select order_status into current_status from public.orders
  where order_id = p_order_id for update;
  if current_status is null then raise exception 'Order not found.'; end if;
  if current_status <> 'processing' then
    raise exception 'Only a processing order can be shipped.';
  end if;
  if private.open_return_exists(p_order_id) then
    raise exception 'The customer asked to cancel this order. Decide the request first.';
  end if;
  update public.orders set order_status = 'shipped', shipped_at = now(),
    courier_name = trim(p_courier), tracking_no = upper(trim(p_tracking_no))
  where order_id = p_order_id;
end;
$$;

-- Shipping now needs a courier and tracking number (function above).
create or replace function public.admin_advance_marketplace_order(
  p_order_id uuid, p_next_status text
)
returns void language plpgsql security definer set search_path = '' as $$
declare previous text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_next_status = 'shipped' then
    raise exception 'Update the app: shipping needs a courier and tracking number.';
  end if;
  select order_status into previous from public.orders
  where order_id = p_order_id for update;
  if not (previous = 'shipped' and p_next_status = 'completed') then
    raise exception 'Order status must progress from processing to shipped to completed.';
  end if;
  update public.orders set order_status = 'completed', completed_at = now()
  where order_id = p_order_id;
end;
$$;

create or replace function private.audit_order_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.order_status is distinct from old.order_status then
    perform private.audit('order.' || new.order_status, 'order', new.order_id::text,
      private.ref_code('ORD', new.order_id) || ': ' || old.order_status || ' to ' ||
        new.order_status ||
        case when new.order_status = 'shipped'
          then ' (' || coalesce(new.courier_name, '') || ' ' ||
            coalesce(new.tracking_no, '') || ')' else '' end,
      jsonb_build_object('from', old.order_status, 'to', new.order_status,
        'courier', new.courier_name, 'tracking_no', new.tracking_no));
  end if;
  return null;
end;
$$;
drop trigger if exists audit_order_change on public.orders;
create trigger audit_order_change after update of order_status on public.orders
for each row execute function private.audit_order_change();

-- Shipping notifications now include the courier and tracking number.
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
        order_ref || ' is on its way' ||
          case when new.courier_name is not null
            then ' with ' || new.courier_name || ', tracking ' ||
              coalesce(new.tracking_no, '-') else '' end || '.',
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

-- 6. Returns and refunds (Project 1 Figure 4.27) -----------------------------------

insert into public.notification_setting(event_key, category, audience, label) values
  ('return_update', 'market', 'customer', 'Return or refund update'),
  ('admin_return_requested', 'market', 'admin', 'Return or cancellation requested')
on conflict (event_key) do update set category = excluded.category,
  audience = excluded.audience, label = excluded.label;

-- Before shipping a customer may cancel; after delivery they may return the
-- device within 7 days. Both are full refunds once an admin approves.
create or replace function public.customer_request_return(
  p_order_id uuid, p_reason_code text, p_details text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare target public.orders%rowtype;
declare owner_id uuid;
declare kind text;
declare new_id uuid;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  if p_reason_code is null or p_reason_code not in ('changed_mind',
      'not_as_described', 'defective', 'damaged_in_delivery', 'other') then
    raise exception 'Choose a reason.';
  end if;
  if p_details is null or length(trim(p_details)) not between 10 and 1000 then
    raise exception 'Describe the problem (10-1000 characters).';
  end if;
  select c.customer_id into owner_id from public.customer c where c.user_id = auth.uid();
  select o.* into target from public.orders o
  where o.order_id = p_order_id and o.customer_id = owner_id for update;
  if target.order_id is null then raise exception 'Order not found.'; end if;
  if not exists (select 1 from public.payment where order_id = p_order_id
      and payment_status = 'paid') then
    raise exception 'Only a paid order can be refunded.';
  end if;
  if private.open_return_exists(p_order_id) then
    raise exception 'A request for this order is still open.';
  end if;
  if target.order_status = 'processing' then
    kind := 'cancel';
  elsif target.order_status = 'completed' and target.completed_at >= now() - interval '7 days' then
    kind := 'return';
  elsif target.order_status = 'shipped' then
    raise exception 'The order is on its way. Request a return after it is delivered.';
  else
    raise exception 'Returns are accepted within 7 days of delivery.';
  end if;
  insert into public.return_request(order_id, customer_id, request_type,
    reason_code, details)
  values (p_order_id, owner_id, kind, p_reason_code, trim(p_details))
  returning return_id into new_id;
  return new_id;
exception when unique_violation then
  raise exception 'You already sent this request for this order.';
end;
$$;

create or replace function public.admin_decide_return(
  p_return_id uuid, p_approve boolean, p_note text default null
)
returns void language plpgsql security definer set search_path = '' as $$
declare current_status text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_approve is null then raise exception 'Choose approve or reject.'; end if;
  if not p_approve and (p_note is null or length(trim(p_note)) not between 5 and 500) then
    raise exception 'Give the customer a reason (5-500 characters).';
  end if;
  select status into current_status from public.return_request
  where return_id = p_return_id for update;
  if current_status is null then raise exception 'Request not found.'; end if;
  if current_status <> 'requested' then
    raise exception 'This request was already decided.';
  end if;
  update public.return_request
  set status = case when p_approve then 'approved' else 'rejected' end,
    admin_note = nullif(trim(coalesce(p_note, '')), ''),
    decided_by = auth.uid(), decided_at = now()
  where return_id = p_return_id;
end;
$$;

-- Records a full refund. The money itself moves in Stripe: either the
-- marketplace-refund Edge Function or an admin in the Stripe Dashboard.
create or replace function private.complete_refund(p_return_id uuid, p_refund_ref text)
returns void language plpgsql security definer set search_path = '' as $$
declare request public.return_request%rowtype;
declare paid numeric;
begin
  select * into request from public.return_request
  where return_id = p_return_id for update;
  if request.return_id is null then raise exception 'Request not found.'; end if;
  if request.status = 'refunded' then return; end if;
  if request.status <> 'approved' then
    raise exception 'Approve the request before refunding.';
  end if;
  if p_refund_ref is null or length(trim(p_refund_ref)) not between 4 and 100 then
    raise exception 'Enter the refund reference (4-100 characters).';
  end if;
  select amount into paid from public.payment
  where order_id = request.order_id and payment_status = 'paid' for update;
  if paid is null then raise exception 'No paid payment found for this order.'; end if;
  update public.payment set payment_status = 'refunded'
  where order_id = request.order_id;
  update public.orders set order_status = 'refunded' where order_id = request.order_id;
  -- One listing is one physical device and order_item allows a product to
  -- be sold once, so a refunded device is withdrawn rather than relisted.
  update public.marketplace_product p
  set product_status = 'archived', stock_quantity = 1, updated_at = now()
  from public.order_item oi
  where oi.order_id = request.order_id and p.product_id = oi.product_id;
  update public.return_request
  set status = 'refunded', refund_amount = paid, refund_ref = trim(p_refund_ref),
    refunded_at = now()
  where return_id = p_return_id;
end;
$$;

-- One listing is one physical device and order_item lets a product be sold
-- once, so a refunded (archived) device that was sold before cannot be listed
-- again: the next payment could not be turned into an order.
create or replace function private.prevent_sold_product_relisting()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.product_status in ('available', 'reserved')
     and old.product_status not in ('available', 'reserved')
     and exists (select 1 from public.order_item oi
       where oi.product_id = new.product_id) then
    raise exception 'This device was sold before and cannot be listed again.';
  end if;
  return new;
end;
$$;
drop trigger if exists prevent_sold_product_relisting on public.marketplace_product;
create trigger prevent_sold_product_relisting
before update of product_status on public.marketplace_product
for each row execute function private.prevent_sold_product_relisting();

create or replace function public.marketplace_complete_refund(
  p_return_id uuid, p_refund_ref text, p_amount_cents integer
)
returns void language plpgsql security definer set search_path = '' as $$
declare paid numeric;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  select pay.amount into paid from public.return_request r
  join public.payment pay on pay.order_id = r.order_id
  where r.return_id = p_return_id;
  if paid is null then raise exception 'No paid payment found for this request.'; end if;
  if p_amount_cents is distinct from (paid * 100)::integer then
    raise exception 'Stripe refund amount does not match the payment.';
  end if;
  perform private.complete_refund(p_return_id, p_refund_ref);
end;
$$;

create or replace function public.admin_record_manual_refund(
  p_return_id uuid, p_reference text
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  perform private.complete_refund(p_return_id, p_reference);
end;
$$;

create or replace function private.notify_return_change()
returns trigger language plpgsql security definer set search_path = '' as $$
declare buyer uuid;
declare order_ref text;
begin
  begin
    select c.user_id into buyer from public.customer c
    where c.customer_id = new.customer_id;
    order_ref := private.ref_code('ORD', new.order_id);
    if tg_op = 'INSERT' then
      perform private.notify_admins('admin_return_requested',
        case when new.request_type = 'cancel' then 'Cancellation requested'
          else 'Return requested' end,
        order_ref || ': ' || replace(new.reason_code, '_', ' ') || '. Review it in Orders.',
        'order', new.order_id, 'admin_return_requested:' || new.return_id);
      perform private.audit('return.requested', 'order', new.order_id::text,
        order_ref || ': ' || new.request_type || ' requested (' || new.reason_code || ')');
    elsif new.status is distinct from old.status then
      perform private.notify(buyer, 'return_update',
        case new.status
          when 'approved' then 'Refund approved'
          when 'rejected' then 'Request declined'
          when 'refunded' then 'Refund sent'
          else 'Request updated' end,
        case new.status
          when 'approved' then order_ref || ': your request was approved. The refund is being processed.'
          when 'rejected' then order_ref || ': your request was declined' ||
            coalesce(' (' || new.admin_note || ')', '') || '.'
          when 'refunded' then private.rm(new.refund_amount) || ' for ' || order_ref ||
            ' was refunded to your original payment method. Reference ' || new.refund_ref || '.'
          else order_ref || ' was updated.' end,
        'order', new.order_id, 'return_update:' || new.return_id || ':' || new.status);
      perform private.audit('return.' || new.status, 'order', new.order_id::text,
        order_ref || ': request ' || new.status ||
          case when new.status = 'refunded' then ' ' || private.rm(new.refund_amount) else '' end,
        jsonb_build_object('note', new.admin_note, 'refund_ref', new.refund_ref));
    end if;
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;
drop trigger if exists notify_return_change on public.return_request;
create trigger notify_return_change after insert or update of status on public.return_request
for each row execute function private.notify_return_change();

-- 7. Private documents bucket: PDF receipts and CSV exports -------------------------

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('ecocycle-documents', 'ecocycle-documents', false, 5242880,
  array['application/pdf', 'text/csv'])
on conflict (id) do nothing;
drop policy if exists "Users write own documents" on storage.objects;
create policy "Users write own documents" on storage.objects
for insert to authenticated with check (
  bucket_id = 'ecocycle-documents'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.current_app_role() is not null
);
drop policy if exists "Users update own documents" on storage.objects;
create policy "Users update own documents" on storage.objects
for update to authenticated using (
  bucket_id = 'ecocycle-documents'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.current_app_role() is not null
);
drop policy if exists "Users read own documents" on storage.objects;
create policy "Users read own documents" on storage.objects
for select to authenticated using (
  bucket_id = 'ecocycle-documents'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.current_app_role() is not null
);
drop policy if exists "Users delete own documents" on storage.objects;
create policy "Users delete own documents" on storage.objects
for delete to authenticated using (
  bucket_id = 'ecocycle-documents'
  and (storage.foldername(name))[1] = auth.uid()::text
  and public.current_app_role() is not null
);

-- 8. Reports -----------------------------------------------------------------------

create or replace function private.check_report_period(p_from date, p_to date)
returns void language plpgsql immutable set search_path = '' as $$
begin
  if p_from is null or p_to is null or p_from > p_to then
    raise exception 'Choose a start date on or before the end date.';
  end if;
  if p_to - p_from > 366 then
    raise exception 'Choose a period of at most one year.';
  end if;
end;
$$;

-- Dates are Malaysia calendar days, inclusive.
create or replace function public.admin_report_summary(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare start_at timestamptz;
declare end_at timestamptz;
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  perform private.check_report_period(p_from, p_to);
  start_at := p_from::timestamp at time zone 'Asia/Kuala_Lumpur';
  end_at := (p_to + 1)::timestamp at time zone 'Asia/Kuala_Lumpur';
  select jsonb_build_object(
    'bookings', (select count(*) from public.booking_appointment
      where created_at >= start_at and created_at < end_at),
    'bookings_by_status', (select coalesce(jsonb_object_agg(booking_status, n), '{}'::jsonb)
      from (select booking_status, count(*) as n from public.booking_appointment
        where created_at >= start_at and created_at < end_at
        group by booking_status) s),
    'collections_completed', (select count(*) from public.pickup_task
      where task_status = 'completed' and completed_at >= start_at and completed_at < end_at),
    'buyback_value', (select coalesce(sum(i.proposed_price), 0) from public.pickup_inspection i
      where i.offer_status = 'accepted' and i.responded_at >= start_at and i.responded_at < end_at),
    'payouts_paid_count', (select count(*) from public.buyback_payout
      where payout_status = 'paid' and paid_at >= start_at and paid_at < end_at),
    'payouts_paid_amount', (select coalesce(sum(amount), 0) from public.buyback_payout
      where payout_status = 'paid' and paid_at >= start_at and paid_at < end_at),
    'payouts_pending_count', (select count(*) from public.buyback_payout
      where payout_status = 'pending'),
    'payouts_pending_amount', (select coalesce(sum(amount), 0) from public.buyback_payout
      where payout_status = 'pending'),
    'visit_exceptions', (select count(*) from public.pickup_exception
      where reported_at >= start_at and reported_at < end_at),
    'orders', (select count(*) from public.orders
      where created_at >= start_at and created_at < end_at),
    'revenue', (select coalesce(sum(amount), 0) from public.payment
      where paid_at >= start_at and paid_at < end_at),
    'refunds_count', (select count(*) from public.return_request
      where status = 'refunded' and refunded_at >= start_at and refunded_at < end_at),
    'refunds_amount', (select coalesce(sum(refund_amount), 0) from public.return_request
      where status = 'refunded' and refunded_at >= start_at and refunded_at < end_at),
    'new_customers', (select count(*) from public.profiles
      where role = 'customer' and created_at >= start_at and created_at < end_at),
    'avg_process_rating', (select round(avg(process_rating), 2) from public.collection_feedback
      where created_at >= start_at and created_at < end_at),
    'avg_collector_rating', (select round(avg(collector_rating), 2) from public.collection_feedback
      where created_at >= start_at and created_at < end_at)
  ) into result;
  return result;
end;
$$;

-- Rows for CSV export. Payout account numbers are left out on purpose.
create or replace function public.admin_report_rows(p_kind text, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare start_at timestamptz;
declare end_at timestamptz;
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  perform private.check_report_period(p_from, p_to);
  start_at := p_from::timestamp at time zone 'Asia/Kuala_Lumpur';
  end_at := (p_to + 1)::timestamp at time zone 'Asia/Kuala_Lumpur';
  if p_kind = 'bookings' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'reference', private.ref_code('BK', b.booking_id),
      'created_at', b.created_at, 'customer', p.display_name,
      'device', trim(e.brand || ' ' || e.model || ' ' || e.capacity),
      'pickup_date', b.pickup_date, 'pickup_time', b.pickup_time,
      'status', b.booking_status, 'collector', cp.display_name,
      'estimated_price', a.estimated_price, 'final_price', a.final_price,
      'payout_method', po.payout_method, 'payout_status', po.payout_status
    ) order by b.created_at), '[]'::jsonb) into result
    from public.booking_appointment b
    join public.customer c on c.customer_id = b.customer_id
    join public.profiles p on p.id = c.user_id
    join public.e_waste_item e on e.item_id = b.item_id
    left join lateral (select pa.estimated_price, pa.final_price from public.price_appraisal pa
      where pa.item_id = b.item_id order by pa.appraised_at desc limit 1) a on true
    left join public.pickup_task t on t.booking_id = b.booking_id
    left join public.collector col on col.collector_id = t.collector_id
    left join public.profiles cp on cp.id = col.user_id
    left join public.buyback_payout po on po.booking_id = b.booking_id
    where b.created_at >= start_at and b.created_at < end_at;
  elsif p_kind = 'orders' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'reference', private.ref_code('ORD', o.order_id),
      'created_at', o.created_at, 'customer', p.display_name,
      'items', (select string_agg(mp.product_name, '; ') from public.order_item oi
        join public.marketplace_product mp on mp.product_id = oi.product_id
        where oi.order_id = o.order_id),
      'total', o.total_amount, 'status', o.order_status,
      'payment_status', pay.payment_status, 'paid_at', pay.paid_at,
      'courier', o.courier_name, 'tracking_no', o.tracking_no,
      'refund_status', r.status, 'refund_amount', r.refund_amount
    ) order by o.created_at), '[]'::jsonb) into result
    from public.orders o
    join public.customer c on c.customer_id = o.customer_id
    join public.profiles p on p.id = c.user_id
    left join public.payment pay on pay.order_id = o.order_id
    left join lateral (select rr.status, rr.refund_amount from public.return_request rr
      where rr.order_id = o.order_id order by rr.requested_at desc limit 1) r on true
    where o.created_at >= start_at and o.created_at < end_at;
  elsif p_kind = 'payouts' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'reference', private.ref_code('BK', po.booking_id),
      'customer', p.display_name, 'method', po.payout_method,
      'amount', po.amount, 'status', po.payout_status,
      'paid_at', po.paid_at, 'payout_ref', po.payout_ref,
      'paid_by', payer.display_name, 'created_at', po.created_at
    ) order by po.created_at), '[]'::jsonb) into result
    from public.buyback_payout po
    join public.customer c on c.customer_id = po.customer_id
    join public.profiles p on p.id = c.user_id
    left join public.profiles payer on payer.id = po.paid_by
    where po.created_at >= start_at and po.created_at < end_at;
  else
    raise exception 'Choose bookings, orders or payouts.';
  end if;
  return result;
end;
$$;

-- 9. Security overview and demo switch ------------------------------------------------

create or replace function public.admin_security_overview()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select jsonb_build_object(
    'demo_mode', private.demo_enabled(),
    'active_users', (select coalesce(jsonb_object_agg(role, n), '{}'::jsonb)
      from (select role::text as role, count(*) as n from public.profiles
        where status = 'active' group by role) s),
    'inactive_accounts', (select count(*) from public.profiles
      where status <> 'active' and deleted_at is null),
    'deleted_accounts', (select count(*) from public.profiles where deleted_at is not null),
    'without_privacy_consent', (select count(*) from public.profiles
      where status = 'active' and privacy_accepted_at is null),
    'recent_activity', (select coalesce(jsonb_agg(x order by x->>'created_at' desc), '[]'::jsonb)
      from (select jsonb_build_object('name', p.display_name, 'email', p.email,
          'role', p.role, 'event', a.event_type, 'created_at', a.created_at) as x
        from public.auth_activity a join public.profiles p on p.id = a.user_id
        order by a.created_at desc limit 40) recent)
  ) into result;
  return result;
end;
$$;

create or replace function public.admin_set_demo_mode(p_enabled boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_enabled is null then raise exception 'Choose on or off.'; end if;
  insert into private.app_setting(setting_key, enabled) values ('demo_arrival', p_enabled)
  on conflict (setting_key) do update set enabled = excluded.enabled;
end;
$$;

-- 10. Grants ---------------------------------------------------------------------------

revoke execute on function private.audit(text, text, text, text, jsonb),
  private.is_admin_actor(), private.audit_profile_change(),
  private.audit_booking_change(), private.audit_task_assignment(),
  private.audit_payout_paid(), private.audit_wipe_certificate(),
  private.audit_exception_resolved(), private.audit_announcement(),
  private.audit_notification_setting(), private.audit_app_setting(),
  private.has_open_work(uuid), private.account_deletion_blocker(uuid),
  private.open_return_exists(uuid),
  private.audit_order_change(), private.complete_refund(uuid, text),
  private.prevent_sold_product_relisting(),
  private.notify_return_change(), private.check_report_period(date, date)
  from public, anon, authenticated;

revoke execute on function public.admin_set_user_role(uuid, text),
  public.admin_set_user_status(uuid, boolean), public.delete_my_account(),
  public.my_account_deletion_blocker(),
  public.admin_set_condition_factor(text, text, numeric),
  public.admin_update_price_reference(integer, numeric, boolean),
  public.admin_ship_marketplace_order(uuid, text, text),
  public.admin_advance_marketplace_order(uuid, text),
  public.customer_request_return(uuid, text, text),
  public.admin_decide_return(uuid, boolean, text),
  public.admin_record_manual_refund(uuid, text),
  public.admin_report_summary(date, date), public.admin_report_rows(text, date, date),
  public.admin_security_overview(), public.admin_set_demo_mode(boolean)
  from public, anon;
grant execute on function public.admin_set_user_role(uuid, text),
  public.admin_set_user_status(uuid, boolean), public.delete_my_account(),
  public.my_account_deletion_blocker(),
  public.admin_set_condition_factor(text, text, numeric),
  public.admin_update_price_reference(integer, numeric, boolean),
  public.admin_ship_marketplace_order(uuid, text, text),
  public.admin_advance_marketplace_order(uuid, text),
  public.customer_request_return(uuid, text, text),
  public.admin_decide_return(uuid, boolean, text),
  public.admin_record_manual_refund(uuid, text),
  public.admin_report_summary(date, date), public.admin_report_rows(text, date, date),
  public.admin_security_overview(), public.admin_set_demo_mode(boolean)
  to authenticated;
revoke execute on function public.marketplace_complete_refund(uuid, text, integer),
  public.sync_profile_email()
  from public, anon, authenticated;
grant execute on function public.marketplace_complete_refund(uuid, text, integer)
  to service_role;
grant select on public.return_request, public.orders, public.payment,
  public.order_item, public.profiles, public.customer to service_role;

notify pgrst, 'reload schema';
commit;
