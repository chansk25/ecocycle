-- Run after profile_setup.sql, appraisal_setup.sql, and appraisal_all_estimates.sql.
-- Project 1 section 4.2.2: all eight booking_appointment attributes are retained.
begin;

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create table if not exists public.booking_appointment (
  booking_id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customer(customer_id),
  item_id uuid not null references public.e_waste_item(item_id),
  pickup_address varchar(255) not null,
  pickup_date date not null,
  pickup_time varchar(20) not null,
  booking_status varchar(30) not null default 'pending'
    check (booking_status in (
      'pending', 'confirmed', 'assigned', 'en_route', 'arrived',
      'completed', 'cancelled', 'rejected'
    )),
  created_at timestamptz not null default now(),
  constraint booking_pickup_address_not_blank check (length(trim(pickup_address)) >= 10),
  constraint booking_pickup_time_valid check (pickup_time in (
    '09:00-11:00', '11:00-13:00', '14:00-16:00', '16:00-18:00'
  ))
);

create index if not exists booking_appointment_customer_created_idx
  on public.booking_appointment(customer_id, created_at desc);
create index if not exists booking_appointment_date_status_idx
  on public.booking_appointment(pickup_date, booking_status);
create unique index if not exists booking_appointment_one_live_item_idx
  on public.booking_appointment(item_id)
  where booking_status not in ('cancelled', 'rejected');

alter table public.booking_appointment enable row level security;
drop policy if exists "Customers read own bookings" on public.booking_appointment;
create policy "Customers read own bookings" on public.booking_appointment
for select to authenticated using (
  customer_id in (
    select c.customer_id from public.customer c where c.user_id = auth.uid()
  ) or public.current_app_role() = 'admin'
);
drop policy if exists "Admins update booking status" on public.booking_appointment;
create policy "Admins update booking status" on public.booking_appointment
for update to authenticated using (public.current_app_role() = 'admin')
with check (public.current_app_role() = 'admin');

revoke all on public.booking_appointment from public, anon, authenticated;
grant select, update(booking_status) on public.booking_appointment to authenticated;

create or replace function private.check_customer_pickup_date(
  p_pickup_date date, p_pickup_time text
)
returns void language plpgsql set search_path = '' as $$
declare
  today_kl date := (now() at time zone 'Asia/Kuala_Lumpur')::date;
begin
  if p_pickup_date is null or p_pickup_date < today_kl + 1
      or p_pickup_date > today_kl + 30 then
    raise exception 'Choose a pickup date within the next 30 days, starting tomorrow.';
  end if;
  if p_pickup_time is null or p_pickup_time not in (
    '09:00-11:00', '11:00-13:00', '14:00-16:00', '16:00-18:00'
  ) then
    raise exception 'Choose a valid pickup time slot.';
  end if;
end;
$$;

create or replace function private.create_customer_booking(
  p_item_id uuid, p_pickup_address text, p_pickup_date date, p_pickup_time text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  owner_id uuid;
  new_id uuid;
begin
  if auth.uid() is null or public.current_app_role() is distinct from
      'customer'::public.app_role then
    raise exception 'An active customer account is required.';
  end if;
  if p_pickup_address is null or length(trim(p_pickup_address)) not between 10 and 255 then
    raise exception 'Enter a pickup address between 10 and 255 characters.';
  end if;
  perform private.check_customer_pickup_date(p_pickup_date, p_pickup_time);
  select c.customer_id into owner_id from public.customer c
  where c.user_id = auth.uid() and c.customer_status = 'active';
  if owner_id is null then
    raise exception 'Customer profile is unavailable.';
  end if;
  if not exists (
    select 1 from public.e_waste_item i
    join public.price_appraisal a on a.item_id = i.item_id
    where i.item_id = p_item_id and i.customer_id = owner_id
      and a.estimated_price is not null
      and a.appraisal_status in ('estimated', 'confirmed')
  ) then
    raise exception 'Complete a buyback estimate for this device first.';
  end if;
  insert into public.booking_appointment (
    customer_id, item_id, pickup_address, pickup_date, pickup_time
  ) values (
    owner_id, p_item_id, trim(p_pickup_address), p_pickup_date, p_pickup_time
  ) returning booking_id into new_id;
  return new_id;
exception when unique_violation then
  raise exception 'This device already has a booking.';
end;
$$;

create or replace function public.create_customer_booking(
  p_item_id uuid, p_pickup_address text, p_pickup_date date, p_pickup_time text
)
returns uuid language sql security invoker set search_path = '' as $$
  select private.create_customer_booking(
    p_item_id, p_pickup_address, p_pickup_date, p_pickup_time
  );
$$;

create or replace function private.change_customer_booking(
  p_booking_id uuid, p_action text, p_pickup_date date, p_pickup_time text
)
returns void language plpgsql security definer set search_path = '' as $$
declare
  owner_id uuid;
  current_status text;
begin
  if auth.uid() is null or public.current_app_role() is distinct from
      'customer'::public.app_role then
    raise exception 'An active customer account is required.';
  end if;
  select b.booking_status into current_status
  from public.booking_appointment b
  join public.customer c on c.customer_id = b.customer_id
  where b.booking_id = p_booking_id and c.user_id = auth.uid()
  for update of b;
  if current_status is null then
    raise exception 'Booking not found.';
  end if;
  if current_status not in ('pending', 'confirmed') then
    raise exception 'This booking can no longer be changed.';
  end if;
  if p_action = 'cancel' then
    update public.booking_appointment set booking_status = 'cancelled'
    where booking_id = p_booking_id;
  elsif p_action = 'reschedule' then
    perform private.check_customer_pickup_date(p_pickup_date, p_pickup_time);
    update public.booking_appointment
    set pickup_date = p_pickup_date, pickup_time = p_pickup_time,
        booking_status = 'pending'
    where booking_id = p_booking_id;
  else
    raise exception 'Invalid booking action.';
  end if;
end;
$$;

create or replace function public.change_customer_booking(
  p_booking_id uuid, p_action text, p_pickup_date date default null,
  p_pickup_time text default null
)
returns void language sql security invoker set search_path = '' as $$
  select private.change_customer_booking(
    p_booking_id, p_action, p_pickup_date, p_pickup_time
  );
$$;

revoke execute on function private.check_customer_pickup_date(date, text)
  from public, anon, authenticated;
revoke execute on function private.create_customer_booking(uuid, text, date, text)
  from public, anon;
revoke execute on function private.change_customer_booking(uuid, text, date, text)
  from public, anon;
revoke execute on function public.create_customer_booking(uuid, text, date, text)
  from public, anon;
revoke execute on function public.change_customer_booking(uuid, text, date, text)
  from public, anon;
grant execute on function private.create_customer_booking(uuid, text, date, text)
  to authenticated;
grant execute on function private.change_customer_booking(uuid, text, date, text)
  to authenticated;
grant execute on function public.create_customer_booking(uuid, text, date, text)
  to authenticated;
grant execute on function public.change_customer_booking(uuid, text, date, text)
  to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
      and not exists (
        select 1 from pg_publication_tables
        where pubname = 'supabase_realtime' and schemaname = 'public'
          and tablename = 'booking_appointment'
      ) then
    alter publication supabase_realtime add table public.booking_appointment;
  end if;
end $$;

notify pgrst, 'reload schema';
commit;
