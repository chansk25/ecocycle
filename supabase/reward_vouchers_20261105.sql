-- Local review migration. Apply after shared reward foundation and tier migration.
-- No catalogue entries activated/seeded. No existing business function replaced.
begin;
create table if not exists public.reward_offer (
 offer_id uuid primary key default gen_random_uuid(), offer_key text not null check(length(trim(offer_key)) between 1 and 100),
 version integer not null check(version>0), title text not null check(length(trim(title)) between 1 and 120),
 reward_kind text not null check(reward_kind='marketplace_discount'), points_cost integer not null check(points_cost>0),
 discount_cents integer not null check(discount_cents>0), minimum_spend_cents integer not null check(minimum_spend_cents::bigint-discount_cents::bigint>=200),
 validity_days integer not null check(validity_days between 1 and 365), stock_limit integer check(stock_limit>=0),
 redeemed_count integer not null default 0 check(redeemed_count>=0), is_active boolean not null default false,
 available_from timestamptz not null default now(), available_to timestamptz,
 terms text not null check(length(trim(terms)) between 1 and 1000), created_by uuid not null references public.profiles,
 created_at timestamptz not null default now(), unique(offer_key,version),
 check(available_to is null or available_to>available_from), check(stock_limit is null or redeemed_count<=stock_limit)
);
create table if not exists public.reward_redemption (
 redemption_id uuid primary key default gen_random_uuid(), reward_account_id uuid not null references public.reward_account,
 offer_id uuid not null references public.reward_offer, reward_transaction_id uuid not null unique references public.reward_transaction deferrable initially deferred,
 idempotency_key text not null unique check(length(trim(idempotency_key)) between 1 and 160),
 redemption_status text not null default 'issued' check(redemption_status in ('issued','reserved','used','expired','cancelled')),
 issued_at timestamptz not null default now(), expires_at timestamptz not null, used_at timestamptz,
 check(expires_at>issued_at)
);
create table if not exists public.reward_voucher_reservation (
 reservation_id uuid primary key default gen_random_uuid(), redemption_id uuid not null references public.reward_redemption,
 checkout_id uuid not null references public.marketplace_checkout,
 reservation_status text not null default 'held' check(reservation_status in ('held','used','released')),
 reserved_at timestamptz not null default now(), hold_until timestamptz not null,
 released_at timestamptz, check(hold_until>reserved_at)
);
create unique index if not exists reward_one_held_entitlement on public.reward_voucher_reservation(redemption_id) where reservation_status='held';
create unique index if not exists reward_one_checkout_voucher on public.reward_voucher_reservation(checkout_id) where reservation_status in ('held','used');
alter table public.reward_offer enable row level security;
alter table public.reward_redemption enable row level security;
alter table public.reward_voucher_reservation enable row level security;
revoke all on public.reward_offer,public.reward_redemption,public.reward_voucher_reservation from public,anon,authenticated,service_role;
alter table public.marketplace_checkout add column if not exists subtotal_cents integer;
alter table public.marketplace_checkout add column if not exists discount_cents integer not null default 0;
alter table public.marketplace_checkout add column if not exists voucher_reservation_id uuid references public.reward_voucher_reservation;
alter table public.orders add column if not exists subtotal_cents integer;
alter table public.orders add column if not exists discount_cents integer not null default 0;
alter table public.orders add column if not exists redemption_id uuid references public.reward_redemption;
update public.marketplace_checkout set subtotal_cents=(total_amount*100)::integer where subtotal_cents is null;
update public.orders set subtotal_cents=(total_amount*100)::integer where subtotal_cents is null;
alter table public.marketplace_checkout alter column subtotal_cents set not null;
alter table public.orders alter column subtotal_cents set not null;

create or replace function public.get_reward_catalogue(p_after uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.customer c where c.user_id=auth.uid() and reward_private.eligible(c.customer_id))
   and public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active customer required.'; end if;
 return (select coalesce(jsonb_agg(to_jsonb(t) order by t.offer_id),'[]') from (select * from public.reward_offer
   where (public.current_app_role()='admin' or (is_active and available_from<=now() and (available_to is null or available_to>now())))
     and (p_after is null or offer_id>p_after) order by offer_id limit 21) t);
