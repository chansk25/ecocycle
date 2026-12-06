-- Audit trail: customer and listing events that were not recorded before, and
-- one wording rule for every entry about a booking, order, listing or
-- collector account.
-- Run once in the Supabase SQL Editor, AFTER admin_operations_setup.sql.
-- Safe to reapply. Adds triggers only: audit_log keeps every attribute and no
-- existing function is replaced. Entries start from the day this file is run.
--
-- New actions
--   booking.created            a customer booked a pickup
--   booking.rescheduled        the visit date or time slot was changed
--   booking.cancelled          cancelled by someone other than an administrator
--   inspection.offer_accepted  the customer accepted the inspected offer
--   inspection.offer_declined  the customer declined it (reason kept in details)
--   marketplace.listed         a refurbished device was first published
--   marketplace.price_changed  the resale price of a listing was edited
--   marketplace.archived       a listing was taken off the Marketplace
--   marketplace.restored       an archived listing was made available again
begin;

-- 1. Bookings -----------------------------------------------------------------
-- An administrator's status change is already written by audit_booking_change.

create or replace function private.audit_booking_customer_event()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    perform private.audit('booking.created', 'booking', new.booking_id::text,
      private.ref_code('BK', new.booking_id) || ': pickup booked for ' ||
        private.visit_text(new.pickup_date, new.pickup_time),
      jsonb_build_object('pickup_date', new.pickup_date,
        'pickup_time', new.pickup_time));
    return null;
  end if;
  if new.pickup_date is distinct from old.pickup_date
      or new.pickup_time is distinct from old.pickup_time then
    perform private.audit('booking.rescheduled', 'booking', new.booking_id::text,
      private.ref_code('BK', new.booking_id) || ': pickup moved from ' ||
        private.visit_text(old.pickup_date, old.pickup_time) || ' to ' ||
        private.visit_text(new.pickup_date, new.pickup_time),
      jsonb_build_object(
        'from', jsonb_build_object('pickup_date', old.pickup_date,
          'pickup_time', old.pickup_time),
        'to', jsonb_build_object('pickup_date', new.pickup_date,
          'pickup_time', new.pickup_time)));
  end if;
  -- A declined offer also cancels the booking; that entry is written below.
  if new.booking_status = 'cancelled'
      and old.booking_status is distinct from 'cancelled'
      and old.booking_status is distinct from 'awaiting_customer'
      and not private.is_admin_actor() then
    perform private.audit('booking.cancelled', 'booking', new.booking_id::text,
      private.ref_code('BK', new.booking_id) || ': ' || old.booking_status ||
        ' to cancelled',
      jsonb_build_object('from', old.booking_status, 'to', 'cancelled'));
  end if;
  return null;
end;
$$;
drop trigger if exists audit_booking_customer_event on public.booking_appointment;
create trigger audit_booking_customer_event
after insert or update of booking_status, pickup_date, pickup_time
on public.booking_appointment
for each row execute function private.audit_booking_customer_event();

-- 2. The customer's answer to the inspected offer -------------------------------

create or replace function private.audit_offer_response()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.offer_status is not distinct from old.offer_status
      or new.offer_status not in ('accepted', 'declined') then
    return null;
  end if;
  perform private.audit('inspection.offer_' || new.offer_status, 'booking',
    new.booking_id::text,
    private.ref_code('BK', new.booking_id) || ': offer of ' ||
      private.rm(new.proposed_price) || ' ' || new.offer_status,
    case when new.offer_status = 'declined'
      then jsonb_build_object('price', new.proposed_price,
        'reason', new.decline_reason)
      else jsonb_build_object('price', new.proposed_price) end);
  return null;
end;
$$;
drop trigger if exists audit_offer_response on public.pickup_inspection;
create trigger audit_offer_response after update of offer_status
on public.pickup_inspection
for each row execute function private.audit_offer_response();

-- 3. Marketplace listings -----------------------------------------------------
-- A relist is already written by admin_publish_marketplace_product
-- (marketplace.relisted). Reserving and selling a product are order events.

create or replace function private.audit_listing_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    perform private.audit('marketplace.listed', 'product', new.product_id::text,
      new.product_name || ': listed at ' || private.rm(new.price) ||
        ', grade ' || new.grade,
      jsonb_build_object('item_id', new.item_id, 'price', new.price,
        'grade', new.grade, 'refurbishment_id', new.refurbishment_id));
    return null;
  end if;
  if not private.is_admin_actor() then return null; end if;
  if new.product_status = 'archived' and old.product_status <> 'archived' then
    perform private.audit('marketplace.archived', 'product', new.product_id::text,
      new.product_name || ': listing archived',
      jsonb_build_object('from', old.product_status, 'to', 'archived'));
  elsif new.product_status = 'available' and old.product_status = 'archived'
      and new.listed_at is not distinct from old.listed_at then
    perform private.audit('marketplace.restored', 'product', new.product_id::text,
      new.product_name || ': listing made available again',
      jsonb_build_object('from', 'archived', 'to', 'available'));
  end if;
  -- A relist records its own entry, so only an edit of a live listing counts.
  if new.price is distinct from old.price
      and new.listed_at is not distinct from old.listed_at then
    perform private.audit('marketplace.price_changed', 'product',
      new.product_id::text,
      new.product_name || ': price ' || private.rm(old.price) || ' to ' ||
        private.rm(new.price),
      jsonb_build_object('from', old.price, 'to', new.price));
  end if;
  return null;
end;
$$;
drop trigger if exists audit_listing_change on public.marketplace_product;
create trigger audit_listing_change
after insert or update of product_status, price
on public.marketplace_product
for each row execute function private.audit_listing_change();

