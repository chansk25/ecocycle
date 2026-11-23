-- Run after the existing Marketplace, Buyback and Marketplace purchase rewards migrations.
begin;
create table if not exists private.checkout_submission (
  checkout_id uuid primary key references public.marketplace_checkout(checkout_id) on delete cascade,
  request_form text,
  stripe_context text,
  submitted_at timestamptz
);
revoke all on private.checkout_submission from public,anon,authenticated;

create or replace function public.marketplace_reserve_reviewable_checkout(p_customer_user_id uuid,p_items jsonb,p_delivery_address text)
returns uuid language plpgsql security definer set search_path='' as $$
declare id uuid;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  id := public.marketplace_reserve_checkout(p_customer_user_id,p_items,p_delivery_address);
  insert into private.checkout_submission(checkout_id) values(id);
  return id;
end $$;

create or replace function public.marketplace_begin_submission(p_checkout_id uuid,p_form text,p_stripe_context text)
returns void language plpgsql security definer set search_path='' as $$
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  perform 1 from public.marketplace_checkout where checkout_id=p_checkout_id and checkout_status='creating' for update;
  if not found then raise exception 'Checkout closed.'; end if;
  update private.checkout_submission set request_form=p_form,submitted_at=now(),stripe_context=p_stripe_context
    where checkout_id=p_checkout_id and submitted_at is null and length(p_form)>0;
  if not found then raise exception 'Checkout already submitted.'; end if;
end $$;

-- Serialize with begin_submission. No journal means an older, unknown attempt.
create or replace function public.marketplace_review_submission(p_checkout_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare co public.marketplace_checkout%rowtype; attempt private.checkout_submission%rowtype;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  select * into strict co from public.marketplace_checkout where checkout_id=p_checkout_id for update;
  if co.checkout_status='creating' and co.stripe_session_id is null then
    select * into attempt from private.checkout_submission where checkout_id=p_checkout_id;
    if found and attempt.submitted_at is null then
      if co.created_at > now()-interval '2 minutes' then return jsonb_build_object('state','preparing'); end if;
      perform public.marketplace_release_checkout(p_checkout_id);
      return jsonb_build_object('state','expired');
    end if;
  end if;
  return jsonb_build_object('state',co.checkout_status,'session_id',co.stripe_session_id,
    'created_at',co.created_at,'cents',round(co.total_amount*100),'form',attempt.request_form,'submitted_at',attempt.submitted_at,'stripe_context',attempt.stripe_context);
end $$;

-- Recheck under lock after the external lookup. A concurrent webhook or attached
-- session takes precedence over the earlier observation that nothing matched.
create or replace function public.marketplace_release_unmatched_submission(p_checkout_id uuid,p_context text,p_submitted_at timestamptz)
returns text language plpgsql security definer set search_path='' as $$
declare co public.marketplace_checkout%rowtype;
begin
  if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
  select * into strict co from public.marketplace_checkout where checkout_id=p_checkout_id for update;
  if co.checkout_status in ('paid','expired') then return co.checkout_status::text; end if;
  if co.checkout_status<>'creating' or co.stripe_session_id is not null or not exists(
    select 1 from private.checkout_submission where checkout_id=p_checkout_id and stripe_context=p_context
      and submitted_at=p_submitted_at and request_form is not null
  ) then return 'processing'; end if;
  perform public.marketplace_release_checkout(p_checkout_id);
  return 'expired';
end $$;
revoke all on function public.marketplace_release_unmatched_submission(uuid,text,timestamptz) from public,anon,authenticated;
grant execute on function public.marketplace_release_unmatched_submission(uuid,text,timestamptz) to service_role;

create or replace function private.remove_settled_submission() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if new.checkout_status in ('open','paid','expired') then
    delete from private.checkout_submission where checkout_id=new.checkout_id;
  end if;
  return new;
end $$;
drop trigger if exists checkout_submission_cleanup on public.marketplace_checkout;
create trigger checkout_submission_cleanup after update of checkout_status on public.marketplace_checkout
for each row execute function private.remove_settled_submission();

create or replace function public.admin_checkout_review_queue() returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('checkout_id',checkout_id,'amount',total_amount,
    'created_at',created_at) order by created_at,checkout_id) from public.marketplace_checkout
    where checkout_status='creating' and stripe_session_id is null and created_at<=now()-interval '2 minutes'),'[]'::jsonb);
end $$;

create or replace function public.payment_reward_wallet() returns jsonb
language plpgsql security definer set search_path='' as $$
declare wallet jsonb; receipts jsonb;
begin
  wallet:=public.get_reward_wallet();
  select jsonb_agg(jsonb_build_object('order_id',r.order_id,'points',r.points,'eligible_at',r.eligible_at,
    'held',exists(select 1 from public.return_request q where q.order_id=o.order_id and q.status in ('approved','requested')))
    order by r.eligible_at nulls last,r.order_id) into receipts
    from reward_private.marketplace_purchase_reward r join public.orders o using(order_id)
    join public.customer c using(customer_id)
    where c.user_id=auth.uid() and r.state='pending' and r.points>0 and c.customer_id=(wallet->>'customer_id')::uuid;
  return wallet||jsonb_build_object('pending_purchases',coalesce(receipts,'[]'::jsonb));
