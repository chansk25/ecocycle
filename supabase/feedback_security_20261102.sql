-- Team feedback, 2 Nov 2026. Run AFTER admin_operations_setup.sql.
-- Preserves every Project 1 section 4.2.2 attribute. Repeatable.
begin;

-- Ownership is a server-managed role on a verified existing account, never
-- a client-side email comparison or a sign-up metadata claim.
do $$
declare target uuid;
begin
  select p.id into target from public.profiles p join auth.users u on u.id=p.id
  where lower(u.email)='ecocycle081@gmail.com' and u.email_confirmed_at is not null
    and p.deleted_at is null;
  if target is null then
    raise notice 'Register and verify ecocycle081@gmail.com, then rerun this file to appoint the owner.';
  else
    if exists(select 1 from public.admin where admin_role='owner' and user_id<>target) then
      raise exception 'Another owner already exists. Review ownership before changing it.';
    end if;
    update public.profiles set role='admin',status='active' where id=target;
    insert into public.admin(user_id,admin_role,permission_level,status)
    values(target,'owner','owner','active') on conflict(user_id) do update
      set admin_role='owner',permission_level='owner',status='active';
  end if;
end $$;
create unique index if not exists admin_single_owner_idx
  on public.admin((admin_role)) where admin_role='owner';

create or replace function public.is_owner_admin()
returns boolean language sql stable security definer set search_path='' as $$
  select exists(select 1 from public.admin a join public.profiles p on p.id=a.user_id
    where p.id=auth.uid() and p.role='admin' and p.status='active'
      and p.deleted_at is null and a.status='active'
      and a.admin_role='owner' and a.permission_level='owner');
$$;
revoke all on function public.is_owner_admin() from public,anon;
grant execute on function public.is_owner_admin() to authenticated;

-- VOLATILE intentionally observes committed checkout rows after the profile
-- row lock has been acquired. Checkout creation locks the same profile first.
create or replace function private.has_open_work(p_user_id uuid)
returns text language plpgsql volatile security definer set search_path='' as $$
begin
  if exists(select 1 from public.pickup_task t join public.collector c using(collector_id)
    where c.user_id=p_user_id and t.task_status in
      ('assigned','en_route','arrived','awaiting_customer','exception_review')) then
    return 'This collector still has active pickups. Reassign them first.';
  end if;
  if exists(select 1 from public.booking_appointment b join public.customer c using(customer_id)
    where c.user_id=p_user_id and b.booking_status not in ('completed','cancelled','rejected')) then
    return 'This account has an open pickup booking.';
  end if;
  if exists(select 1 from public.marketplace_checkout ch join public.customer c using(customer_id)
    where c.user_id=p_user_id and ch.checkout_status::text in ('creating','open','processing')) then
    return 'This account has an active payment checkout. Complete or cancel payment first.';
  end if;
  if exists(select 1 from public.orders o join public.customer c using(customer_id)
    where c.user_id=p_user_id and o.order_status in ('processing','shipped')) then
    return 'This account has a marketplace order that is not delivered yet.';
  end if;
  if exists(select 1 from public.return_request r join public.customer c using(customer_id)
    where c.user_id=p_user_id and r.status::text in ('requested','approved','refund_pending')) then
    return 'This account has an open return or refund request.';
  end if;
  if exists(select 1 from public.buyback_payout b join public.customer c using(customer_id)
    where c.user_id=p_user_id and b.payout_status='pending') then
    return 'This account has a pending buyback payout.';
  end if;
  return null;
end $$;

create or replace function public.admin_set_user_role(p_user_id uuid,p_role text)
returns void language plpgsql security definer set search_path='' as $$
declare target public.profiles%rowtype; blocker text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_role is null or p_role not in ('customer','collector','admin') then
    raise exception 'Choose customer, collector or admin.';
  end if;
  if p_user_id=auth.uid() then raise exception 'You cannot change your own role.'; end if;
  perform pg_advisory_xact_lock(hashtext('ecocycle.admin_access'));
  select * into target from public.profiles where id=p_user_id for update;
  if target.id is null then raise exception 'Account not found.'; end if;
  if target.deleted_at is not null then raise exception 'This account was deleted by its owner.'; end if;
  if exists(select 1 from public.admin where user_id=p_user_id and admin_role='owner') then
    raise exception 'The owner administrator cannot be changed from the app.';
  end if;
  if (target.role='admin' or p_role='admin') and not public.is_owner_admin() then
    raise exception 'Only the owner administrator can manage administrator accounts.';
  end if;
  if target.role::text=p_role then return; end if;
  blocker:=private.has_open_work(p_user_id);
  if blocker is not null then raise exception '%',blocker; end if;
  update public.profiles set role=p_role::public.app_role where id=p_user_id;
  update public.admin set status=case when p_role='admin' then target.status else 'inactive' end
    where user_id=p_user_id;
  if target.role='collector' then
    update public.collector set availability_status='unavailable' where user_id=p_user_id;
  end if;
