-- Additive patch AFTER collection_price_approval_20261116.sql and collector_planning_20261110.sql.
-- No existing account, booking, reward or payout is deleted.
begin;

create table if not exists public.collector_invitation (
  invitation_id uuid primary key default gen_random_uuid(),
  email text not null unique check(email=lower(trim(email))),
  user_id uuid unique references public.profiles(id),
  display_name text not null, phone text not null,
  vehicle_no text, assigned_area text,
  invited_by uuid not null references public.profiles(id),
  delivery_status text not null default 'pending' check(delivery_status in ('pending','sent','failed','delivery_unknown')),
  created_at timestamptz not null default now(), last_sent_at timestamptz,
  activated_at timestamptz, attempt_count integer not null default 0,
  dispatch_started_at timestamptz, last_error text
);
alter table public.collector_invitation enable row level security;
revoke all on public.collector_invitation from public,anon,authenticated;
grant select on public.collector_invitation to authenticated;
grant all on public.collector_invitation to service_role;
create or replace function public.current_app_role()
returns public.app_role language sql stable security definer set search_path='' as $$
  select p.role from public.profiles p where p.id=auth.uid() and p.status='active'
    and p.deleted_at is null and not exists(select 1 from public.collector_invitation i
      where i.user_id=p.id and i.activated_at is null);
$$;
drop policy if exists "Admins read collector invitations" on public.collector_invitation;
create policy "Admins read collector invitations" on public.collector_invitation
for select to authenticated using(public.current_app_role()='admin');