end $$;

revoke all on function public.marketplace_reserve_reviewable_checkout(uuid,jsonb,text),public.marketplace_begin_submission(uuid,text,text),public.marketplace_review_submission(uuid),private.remove_settled_submission() from public,anon,authenticated;
grant execute on function public.marketplace_reserve_reviewable_checkout(uuid,jsonb,text),public.marketplace_begin_submission(uuid,text,text),public.marketplace_review_submission(uuid) to service_role;
revoke all on function public.admin_checkout_review_queue(),public.payment_reward_wallet() from public,anon;
grant execute on function public.admin_checkout_review_queue(),public.payment_reward_wallet() to authenticated;

create or replace function public.admin_record_checked_transfer(p_booking_id uuid,p_reference text,p_transferred_at timestamptz,p_proof_path text,p_checked uuid[])
returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.buyback_payout%rowtype; matches uuid[];
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
  select * into r from public.buyback_payout where booking_id=p_booking_id for update;
  if r.payout_id is null or r.payout_method='cash' then raise exception 'A bank or DuitNow payout is required.'; end if;
  -- Retry the exact same request safely; a different second payment is never accepted.
  if r.payout_status='paid' and r.payout_ref=trim(p_reference) and r.proof_path=p_proof_path and r.transferred_at=p_transferred_at then return '[]'::jsonb; end if;
  if r.payout_status<>'pending' then raise exception 'Only an accepted unpaid offer can be recorded.'; end if;
  if length(trim(coalesce(p_reference,''))) not between 4 and 60 then raise exception 'Enter the bank transaction reference (4-60 characters).'; end if;
  if p_transferred_at is null or not isfinite(p_transferred_at) or p_transferred_at>now()+interval '1 minute' or p_transferred_at<r.created_at then raise exception 'Enter a valid transfer date and time.'; end if;
  if p_proof_path is null or p_proof_path not like auth.uid()::text||'/'||p_booking_id::text||'/%'
    or not exists(select 1 from storage.objects where bucket_id='ecocycle-payout-proofs' and name=p_proof_path) then raise exception 'Upload the bank transfer proof first.'; end if;
  perform pg_advisory_xact_lock(hashtextextended(lower(trim(p_reference)),918));
  select coalesce(array_agg(booking_id order by booking_id),'{}'::uuid[]) into matches
    from public.buyback_payout where booking_id<>p_booking_id and payout_status='paid'
      and payout_method=r.payout_method and amount=r.amount and lower(trim(payout_ref))=lower(trim(p_reference));
  if cardinality(matches)>0 and matches is distinct from p_checked then return to_jsonb(matches); end if;
  if cardinality(matches)>0 then
    perform private.audit('payout.duplicate_reference_reviewed','booking',p_booking_id::text,
      'Administrator checked a repeated transfer reference',jsonb_build_object('related_bookings',matches));
  end if;
  update public.buyback_payout set payout_status='paid',payout_ref=trim(p_reference),transferred_at=p_transferred_at,
    proof_path=p_proof_path,paid_at=now(),paid_by=auth.uid(),updated_at=now(),
    payout_events=payout_events||jsonb_build_array(jsonb_build_object('action','transfer_recorded','at',now(),'by',auth.uid())) where payout_id=r.payout_id;
  return '[]'::jsonb;
end $$;
create or replace function public.admin_record_buyback_transfer(p_booking_id uuid,p_reference text,p_transferred_at timestamptz,p_proof_path text)
returns void language plpgsql security definer set search_path='' as $$
begin
  if public.admin_record_checked_transfer(p_booking_id,p_reference,p_transferred_at,p_proof_path,'{}'::uuid[]) <> '[]'::jsonb then
    raise exception 'This transfer reference is already recorded. Review the matching booking in Buyback payouts.';
  end if;
end $$;
revoke all on function public.admin_record_checked_transfer(uuid,text,timestamptz,text,uuid[]) from public,anon;
grant execute on function public.admin_record_checked_transfer(uuid,text,timestamptz,text,uuid[]) to authenticated;
-- Read the actual order by its key even if a caller constructs a composite argument.
create or replace function public.refund_voucher_outcome(public.orders) returns text
language sql stable security definer set search_path='' as $$
  select case when r.refunded_at>=v.expires_at then 'expired' when r.refunded_at is not null then 'restored' end
    from public.orders o join public.customer c using(customer_id)
    join public.reward_redemption v on v.redemption_id=o.redemption_id
    join public.return_request r on r.order_id=o.order_id and r.status='refunded'
    where o.order_id=($1).order_id and o.order_status='refunded'
      and (c.user_id=auth.uid() or public.current_app_role()='admin') limit 1
$$;
revoke all on function public.refund_voucher_outcome(public.orders) from public,anon;
grant execute on function public.refund_voucher_outcome(public.orders) to authenticated;
notify pgrst,'reload schema';
commit;
