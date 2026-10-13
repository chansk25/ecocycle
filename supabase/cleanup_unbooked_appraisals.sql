-- One-time cleanup for an account's old, unbooked quote records.
-- Replace YOUR_LOGIN_EMAIL before running in the Supabase SQL Editor.
-- Any item with a booking (including cancelled bookings), a final price, or
-- an appraisal outside estimated/manual_review is deliberately preserved.
-- Review the candidate SELECT first. Do not run this from the mobile app.

select i.item_id, i.brand, i.model, i.capacity, i.image_url
from public.e_waste_item i
join public.customer c on c.customer_id = i.customer_id
join auth.users u on u.id = c.user_id
where lower(u.email) = lower('YOUR_LOGIN_EMAIL')
  and exists (
    select 1 from public.price_appraisal a where a.item_id = i.item_id
  )
  and not exists (
    select 1 from public.booking_appointment b where b.item_id = i.item_id
  )
  and not exists (
    select 1 from public.price_appraisal a
    where a.item_id = i.item_id
      and (a.final_price is not null
        or a.appraisal_status not in ('estimated', 'manual_review'))
  );

-- Run the transaction below only after checking the SELECT above.
begin;

create temporary table ecocycle_unbooked_cleanup on commit drop as
select i.item_id
from public.e_waste_item i
join public.customer c on c.customer_id = i.customer_id
join auth.users u on u.id = c.user_id
where lower(u.email) = lower('YOUR_LOGIN_EMAIL')
  and exists (
    select 1 from public.price_appraisal a where a.item_id = i.item_id
  )
  and not exists (
    select 1 from public.booking_appointment b where b.item_id = i.item_id
  )
  and not exists (
    select 1 from public.price_appraisal a
    where a.item_id = i.item_id
      and (a.final_price is not null
        or a.appraisal_status not in ('estimated', 'manual_review'))
  );

delete from public.price_appraisal a
using ecocycle_unbooked_cleanup candidate
where a.item_id = candidate.item_id;

delete from public.e_waste_item i
using ecocycle_unbooked_cleanup candidate
where i.item_id = candidate.item_id;

commit;

-- Storage objects at the image_url paths are not deleted by SQL. Remove any
-- listed photos separately from the private ecocycle-appraisals bucket.