end $$;

create or replace function public.admin_set_user_status(p_user_id uuid,p_active boolean)
returns void language plpgsql security definer set search_path='' as $$
declare target public.profiles%rowtype; blocker text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  if p_active is null then raise exception 'Choose active or inactive.'; end if;
  if p_user_id=auth.uid() then raise exception 'You cannot deactivate your own account.'; end if;
  perform pg_advisory_xact_lock(hashtext('ecocycle.admin_access'));
  select * into target from public.profiles where id=p_user_id for update;
  if target.id is null then raise exception 'Account not found.'; end if;
  if target.deleted_at is not null then raise exception 'Deleted accounts cannot be reactivated.'; end if;
  if exists(select 1 from public.admin where user_id=p_user_id and admin_role='owner') then
    raise exception 'The owner administrator cannot be deactivated from the app.';
  end if;
  if target.role='admin' and not public.is_owner_admin() then
    raise exception 'Only the owner administrator can manage administrator accounts.';
  end if;
  if (target.status='active')=p_active then return; end if;
  if not p_active then
    blocker:=private.has_open_work(p_user_id);
    if blocker is not null then raise exception '%',blocker; end if;
  end if;
  update public.profiles set status=case when p_active then 'active' else 'inactive' end where id=p_user_id;
  update public.admin set status=case when p_active and target.role='admin' then 'active' else 'inactive' end where user_id=p_user_id;
  if not p_active then update public.collector set availability_status='unavailable' where user_id=p_user_id; end if;
end $$;

-- Defense in depth for any alternate profile write path, including account
-- deletion. Basic name/phone/address editing remains available.
create or replace function public.prevent_profile_role_escalation()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.id is distinct from old.id then raise exception 'Profile identity cannot be changed.'; end if;
  if auth.uid() is not null and (old.role is distinct from new.role or old.status is distinct from new.status) then
    if exists(select 1 from public.admin where user_id=old.id and admin_role='owner') then
      raise exception 'The owner administrator cannot be changed or deactivated from the app.';
    end if;
    if (old.role='admin' or new.role='admin') and not public.is_owner_admin() then
      raise exception 'Only the owner administrator can manage administrator accounts.';
    end if;
  end if;
  if auth.uid() is not null
    and public.current_app_role() is distinct from 'admin'::public.app_role
    and coalesce(current_setting('ecocycle.account_change',true),'')<>'self_delete'
    and (old.role is distinct from new.role or old.status is distinct from new.status
      or old.reward_points is distinct from new.reward_points) then
    raise exception 'Account permissions and reward balances require administrator access.';
  end if;
  return new;
end $$;

-- Customer action cannot cancel a journey that already started. Both the
-- start-journey RPC and this RPC lock booking/task rows.
create or replace function public.customer_cancel_before_inspection(p_booking_id uuid,p_reason text)
returns void language plpgsql security definer set search_path='' as $$
declare target_task uuid;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  if p_reason is null or length(trim(p_reason)) not between 10 and 500 then
    raise exception 'Enter a reason for cancellation (10-500 characters).';
  end if;
  select t.pickup_task_id into target_task from public.booking_appointment b
    join public.customer c on c.customer_id=b.customer_id
    join public.pickup_task t on t.booking_id=b.booking_id
    where b.booking_id=p_booking_id and c.user_id=auth.uid()
      and b.booking_status='assigned' and t.task_status='assigned' and t.started_at is null
    for update of b,t;
  if target_task is null then raise exception 'Direct cancellation is unavailable after the collector starts the journey. Contact EcoCycle for help.'; end if;
  if exists(select 1 from public.pickup_inspection where booking_id=p_booking_id) then
    raise exception 'Use the inspected offer decision instead.';
  end if;
  insert into public.pickup_exception(booking_id,pickup_task_id,reported_by,reason_code,
    customer_note,case_status,customer_response,customer_responded_at,resolution,resolved_at)
  values(p_booking_id,target_task,auth.uid(),'customer_cancelled',trim(p_reason),
    'closed','confirm',now(),'customer_cancelled',now());
  update public.pickup_task set task_status='cancelled' where pickup_task_id=target_task;
  update public.booking_appointment set booking_status='cancelled' where booking_id=p_booking_id;