end $$;
create or replace function public.get_my_reward_vouchers(p_after uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare account uuid;
begin
 select a.reward_account_id into account from public.reward_account a join public.customer c using(customer_id)
   where c.user_id=auth.uid() and reward_private.eligible(c.customer_id);
 if account is null then raise exception 'Active customer required.'; end if;
 return (select coalesce(jsonb_agg(to_jsonb(t) order by t.redemption_id),'[]') from (
   select r.*,to_jsonb(o) as offer,
     case when r.redemption_status='issued' and r.expires_at<=now() then 'expired' else r.redemption_status end as display_status
   from public.reward_redemption r join public.reward_offer o using(offer_id)
   where r.reward_account_id=account and (p_after is null or r.redemption_id>p_after) order by r.redemption_id limit 21) t);
end $$;
create or replace function public.redeem_reward_offer(p_offer_id uuid,p_key text)
returns uuid language plpgsql security definer set search_path='' as $$
declare customer uuid; account uuid; offer public.reward_offer%rowtype; previous public.reward_redemption%rowtype;
 entitlement uuid:=gen_random_uuid(); movement uuid:=gen_random_uuid();
begin
 if p_key is null or length(trim(p_key)) not between 1 and 160 then raise exception 'Invalid redemption request.'; end if;
 perform pg_advisory_xact_lock(735031);
 select c.customer_id into customer from public.customer c where c.user_id=auth.uid() and reward_private.eligible(c.customer_id);
 if customer is null then raise exception 'Active customer required.'; end if;
 account:=reward_private.provision(customer);
 perform 1 from public.reward_account where reward_account_id=account for update;
 select * into previous from public.reward_redemption where idempotency_key=p_key;
 if previous.redemption_id is not null then
   if previous.reward_account_id<>account or previous.offer_id is distinct from p_offer_id then raise exception 'Conflicting redemption retry.'; end if;
   return previous.redemption_id;
 end if;
 select * into offer from public.reward_offer where offer_id=p_offer_id for update;
 if offer.offer_id is null or not offer.is_active or offer.available_from>now() or offer.available_to<=now()
   or (offer.stock_limit is not null and offer.redeemed_count>=offer.stock_limit) then raise exception 'Voucher is unavailable.'; end if;
 if (select total_points from public.reward_account where reward_account_id=account)<offer.points_cost then raise exception 'Not enough reward points.'; end if;
 insert into public.reward_redemption(redemption_id,reward_account_id,offer_id,reward_transaction_id,idempotency_key,expires_at)
   values(entitlement,account,p_offer_id,movement,p_key,now()+make_interval(days=>offer.validity_days));
 insert into public.reward_transaction(reward_transaction_id,reward_account_id,source_type,source_id,points,transaction_type,
   idempotency_key,balance_after,actor_user_id)
   values(movement,account,'reward_redemption',entitlement,-offer.points_cost,'redeem','redeem:'||entitlement,0,auth.uid());
 update public.reward_offer set redeemed_count=redeemed_count+1 where offer_id=p_offer_id;
 return entitlement;
end $$;
create or replace function public.admin_create_reward_offer(p_offer jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare o public.reward_offer%rowtype; id uuid;
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.'; end if;
 perform pg_advisory_xact_lock(735033);
 o:=jsonb_populate_record(null::public.reward_offer,p_offer);
 insert into public.reward_offer(offer_key,version,title,reward_kind,points_cost,discount_cents,minimum_spend_cents,
   validity_days,stock_limit,available_from,available_to,terms,created_by)
 values(o.offer_key,(select coalesce(max(version),0)+1 from public.reward_offer where offer_key=o.offer_key),o.title,
   'marketplace_discount',o.points_cost,o.discount_cents,o.minimum_spend_cents,o.validity_days,o.stock_limit,
   coalesce(o.available_from,now()),o.available_to,o.terms,auth.uid()) returning offer_id into id;
 insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary)
   values(auth.uid(),'admin','reward.offer_created','reward_offer',id::text,'Created inactive voucher offer');
 return id;
end $$;
create or replace function public.admin_publish_reward_offer(p_offer_id uuid,p_active boolean)
returns void language plpgsql security definer set search_path='' as $$
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.'; end if;
 if p_active is null then raise exception 'Choose publication state.'; end if;
 update public.reward_offer set is_active=p_active where offer_id=p_offer_id;
 if not found then raise exception 'Voucher offer not found.'; end if;
 insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary)
   values(auth.uid(),'admin','reward.offer_published','reward_offer',p_offer_id::text,'Changed voucher publication');