-- Reservation is server-only. A duplicate email never silently changes an existing account.
create or replace function public.reserve_collector_invitation(p_actor uuid,p_details jsonb,p_resend boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.collector_invitation%rowtype; mail text:=lower(trim(p_details->>'email'));
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  if not exists(select 1 from public.profiles where id=p_actor and role='admin' and status='active' and deleted_at is null) then raise exception 'Active administrator required.'; end if;
  if mail is null or length(mail)>254 or mail !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Enter a valid email address.'; end if;
  perform pg_advisory_xact_lock(hashtext('collector.invite:'||mail));
  select * into r from public.collector_invitation where email=mail for update;
  if p_resend then
    if r.invitation_id is null or r.activated_at is not null then raise exception 'No pending invitation for this email.'; end if;
    if r.user_id is not null and not exists(select 1 from public.profiles where id=r.user_id and role='collector' and deleted_at is null) then raise exception 'Account changed; review Users & Roles.'; end if;
    if r.dispatch_started_at>now()-interval '2 minutes' then raise exception 'Please wait two minutes before resending.'; end if;
  else
    if r.invitation_id is not null then raise exception 'An invitation already exists. Use Resend invitation.'; end if;
    if exists(select 1 from auth.users where lower(email)=mail) then raise exception 'Email already registered. Review the account in Users & Roles.'; end if;
    if length(trim(coalesce(p_details->>'name',''))) not between 2 and 100 then raise exception 'Enter a name (2-100 characters).'; end if;
    if coalesce(p_details->>'phone','') !~ '^\+?[0-9 ()-]{7,20}$' then raise exception 'Enter a valid phone number.'; end if;
    if length(coalesce(p_details->>'vehicle_no',''))>30 or length(coalesce(p_details->>'assigned_area',''))>100 then raise exception 'Work details are too long.'; end if;
    insert into public.collector_invitation(email,display_name,phone,vehicle_no,assigned_area,invited_by)
    values(mail,trim(p_details->>'name'),trim(p_details->>'phone'),nullif(trim(p_details->>'vehicle_no'),''),nullif(trim(p_details->>'assigned_area'),''),p_actor) returning * into r;
  end if;
  update public.collector_invitation set dispatch_started_at=now(),attempt_count=attempt_count+1,delivery_status='pending',last_error=null where invitation_id=r.invitation_id;
  return to_jsonb(r);
end $$;

create or replace function public.provision_invited_collector(p_invitation_id uuid,p_user_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare r public.collector_invitation%rowtype;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  select * into r from public.collector_invitation where invitation_id=p_invitation_id for update;
  if r.invitation_id is null or r.activated_at is not null then raise exception 'Pending invitation required.'; end if;
  if r.user_id is not null then
    if r.user_id<>p_user_id then raise exception 'Invitation identity mismatch.'; end if;
    return;
  end if;
  -- The server stamps its reservation on the new Auth identity. Never trust signup user_metadata for roles.
  if not exists(select 1 from auth.users where id=p_user_id and lower(email)=r.email
    and raw_app_meta_data->>'collector_invitation_id'=r.invitation_id::text) then raise exception 'Invitation identity mismatch.'; end if;
  if exists(select 1 from public.profiles where id=p_user_id and role<>'customer') or private.has_open_work(p_user_id) is not null then raise exception 'Existing account cannot be replaced.'; end if;
  update public.collector_invitation set user_id=p_user_id where invitation_id=r.invitation_id;
  update public.profiles set role='collector',status='invited',display_name=r.display_name,phone=r.phone where id=p_user_id;
  update public.collector set vehicle_no=r.vehicle_no,assigned_area=r.assigned_area,availability_status='unavailable' where user_id=p_user_id;
  perform private.audit('collector.invited','user',p_user_id::text,'Invited by administrator '||r.invited_by::text);
end $$;

create or replace function public.activate_invited_collector(p_user_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  if not exists(select 1 from auth.users u join public.profiles p on p.id=u.id
    join public.collector_invitation i on i.user_id=p.id where u.id=p_user_id
    and u.email_confirmed_at is not null and p.role='collector' and p.status='invited'
    and p.deleted_at is null and u.encrypted_password<>'') then raise exception 'Verified invitation and password required.'; end if;
  update public.collector_invitation set activated_at=coalesce(activated_at,now()) where user_id=p_user_id;
  update public.profiles set status='active' where id=p_user_id;
  perform private.audit('collector.activated','user',p_user_id::text,'Collector activated their staff account.');
end $$;

create or replace function private.guard_invited_profile()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.status='active' and exists(select 1 from public.collector_invitation where user_id=new.id and activated_at is null) then
    raise exception 'The collector must activate their invitation before this account can be enabled.';
  end if;
  return new;
end $$;
drop trigger if exists guard_invited_profile on public.profiles;
create trigger guard_invited_profile before update of status on public.profiles for each row execute function private.guard_invited_profile();
revoke all on function private.guard_invited_profile() from public,anon,authenticated;

alter table public.buyback_payout add column if not exists transferred_at timestamptz;
alter table public.buyback_payout add column if not exists proof_path text;
alter table public.buyback_payout add column if not exists receipt_snapshot jsonb;
alter table public.buyback_payout add column if not exists received_at timestamptz;
alter table public.buyback_payout add column if not exists issue_status text not null default 'none' check(issue_status in ('none','open','resolved'));
alter table public.buyback_payout add column if not exists issue_note text;
alter table public.buyback_payout add column if not exists issue_reported_at timestamptz;
alter table public.buyback_payout add column if not exists resolution_note text;
alter table public.buyback_payout add column if not exists resolved_at timestamptz;
alter table public.buyback_payout add column if not exists resolved_by uuid references public.profiles(id);
alter table public.buyback_payout add column if not exists payout_events jsonb not null default '[]';

-- An unresolved payment issue is still open work, even after a transfer is recorded.
-- Preserve all previous booking, checkout, order and refund guards.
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
  if exists(select 1 from public.buyback_payout b join public.customer c using(customer_id)
    where c.user_id=p_user_id and b.issue_status='open') then
    return 'This account has an unresolved buyback payment issue.';
  end if;
  return null;
end $$;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('ecocycle-payout-proofs','ecocycle-payout-proofs',false,5242880,array['image/jpeg','image/png','application/pdf']) on conflict(id) do nothing;
drop policy if exists "Admin inserts payout evidence" on storage.objects;
create policy "Admin inserts payout evidence" on storage.objects for insert to authenticated with check(
  bucket_id='ecocycle-payout-proofs' and public.current_app_role()='admin' and (storage.foldername(name))[1]=auth.uid()::text);
drop policy if exists "Admin reads payout evidence" on storage.objects;
create policy "Admin reads payout evidence" on storage.objects for select to authenticated using(bucket_id='ecocycle-payout-proofs' and public.current_app_role()='admin');
-- No client UPDATE/DELETE policies: attached transfer evidence cannot be replaced.

create or replace function private.make_buyback_receipt(p public.buyback_payout)
returns jsonb language sql stable security definer set search_path='' as $$
  select jsonb_build_object('receipt_number','BR-'||upper(replace(p.payout_id::text,'-','')),
    'booking_id',p.booking_id,'customer_name',coalesce(pr.display_name,'Customer'),
    'device_name',concat_ws(' ',e.brand,e.model,e.capacity),'amount',p.amount,
    'method',p.payout_method,'account_name',p.account_name,'bank_name',p.bank_name,
    'account_masked',case when p.account_ref is null then null else '**** '||right(p.account_ref,4) end,
    'reference',p.payout_ref,'paid_at',p.paid_at,'transferred_at',p.transferred_at,
    'statement','Payment recorded by EcoCycle. This receipt is not independent bank verification.')
  from public.booking_appointment b join public.e_waste_item e on e.item_id=b.item_id
  join public.customer c on c.customer_id=p.customer_id join public.profiles pr on pr.id=c.user_id where b.booking_id=p.booking_id;
$$;
create or replace function private.snapshot_buyback_receipt()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if old.payout_status='paid' and (new.amount is distinct from old.amount or new.payout_method is distinct from old.payout_method
    or new.payout_ref is distinct from old.payout_ref or new.proof_path is distinct from old.proof_path
    or new.transferred_at is distinct from old.transferred_at or new.receipt_snapshot is distinct from old.receipt_snapshot
    or new.paid_at is distinct from old.paid_at or new.paid_by is distinct from old.paid_by
    or new.payout_status is distinct from old.payout_status) then raise exception 'Recorded payment and receipt are immutable.'; end if;
  if new.payout_status='paid' and old.payout_status<>'paid' then
    new.receipt_snapshot:=private.make_buyback_receipt(new);
  end if;
  return new;
end $$;
-- Fill historical receipts once, before installing immutability. Keep unknown transfer dates NULL.
update public.buyback_payout p set receipt_snapshot=private.make_buyback_receipt(p) where payout_status='paid' and receipt_snapshot is null;
drop trigger if exists snapshot_buyback_receipt on public.buyback_payout;
create trigger snapshot_buyback_receipt before update on public.buyback_payout for each row execute function private.snapshot_buyback_receipt();

create or replace function public.admin_record_buyback_transfer(p_booking_id uuid,p_reference text,p_transferred_at timestamptz,p_proof_path text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.buyback_payout%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
  select * into r from public.buyback_payout where booking_id=p_booking_id for update;
  if r.payout_id is null or r.payout_method='cash' then raise exception 'A bank or DuitNow payout is required.'; end if;
  -- Retry the exact same request safely; a different second payment is never accepted.
  if r.payout_status='paid' and r.payout_ref=trim(p_reference) and r.proof_path=p_proof_path and r.transferred_at=p_transferred_at then return; end if;
  if r.payout_status<>'pending' then raise exception 'Only an accepted unpaid offer can be recorded.'; end if;
  if length(trim(coalesce(p_reference,''))) not between 4 and 60 then raise exception 'Enter the bank transaction reference (4-60 characters).'; end if;
  if p_transferred_at is null or not isfinite(p_transferred_at) or p_transferred_at>now()+interval '1 minute' or p_transferred_at<r.created_at then raise exception 'Enter a valid transfer date and time.'; end if;
  if p_proof_path is null or p_proof_path not like auth.uid()::text||'/'||p_booking_id::text||'/%'
    or not exists(select 1 from storage.objects where bucket_id='ecocycle-payout-proofs' and name=p_proof_path) then raise exception 'Upload the bank transfer proof first.'; end if;
  update public.buyback_payout set payout_status='paid',payout_ref=trim(p_reference),transferred_at=p_transferred_at,
    proof_path=p_proof_path,paid_at=now(),paid_by=auth.uid(),updated_at=now(),
    payout_events=payout_events||jsonb_build_array(jsonb_build_object('action','transfer_recorded','at',now(),'by',auth.uid())) where payout_id=r.payout_id;
end $$;
-- Older app builds must not bypass evidence validation.
create or replace function public.admin_mark_payout_paid(p_booking_id uuid,p_reference text)
returns void language plpgsql security definer set search_path='' as $$
begin raise exception 'Open Buyback payouts to record transfer time and upload proof.'; end $$;

create or replace function public.admin_note_buyback_failure(p_booking_id uuid,p_note text)
returns void language plpgsql security definer set search_path='' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
  if length(trim(coalesce(p_note,''))) not between 10 and 1000 then raise exception 'Explain the failed attempt (10-1000 characters).'; end if;
  update public.buyback_payout set payout_events=payout_events||jsonb_build_array(jsonb_build_object('action','transfer_failed','note',trim(p_note),'at',now(),'by',auth.uid())),updated_at=now()
    where booking_id=p_booking_id and payout_status='pending' and payout_method<>'cash';
  if not found then raise exception 'Pending transfer required.'; end if;
  perform private.audit('payout.transfer_failed','booking',p_booking_id::text,trim(p_note));
end $$;

create or replace function public.buyback_payout_details(p_booking_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r public.app_role:=public.current_app_role(); result jsonb;
begin
  if r is null then raise exception 'Sign in to view payment details.'; end if;
  if p_booking_id is null and r<>'admin' then raise exception 'Administrator required for the payout queue.'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('booking_id',p.booking_id,'payout_id',p.payout_id,
    'customer_name',pr.display_name,'device_name',concat_ws(' ',e.brand,e.model,e.capacity),
    'collection_status',b.booking_status,'status',p.payout_status,'method',p.payout_method,'amount',p.amount,
    'account_name',case when r='admin' then p.account_name end,
    'account_ref',case when r='admin' then p.account_ref end,'bank_name',p.bank_name,
    'reference',p.payout_ref,'paid_at',p.paid_at,'transferred_at',p.transferred_at,'received_at',p.received_at,
    'proof_path',case when r='admin' then p.proof_path end,'receipt',p.receipt_snapshot,
    'issue_status',p.issue_status,'issue_note',p.issue_note,'issue_reported_at',p.issue_reported_at,
    'resolution_note',p.resolution_note,'resolved_at',p.resolved_at,
    'events',case when r='admin' then p.payout_events else '[]'::jsonb end) order by p.created_at desc),'[]'::jsonb) into result
  from public.buyback_payout p join public.booking_appointment b on b.booking_id=p.booking_id
  join public.e_waste_item e on e.item_id=b.item_id join public.customer c on c.customer_id=p.customer_id
  join public.profiles pr on pr.id=c.user_id
  where (p_booking_id is null or p.booking_id=p_booking_id) and (r='admin' or (r='customer' and c.user_id=auth.uid())
    or (r='collector' and exists(select 1 from public.pickup_task t join public.collector co using(collector_id) where t.booking_id=p.booking_id and co.user_id=auth.uid())));
  return result;
end $$;

create or replace function public.customer_buyback_response(p_booking_id uuid,p_action text,p_note text default null)
returns void language plpgsql security definer set search_path='' as $$
declare p public.buyback_payout%rowtype;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then raise exception 'Active customer required.'; end if;
  select bp.* into p from public.buyback_payout bp join public.customer c using(customer_id)
    where bp.booking_id=p_booking_id and c.user_id=auth.uid() for update of bp;
  if p.payout_id is null or p.payout_status not in ('pending','paid') then raise exception 'No payment to review.'; end if;
  if p_action='received' then
    if p.payout_status<>'paid' then raise exception 'Wait for the payment to be recorded.'; end if;
    if p.received_at is not null then return; end if;
    update public.buyback_payout set received_at=now(),updated_at=now() where payout_id=p.payout_id;
    perform private.audit('payout.received','booking',p_booking_id::text,'Customer confirmed receipt.');
  elsif p_action='issue' then
    if p.issue_status='open' then raise exception 'Your payment issue is already open.'; end if;
    if length(trim(coalesce(p_note,''))) not between 10 and 1000 then raise exception 'Describe the payment issue (10-1000 characters).'; end if;
    update public.buyback_payout set issue_status='open',issue_note=trim(p_note),issue_reported_at=now(),resolution_note=null,resolved_at=null,resolved_by=null,
      payout_events=payout_events||jsonb_build_array(jsonb_build_object('action','issue_reported','note',trim(p_note),'at',now(),'by',auth.uid())) where payout_id=p.payout_id;
    perform private.notify_admins('admin_payout_issue','Buyback payment issue',private.ref_code('BK',p_booking_id)||': '||trim(p_note),'booking',p_booking_id,'payout_issue:'||gen_random_uuid()::text);
    perform private.audit('payout.issue_reported','booking',p_booking_id::text,trim(p_note));
  else raise exception 'Unknown payment response.';
  end if;
end $$;

create or replace function public.admin_resolve_buyback_issue(p_booking_id uuid,p_note text)
returns void language plpgsql security definer set search_path='' as $$
declare buyer uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
  if length(trim(coalesce(p_note,''))) not between 10 and 1000 then raise exception 'Enter the resolution (10-1000 characters).'; end if;
  update public.buyback_payout set issue_status='resolved',resolution_note=trim(p_note),resolved_at=now(),resolved_by=auth.uid(),
    payout_events=payout_events||jsonb_build_array(jsonb_build_object('action','issue_resolved','note',trim(p_note),'at',now(),'by',auth.uid())) where booking_id=p_booking_id and issue_status='open';
  if not found then raise exception 'Open payment issue required.'; end if;
  select c.user_id into buyer from public.buyback_payout p join public.customer c using(customer_id) where p.booking_id=p_booking_id;
  perform private.notify(buyer,'payout_issue_resolved','Payment issue update',private.ref_code('BK',p_booking_id)||': '||trim(p_note),'booking',p_booking_id,'payout_resolved:'||gen_random_uuid()::text);
  perform private.audit('payout.issue_resolved','booking',p_booking_id::text,trim(p_note));
end $$;

insert into public.notification_setting(event_key,category,audience,label) values
 ('admin_payout_issue','collection','admin','Buyback payment issue'),
 ('payout_issue_resolved','collection','customer','Buyback payment issue resolved') on conflict(event_key) do nothing;
create or replace function private.notify_payout_updated()
returns trigger language plpgsql security definer set search_path='' as $$
declare buyer uuid;
begin
  if new.payout_status is not distinct from old.payout_status then return null; end if;
  select user_id into buyer from public.customer where customer_id=new.customer_id;
  if new.payout_status='paid' then
    perform private.notify(buyer,'payout_paid','Buyback receipt ready',private.rm(new.amount)||' for '||private.ref_code('BK',new.booking_id)||' was recorded by EcoCycle via '||private.payout_method_text(new.payout_method)||'. Reference '||new.payout_ref||'. Open your payout receipt. This is not independent bank confirmation.',
      'booking',new.booking_id,'payout_paid:'||new.booking_id);
  elsif new.payout_status='pending' and new.payout_method<>'cash' then
    perform private.notify_admins('admin_payout_due','Transfer payout due',private.rm(new.amount)||' for '||private.ref_code('BK',new.booking_id)||' is awaiting transfer. Open Buyback payouts.','booking',new.booking_id,'admin_payout_due:'||new.booking_id);
  end if;
  return null;
end $$;

revoke all on function public.reserve_collector_invitation(uuid,jsonb,boolean),public.provision_invited_collector(uuid,uuid),public.activate_invited_collector(uuid) from public,anon,authenticated;
grant execute on function public.reserve_collector_invitation(uuid,jsonb,boolean),public.provision_invited_collector(uuid,uuid),public.activate_invited_collector(uuid) to service_role;
revoke all on function private.make_buyback_receipt(public.buyback_payout),private.snapshot_buyback_receipt() from public,anon,authenticated;
revoke all on function public.admin_record_buyback_transfer(uuid,text,timestamptz,text),public.admin_note_buyback_failure(uuid,text),public.buyback_payout_details(uuid),public.customer_buyback_response(uuid,text,text),public.admin_resolve_buyback_issue(uuid,text) from public,anon;
grant execute on function public.admin_record_buyback_transfer(uuid,text,timestamptz,text),public.admin_note_buyback_failure(uuid,text),public.buyback_payout_details(uuid),public.customer_buyback_response(uuid,text,text),public.admin_resolve_buyback_issue(uuid,text) to authenticated;
notify pgrst,'reload schema';
commit;