end $$;

-- Do not silently strip arbitrary punctuation from payout identifiers.
create or replace function private.check_payout_details(
  p_method text,p_account_name text,p_account_ref text,p_bank_name text
) returns text language plpgsql immutable set search_path='' as $$
declare normalized text:=upper(regexp_replace(coalesce(p_account_ref,''),'[[:space:]-]','','g'));
begin
  if p_method is null or p_method not in ('cash','duitnow','bank_transfer') then raise exception 'Choose how to receive the buyback payment.'; end if;
  if p_method='cash' then return null; end if;
  if p_account_name is null or length(trim(p_account_name)) not between 3 and 100 then raise exception 'Enter the account holder name (3-100 characters).'; end if;
  if p_method='duitnow' and normalized !~ '^[A-Z0-9]{6,20}$' then raise exception 'Enter a valid DuitNow ID (6-20 letters or digits).'; end if;
  if p_method='bank_transfer' then
    if p_bank_name is null or length(trim(p_bank_name)) not between 2 and 60 then raise exception 'Choose your bank.'; end if;
    if normalized !~ '^[0-9]{6,20}$' then raise exception 'Enter a bank account number of 6 to 20 digits. Spaces and hyphens are allowed.'; end if;
  end if;
  return normalized;
end $$;

alter table public.data_wipe_consent add column if not exists wipe_started_at timestamptz;
alter table public.data_wipe_consent add column if not exists wipe_started_by uuid references public.profiles(id);
alter table public.data_wipe_consent add column if not exists wipe_completed_at timestamptz;
alter table public.data_wipe_consent add column if not exists wipe_note text;

insert into public.notification_setting(event_key,category,audience,label) values
 ('wipe_started','collection','customer','Data wipe in progress')
on conflict(event_key) do update set label=excluded.label;

create or replace function public.admin_start_data_wipe(p_booking_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare w public.data_wipe_consent%rowtype; ctx record;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active admin account required.'; end if;
  perform 1 from public.booking_appointment where booking_id=p_booking_id and booking_status='completed' for update;
  if not found then raise exception 'Receive and complete the collection before starting data wipe.'; end if;
  select * into w from public.data_wipe_consent where booking_id=p_booking_id for update;
  if w.booking_id is null or not w.certificate_requested or not w.factory_reset_allowed then raise exception 'A requested certificate and factory-reset consent are required.'; end if;
  if w.certified_at is not null or w.wipe_started_at is not null then return; end if;
  update public.data_wipe_consent set wipe_started_at=now(),wipe_started_by=auth.uid(),
    wipe_note='Data wipe started at the EcoCycle facility.' where booking_id=p_booking_id;
  select * into ctx from private.booking_people(p_booking_id);
  perform private.notify(ctx.customer_user,'wipe_started','Data wipe in progress',
    'Data wipe has started for ' || private.ref_code('BK',p_booking_id) || '. A certificate will be issued after completion.',
    'booking',p_booking_id,'wipe_started:' || p_booking_id);
  perform private.audit('wipe.started','booking',p_booking_id::text,'Data wipe started at the facility.');
end $$;

create or replace function public.admin_issue_wipe_certificate(p_booking_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare w public.data_wipe_consent%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active admin account required.'; end if;
  perform 1 from public.booking_appointment where booking_id=p_booking_id and booking_status='completed' for update;
  if not found then raise exception 'Only a completed collection can be certified.'; end if;
  select * into w from public.data_wipe_consent where booking_id=p_booking_id for update;
  if w.booking_id is null or not w.certificate_requested then raise exception 'The customer must request a certificate first.'; end if;
  if w.certified_at is not null then return; end if;
  if w.wipe_started_at is null then raise exception 'Start the data wipe and complete the actual erasure before issuing a certificate.'; end if;
  update public.data_wipe_consent set wipe_completed_at=now(),certified_at=now(),
    certified_by=auth.uid(),wipe_note='Administrator confirmed actual data erasure is complete.'
    where booking_id=p_booking_id;
end $$;

revoke all on function public.admin_start_data_wipe(uuid) from public,anon;
grant execute on function public.admin_start_data_wipe(uuid) to authenticated;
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
    'wipe_started_at', w.wipe_started_at, 'wipe_completed_at', w.wipe_completed_at, 'wipe_note', w.wipe_note,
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

-- Existing function ACLs are preserved by CREATE OR REPLACE.
notify pgrst,'reload schema';
commit;