end $$;
create or replace function reward_private.guard_offer()
returns trigger language plpgsql set search_path='' as $$
begin
 if tg_op='DELETE' then raise exception 'Voucher versions are retained.'; end if;
 if (to_jsonb(new)-'is_active'-'redeemed_count')<>(to_jsonb(old)-'is_active'-'redeemed_count') then raise exception 'Create a new voucher version.'; end if;
 return new;
end $$;
drop trigger if exists reward_offer_immutable on public.reward_offer;
create trigger reward_offer_immutable before update or delete on public.reward_offer for each row execute function reward_private.guard_offer();

-- Optional service-only hook after canonical stock reservation, before payment.
create or replace function public.marketplace_apply_reward_voucher(p_checkout_id uuid,p_customer_user_id uuid,p_redemption_id uuid,p_expected_total_cents integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare co public.marketplace_checkout%rowtype; voucher public.reward_redemption%rowtype; offer public.reward_offer%rowtype; reservation uuid;
begin
 if auth.role() is distinct from 'service_role' then raise exception 'Server only.'; end if;
 perform 1 from public.profiles where id=p_customer_user_id for update;
 select * into co from public.marketplace_checkout where checkout_id=p_checkout_id for update;
 if co.checkout_id is null or co.checkout_status<>'creating' or co.stripe_session_id is not null
   or not exists(select 1 from public.customer c where c.customer_id=co.customer_id and c.user_id=p_customer_user_id and reward_private.eligible(c.customer_id)) then
   raise exception 'Checkout is unavailable.'; end if;
 select r.* into voucher from public.reward_redemption r join public.reward_account a using(reward_account_id)
   where r.redemption_id=p_redemption_id and a.customer_id=co.customer_id for update of r;
 if co.voucher_reservation_id is not null then
   if exists(select 1 from public.reward_voucher_reservation where reservation_id=co.voucher_reservation_id and redemption_id=p_redemption_id)
     and (co.total_amount*100)::integer=p_expected_total_cents then return jsonb_build_object('total_cents',p_expected_total_cents); end if;
   raise exception 'Checkout already has a voucher.';
 end if;
 if voucher.redemption_id is null or voucher.redemption_status<>'issued' or voucher.expires_at<=now() then raise exception 'Voucher is unavailable or expired.'; end if;
 select * into offer from public.reward_offer where offer_id=voucher.offer_id;
 -- Issued benefits survive catalogue deactivation. No stacking, cash change or
 -- zero-payment path; MYR minimum payable amount is RM2 (Stripe currencies docs).
 if co.subtotal_cents<offer.minimum_spend_cents or co.subtotal_cents-offer.discount_cents<200 then raise exception 'Order does not meet voucher minimum spend.'; end if;
 if p_expected_total_cents is distinct from co.subtotal_cents-offer.discount_cents then raise exception 'Voucher total changed. Review the order again.'; end if;
 insert into public.reward_voucher_reservation(redemption_id,checkout_id,hold_until)
   values(p_redemption_id,p_checkout_id,now()+interval '35 minutes') returning reservation_id into reservation;
 update public.reward_redemption set redemption_status='reserved' where redemption_id=p_redemption_id;
 update public.marketplace_checkout set discount_cents=offer.discount_cents,total_amount=(subtotal_cents-offer.discount_cents)/100.0,
   voucher_reservation_id=reservation where checkout_id=p_checkout_id;
 return jsonb_build_object('total_cents',p_expected_total_cents);
end $$;
create or replace function reward_private.checkout_snapshot()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.voucher_reservation_id is null then new.subtotal_cents:=(new.total_amount*100)::integer; new.discount_cents:=0;
 elsif new.subtotal_cents-new.discount_cents<>(new.total_amount*100)::integer then raise exception 'Inconsistent voucher checkout amount.'; end if;
 return new;
end $$;
drop trigger if exists reward_checkout_snapshot on public.marketplace_checkout;
create trigger reward_checkout_snapshot before insert or update on public.marketplace_checkout for each row execute function reward_private.checkout_snapshot();
create or replace function reward_private.checkout_settlement()
returns trigger language plpgsql security definer set search_path='' as $$
declare r public.reward_voucher_reservation%rowtype;
begin
 if new.voucher_reservation_id is null or old.checkout_status=new.checkout_status then return new; end if;
 select * into r from public.reward_voucher_reservation where reservation_id=new.voucher_reservation_id for update;
 perform 1 from public.reward_redemption where redemption_id=r.redemption_id for update;
 if new.checkout_status='paid' then
   if r.reservation_status<>'held' then raise exception 'Voucher reservation requires payment reconciliation.'; end if;
   update public.reward_voucher_reservation set reservation_status='used' where reservation_id=r.reservation_id;
   update public.reward_redemption set redemption_status='used',used_at=now() where redemption_id=r.redemption_id;
 elsif new.checkout_status='expired' and r.reservation_status='held' then
   update public.reward_voucher_reservation set reservation_status='released',released_at=now() where reservation_id=r.reservation_id;
   update public.reward_redemption set redemption_status=case when expires_at<=now() then 'expired' else 'issued' end where redemption_id=r.redemption_id;
 end if;
 return new;
end $$;
drop trigger if exists reward_checkout_settlement on public.marketplace_checkout;
create trigger reward_checkout_settlement after update of checkout_status on public.marketplace_checkout for each row execute function reward_private.checkout_settlement();
create or replace function reward_private.order_voucher_snapshot()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 select c.subtotal_cents,c.discount_cents,r.redemption_id into new.subtotal_cents,new.discount_cents,new.redemption_id
   from public.marketplace_checkout c left join public.reward_voucher_reservation r on r.reservation_id=c.voucher_reservation_id
   where c.checkout_id=new.checkout_id;
 if new.subtotal_cents is null then new.subtotal_cents:=(new.total_amount*100)::integer; new.discount_cents:=0; end if;
 return new;
end $$;
drop trigger if exists reward_order_snapshot on public.orders;
create trigger reward_order_snapshot before insert on public.orders for each row execute function reward_private.order_voucher_snapshot();
create or replace function reward_private.restore_refunded_voucher()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 if new.order_status='refunded' and old.order_status is distinct from 'refunded' and new.redemption_id is not null then
   -- Canonical refund completion updates payment before marking the order refunded.
   if not exists(select 1 from public.payment where order_id=new.order_id and payment_status='refunded' and amount=new.total_amount) then
     raise exception 'Verified full refund is required to restore voucher.'; end if;
   update public.reward_redemption set redemption_status=case when expires_at>now() then 'issued' else 'expired' end,used_at=null
     where redemption_id=new.redemption_id and redemption_status='used';
 end if;
 return new;
end $$;
drop trigger if exists reward_restore_full_refund on public.orders;
create trigger reward_restore_full_refund after update of order_status on public.orders for each row execute function reward_private.restore_refunded_voucher();

revoke all on all functions in schema reward_private from public,anon,authenticated,service_role;
revoke all on function public.get_reward_catalogue(uuid),public.get_my_reward_vouchers(uuid),public.redeem_reward_offer(uuid,text),
 public.admin_create_reward_offer(jsonb),public.admin_publish_reward_offer(uuid,boolean),public.marketplace_apply_reward_voucher(uuid,uuid,uuid,integer) from public,anon,authenticated,service_role;
grant execute on function public.get_reward_catalogue(uuid),public.get_my_reward_vouchers(uuid),public.redeem_reward_offer(uuid,text),
 public.admin_create_reward_offer(jsonb),public.admin_publish_reward_offer(uuid,boolean) to authenticated;
grant execute on function public.marketplace_apply_reward_voucher(uuid,uuid,uuid,integer) to service_role;
notify pgrst,'reload schema';
commit;
