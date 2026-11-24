-- Apply after marketplace_relist_20261105.sql. Cover photos remain in image_path.
begin;
alter table public.marketplace_product add column if not exists extra_image_paths text[]
  check (cardinality(extra_image_paths) <= 5);

-- Apply the reference gallery only to the seeded demo device. Preserve later admin choices.
update public.marketplace_product
set extra_image_paths=array['assets/marketplace/iphone15pro_camera.jpg','assets/marketplace/iphone15pro_design.jpg']
where product_id='ec0c0000-0000-4000-8000-000000000601' and extra_image_paths is null;

create or replace function private.save_listing_gallery(
  p_id uuid, p_paths text[], p_expected text[]
) returns void language plpgsql set search_path = '' as $$
declare previous text[]; photo text;
begin
  select extra_image_paths into strict previous from public.marketplace_product
    where product_id=p_id for update;
  if previous is distinct from p_expected then
    raise exception 'Photos changed since you opened this listing. Reopen it and try again.';
  end if;
  if p_paths is null or cardinality(p_paths)>5 or
      cardinality(p_paths) <> (select count(distinct path) from unnest(p_paths) path) then
    raise exception 'Choose up to five distinct additional photos.';
  end if;
  foreach photo in array p_paths loop
    if p_id='ec0c0000-0000-4000-8000-000000000601' and photo in
        ('assets/marketplace/iphone15pro_camera.jpg','assets/marketplace/iphone15pro_design.jpg') then continue; end if;
    if (split_part(photo,'/',1) is distinct from auth.uid()::text and not (photo=any(coalesce(previous,'{}'))))
      or not exists(select from storage.objects where bucket_id='ecocycle-marketplace' and name=photo)
      then raise exception 'Upload the listing photo first.'; end if;
  end loop;
  update public.marketplace_product set extra_image_paths=p_paths where product_id=p_id;
end $$;
revoke all on function private.save_listing_gallery(uuid,text[],text[]) from public, anon, authenticated;

create or replace function public.admin_publish_marketplace_product_gallery(
 p_item_id uuid, p_condition_after text, p_repair_note text, p_refurbishment_cost numeric,
 p_product_name text, p_price numeric, p_grade text, p_battery_health_pct integer,
 p_diagnostics text, p_warranty_months integer, p_image_path text,
 p_extra_image_paths text[], p_expected_extra_paths text[]
) returns uuid language plpgsql security definer set search_path='' as $$
declare product uuid;
begin
  product:=public.admin_publish_marketplace_product(p_item_id,p_condition_after,p_repair_note,p_refurbishment_cost,
    p_product_name,p_price,p_grade,p_battery_health_pct,p_diagnostics,p_warranty_months,p_image_path);
  perform private.save_listing_gallery(product,p_extra_image_paths,p_expected_extra_paths);
  return product;
end $$;

create or replace function public.admin_update_marketplace_product_gallery(
 p_product_id uuid,p_product_name text,p_price numeric,p_diagnostics text,p_warranty_months integer,
 p_image_path text,p_grade text,p_battery_health_pct integer,p_archive boolean,
 p_extra_image_paths text[], p_expected_extra_paths text[]
) returns void language plpgsql security definer set search_path='' as $$
begin
  perform public.admin_update_marketplace_product(p_product_id,p_product_name,p_price,p_diagnostics,
    p_warranty_months,p_image_path,p_grade,p_battery_health_pct,p_archive);
  perform private.save_listing_gallery(p_product_id,p_extra_image_paths,p_expected_extra_paths);
end $$;
revoke all on function public.admin_publish_marketplace_product_gallery(uuid,text,text,numeric,text,numeric,text,integer,text,integer,text,text[],text[]),
 public.admin_update_marketplace_product_gallery(uuid,text,numeric,text,integer,text,text,integer,boolean,text[],text[]) from public,anon;
grant execute on function public.admin_publish_marketplace_product_gallery(uuid,text,text,numeric,text,numeric,text,integer,text,integer,text,text[],text[]),
 public.admin_update_marketplace_product_gallery(uuid,text,numeric,text,integer,text,text,integer,boolean,text[],text[]) to authenticated;
notify pgrst,'reload schema';
commit;
