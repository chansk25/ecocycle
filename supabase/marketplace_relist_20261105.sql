-- Run after marketplace_feedback_20261102.sql (and existing admin operations).
-- No new tables/columns. Reuses original listing, refurbishment and photo.
-- Retains all Project 1 section 4.2.2 fields and historical order snapshots.
begin;

create or replace function public.admin_marketplace_candidates()
returns table(item_id uuid, device_name text, condition_before text)
language plpgsql security definer set search_path = '' as $$
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  return query
    select i.item_id, (i.brand || ' ' || i.model || ' ' || i.capacity)::text,
      coalesce(r.condition_before, inspection.inspection_report)
    from public.e_waste_item i
    left join public.refurbishment_record r on r.item_id = i.item_id
    left join public.marketplace_product p on p.item_id = i.item_id
    left join lateral (
      select pi.inspection_report from public.booking_appointment b
      join public.pickup_inspection pi on pi.booking_id = b.booking_id
      where b.item_id = i.item_id and b.booking_status = 'completed'
        and pi.offer_status = 'accepted'
      order by b.created_at desc limit 1
    ) inspection on true
    where (r.refurbishment_id is null and inspection.inspection_report is not null)
       or (p.product_status = 'archived' and p.stock_quantity = 1
           and p.return_state in ('none','passed')
           and not exists (select 1 from public.order_item oi
             where oi.product_id = p.product_id and oi.inventory_released_at is null))
    order by i.created_at desc;
end;
$$;

create or replace function public.admin_publish_marketplace_product(
  p_item_id uuid, p_condition_after text, p_repair_note text,
  p_refurbishment_cost numeric, p_product_name text, p_price numeric,
  p_grade text, p_battery_health_pct integer, p_diagnostics text,
  p_warranty_months integer, p_image_path text
)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  target_admin uuid;
  target_item public.e_waste_item%rowtype;
  before_report text;
  new_refurbishment uuid;
  new_product uuid;
  previous public.marketplace_product%rowtype;
  existing_refurbishment public.refurbishment_record%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select a.admin_id into target_admin from public.admin a
    where a.user_id = auth.uid() and a.status = 'active';
  if target_admin is null then raise exception 'Admin record is unavailable.'; end if;
  select * into target_item from public.e_waste_item i
    where i.item_id = p_item_id for update;
  if not found then raise exception 'Device not found.'; end if;
  select * into previous from public.marketplace_product where item_id = p_item_id for update;
  select * into existing_refurbishment from public.refurbishment_record where item_id = p_item_id for update;
  if previous.product_id is not null then
    if previous.product_status <> 'archived' or previous.stock_quantity <> 1
        or previous.return_state not in ('none','passed')
        or exists (select 1 from public.order_item where product_id = previous.product_id
                   and inventory_released_at is null) then
      raise exception 'Inventory is held. Complete the refund, return receipt and inspection before relisting.';
    end if;
  end if;
  select pi.inspection_report into before_report
    from public.booking_appointment b
    join public.pickup_inspection pi on pi.booking_id = b.booking_id
    where b.item_id = p_item_id and b.booking_status = 'completed'
      and pi.offer_status = 'accepted';
  if before_report is null and previous.product_id is null then
    raise exception 'Only a completed, customer-accepted collection can be listed.';
  end if;
  if existing_refurbishment.refurbishment_id is not null and previous.product_id is null then
    raise exception 'This device is already refurbished/listed.';
  end if;
  if length(trim(coalesce(p_condition_after, ''))) < 10 or
     length(trim(coalesce(p_repair_note, ''))) < 10 or
     length(trim(coalesce(p_product_name, ''))) not between 5 and 120 or
     length(trim(coalesce(p_diagnostics, ''))) < 10 or
     p_refurbishment_cost is null or p_refurbishment_cost < 0 or
     p_price is null or p_price <= 0 or p_grade not in ('A','B','C','D') or
     p_warranty_months is null or p_warranty_months not between 0 and 24 or
     (p_battery_health_pct is not null and p_battery_health_pct not between 0 and 100) then
    raise exception 'Complete the refurbishment details and enter a valid resale price.';
  end if;
  if p_image_path is not null and (
    (p_image_path is distinct from previous.image_path and p_image_path not like auth.uid()::text || '/%.jpg') or
    not exists (select 1 from storage.objects where bucket_id = 'ecocycle-marketplace'
      and name = p_image_path)
  ) then raise exception 'Upload the product photo first.'; end if;
  if previous.product_id is not null then
    update public.refurbishment_record set condition_after = trim(p_condition_after),
      repair_note = trim(p_repair_note), refurbishment_cost = p_refurbishment_cost,
      refurbishment_status = 'listed'
    where refurbishment_id = previous.refurbishment_id;
    update public.marketplace_product set product_name = trim(p_product_name),
      price = p_price, grade = p_grade, battery_health_pct = p_battery_health_pct,
      diagnostics = trim(p_diagnostics), warranty_months = p_warranty_months,
      image_path = coalesce(p_image_path, previous.image_path), product_status = 'available',
      listed_at = now(), updated_at = now()
    where product_id = previous.product_id;
    perform private.audit('marketplace.relisted', 'product', previous.product_id::text,
      'Existing listing and refurbishment details reviewed for resale.');
    return previous.product_id;
  end if;
  insert into public.refurbishment_record(item_id, admin_id, condition_before,
    condition_after, repair_note, refurbishment_cost, refurbishment_status)
  values (p_item_id, target_admin, before_report, trim(p_condition_after),
    trim(p_repair_note), p_refurbishment_cost, 'listed')
  returning refurbishment_id into new_refurbishment;
  insert into public.marketplace_product(item_id, refurbishment_id, product_name,
    price, product_status, stock_quantity, category, brand, model, capacity,
    grade, battery_health_pct, diagnostics, warranty_months, image_path)
  values (p_item_id, new_refurbishment, trim(p_product_name), p_price,
    'available', 1, target_item.category, target_item.brand,
    target_item.model, target_item.capacity, p_grade, p_battery_health_pct,
    trim(p_diagnostics), p_warranty_months, p_image_path)
  returning product_id into new_product;
  return new_product;