-- 4. One wording rule -------------------------------------------------------
-- "<reference>: <what happened>", no full stop, names instead of ids.
-- The functions that write these entries keep their own text; it is put in
-- this form as the row is saved, so payment and order code is not touched.
-- p_live is false when old rows are rewritten: a price that may have changed
-- since is then left out.

create or replace function private.audit_summary_text(
  p_action text, p_target_type text, p_target_id text, p_summary text,
  p_details jsonb, p_live boolean)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  target uuid;
  ref text;
  body text := regexp_replace(trim(coalesce(p_summary, '')), '[.]$', '');
  offer text := case when (p_details ->> 'proposed_price') ~ '^[0-9.]+$'
    then private.rm((p_details ->> 'proposed_price')::numeric) end;
  subject text;
  admin_name text;
  listing record;
begin
  if p_target_id is null or p_target_id !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return p_summary;
  end if;
  target := p_target_id::uuid;

  if p_target_type = 'product' and p_action = 'marketplace.relisted' then
    select p.product_name, p.price into listing from public.marketplace_product p
      where p.product_id = target;
    if listing.product_name is null or body like listing.product_name || ': %' then
      return p_summary;
    end if;
    return listing.product_name || ': relisted' ||
      case when p_live then ' at ' || private.rm(listing.price) else '' end;
  end if;

  if p_target_type = 'user' and p_action in ('collector.invited', 'collector.activated') then
    select p.display_name into subject from public.profiles p where p.id = target;
    subject := coalesce(nullif(trim(subject), ''), 'Collector');
    if body like subject || ': %' then return p_summary; end if;
    if p_action = 'collector.activated' then
      return subject || ': activated their staff account';
    end if;
    select p.display_name into admin_name from public.profiles p
      where p.id::text = substring(body from '[0-9a-f-]{36}$');
    return subject || ': invited by ' ||
      coalesce(nullif(trim(admin_name), ''), 'an administrator');
  end if;

  if p_target_type not in ('booking', 'order') then return p_summary; end if;
  ref := private.ref_code(case p_target_type when 'booking' then 'BK' else 'ORD' end, target);
  if body like ref || ': %' then return body; end if;
  -- "BK-1234ABCD assigned to Ali"
  if body like ref || ' %' then
    return ref || ': ' || substr(body, length(ref) + 2);
  end if;
  return ref || ': ' || case p_action
    when 'payout.received' then 'customer confirmed receipt'
    when 'order.customer_received' then 'customer confirmed receipt'
    when 'payout.auto_received' then 'receipt confirmed automatically after 72 hours'
    when 'order.auto_received' then 'receipt confirmed automatically after 72 hours'
    when 'wipe.started' then 'data wipe started'
    when 'inspection.price_submitted' then
      case when body ilike 'Manual price%'
        then 'manual price' || coalesce(' of ' || offer, '') || ' awaiting administrator approval'
        else 'offer' || coalesce(' of ' || offer, '') || ' sent to customer' end
    when 'inspection.price_approved' then 'manual price' || coalesce(' of ' || offer, '') ||
      ' approved' || case when body in ('', 'Manual adjustment approved') then '' else ': ' || body end
    when 'inspection.price_rejected' then 'manual price' || coalesce(' of ' || offer, '') ||
      ' rejected' || case when body = '' then '' else ': ' || body end
    when 'payout.duplicate_reference_reviewed' then 'repeated transfer reference checked'
    when 'payout.transfer_failed' then 'transfer failed' || case when body = '' then '' else ': ' || body end
    when 'payout.issue_reported' then 'payment issue reported' || case when body = '' then '' else ': ' || body end
    when 'payout.issue_resolved' then 'payment issue resolved' || case when body = '' then '' else ': ' || body end
    when 'order.cancel_requested' then
      case when body like 'Admin cancellation: %'
        then 'cancelled by administrator: ' || substr(body, 21) else body end
    when 'order.shared_tracking' then 'shared tracking number reviewed'
    when 'order.tracking_corrected' then 'tracking corrected' || case when body = '' then '' else ': ' || body end
    when 'order.delivery_confirmed' then 'delivery time confirmed'
    when 'order.parcel_missing' then 'parcel reported missing' || case when body = '' then '' else ': ' || body end
    when 'order.parcel_resolved' then 'parcel issue resolved' || case when body = '' then '' else ': ' || body end
    when 'return.received' then 'returned devices received'
    when 'return.inspected' then 'return inspection ' ||
      case when (p_details ->> 'passed') = 'true' then 'passed' else 'failed' end ||
      case when body = '' then '' else ': ' || body end
    when 'return.instructions' then 'return address and seven-day posting deadline issued'
    when 'return.tracking' then 'customer submitted return tracking'
    else case when body = ''
      then replace(split_part(p_action, '.', 2), '_', ' ') else body end end;
end;
$$;

-- Best effort, like private.audit: a wording problem never blocks the entry.
create or replace function private.audit_summary_style()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  begin
    new.summary := left(coalesce(private.audit_summary_text(new.action,
      new.target_type, new.target_id, new.summary, new.details, true),
      new.summary), 300);
  exception when others then
    raise warning 'EcoCycle audit wording skipped: %', sqlerrm;
  end;
  return new;
end;
$$;
drop trigger if exists audit_summary_style on public.audit_log;
create trigger audit_summary_style before insert on public.audit_log
for each row execute function private.audit_summary_style();

revoke all on function private.audit_booking_customer_event(),
  private.audit_offer_response(), private.audit_listing_change(),
  private.audit_summary_text(text, text, text, text, jsonb, boolean),
  private.audit_summary_style()
  from public, anon, authenticated;

commit;