end;
$$;

create or replace function public.admin_update_marketplace_product(
  p_product_id uuid, p_product_name text, p_price numeric,
  p_diagnostics text, p_warranty_months integer, p_image_path text,
  p_grade text, p_battery_health_pct integer, p_archive boolean
)
returns void language plpgsql security definer set search_path = '' as $$
declare current_status text; current_image text;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'Active admin account required.';
  end if;
  select product_status, image_path into current_status, current_image from public.marketplace_product
    where product_id = p_product_id for update;
  if current_status is null or current_status not in ('available', 'archived') then
    raise exception 'Reserved or sold products cannot be edited.';
  end if;
  if length(trim(coalesce(p_product_name,''))) not between 5 and 120 or
     p_price is null or p_price <= 0 or
     length(trim(coalesce(p_diagnostics,''))) < 10 or
     p_warranty_months is null or p_warranty_months not between 0 and 24 or
     p_grade not in ('A','B','C','D') or
     (p_battery_health_pct is not null and p_battery_health_pct not between 0 and 100) then
    raise exception 'Enter valid listing details.';
  end if;
  if p_image_path is not null and (
    (p_image_path is distinct from current_image and p_image_path not like auth.uid()::text || '/%.jpg') or
    not exists (select 1 from storage.objects where bucket_id = 'ecocycle-marketplace'
      and name = p_image_path)
  ) then raise exception 'Upload the product photo first.'; end if;
  update public.marketplace_product set product_name = trim(p_product_name),
    price = p_price, diagnostics = trim(p_diagnostics),
    warranty_months = p_warranty_months, image_path = p_image_path,
    grade = p_grade, battery_health_pct = p_battery_health_pct,
    product_status = case when p_archive then 'archived' else 'available' end,
    updated_at = now() where product_id = p_product_id;
end;
$$;


notify pgrst, 'reload schema';
commit;
