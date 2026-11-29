-- Install after screen_scratches_20261126.sql and collection_cash_handover_20261125.sql.
begin;
alter table public.pickup_inspection add column if not exists evidence_photos jsonb not null default '[]'
  check (jsonb_typeof(evidence_photos) = 'array' and jsonb_array_length(evidence_photos) <= 5);

create or replace function private.append_inspection_evidence(p_task uuid, p_paths text[], p_stage text)
returns void language plpgsql security definer set search_path='' as $$
declare i public.pickup_inspection%rowtype; path text; photos jsonb;
begin
  select pi.* into i from public.pickup_inspection pi
    join public.pickup_task t using(pickup_task_id) join public.collector c using(collector_id)
    where pi.pickup_task_id=p_task and c.user_id=auth.uid() and public.current_app_role()='collector'
    and (p_stage='inspection' or (t.task_status='completed' and pi.offer_status='accepted')) for update of pi;
  if not found then raise exception 'An assigned inspection is required.'; end if;
  photos:=i.evidence_photos;
  foreach path in array p_paths loop
    if path is null or path !~ ('^'||auth.uid()||'/'||p_task||'/[0-9a-f-]{36}\.jpg$')
      or path=i.proof_image_url or not exists(select 1 from storage.objects where bucket_id='ecocycle-pickup-proofs' and name=path)
      then raise exception 'Invalid supporting photo.'; end if;
    if not photos @> jsonb_build_array(jsonb_build_object('path',path)) then
      photos:=photos||jsonb_build_array(jsonb_build_object('path',path,'stage',p_stage,'added_at',clock_timestamp()));
    end if;
  end loop;
  if jsonb_array_length(photos)>5 then raise exception 'An inspection can have at most six photos.'; end if;
  update public.pickup_inspection set evidence_photos=photos where pickup_task_id=p_task;
end $$;
revoke all on function private.append_inspection_evidence(uuid,text[],text) from public,anon,authenticated;

create or replace function public.collector_submit_inspection_v3(
  p_pickup_task_id uuid,p_condition_answers jsonb,p_battery_health_pct integer,p_inspection_report text,
  p_proposed_price numeric,p_proof_image_url text,p_preview_token text,p_price_adjustment_reason text,
  p_image_check jsonb,p_supporting_photos text[])
returns void language plpgsql security definer set search_path='' as $$
begin
  perform public.collector_submit_inspection_v2(p_pickup_task_id,p_condition_answers,p_battery_health_pct,
    p_inspection_report,p_proposed_price,p_proof_image_url,p_preview_token,p_price_adjustment_reason,p_image_check);
  perform private.append_inspection_evidence(p_pickup_task_id,coalesce(p_supporting_photos,'{}'),'inspection');
end $$;

create or replace function public.collector_add_handover_photos(p_task uuid,p_paths text[])
returns void language plpgsql security definer set search_path='' as $$
begin
  if coalesce(cardinality(p_paths),0) not between 1 and 5 then raise exception 'Choose up to five supporting photos.'; end if;
  perform private.append_inspection_evidence(p_task,p_paths,'handover');
end $$;
revoke all on function public.collector_submit_inspection_v3(uuid,jsonb,integer,text,numeric,text,text,text,jsonb,text[]),public.collector_add_handover_photos(uuid,text[]) from public,anon;
grant execute on function public.collector_submit_inspection_v3(uuid,jsonb,integer,text,numeric,text,text,text,jsonb,text[]),public.collector_add_handover_photos(uuid,text[]) to authenticated;

drop policy if exists "Completed collectors add handover proof" on storage.objects;
create policy "Completed collectors add handover proof" on storage.objects for insert to authenticated with check (
 bucket_id='ecocycle-pickup-proofs' and public.current_app_role()='collector' and (storage.foldername(name))[1]=auth.uid()::text
 and storage.extension(name)='jpg' and exists(select 1 from public.pickup_task t join public.collector c using(collector_id)
 where c.user_id=auth.uid() and t.task_status='completed' and t.pickup_task_id::text=(storage.foldername(name))[2]));
drop policy if exists "Customers read supporting inspection photos" on storage.objects;
create policy "Customers read supporting inspection photos" on storage.objects for select to authenticated using (
 bucket_id='ecocycle-pickup-proofs' and public.current_app_role()='customer' and exists(
 select 1 from public.pickup_inspection i join public.booking_appointment b using(booking_id) join public.customer c using(customer_id)
 where c.user_id=auth.uid() and i.evidence_photos @> jsonb_build_array(jsonb_build_object('path',storage.objects.name))));
create or replace function public.collector_submit_inspection_v2(
  p_pickup_task_id uuid, p_condition_answers jsonb, p_battery_health_pct integer,
  p_inspection_report text, p_proposed_price numeric, p_proof_image_url text,
  p_preview_token text, p_price_adjustment_reason text, p_image_check jsonb
)
returns void language plpgsql security definer set search_path = '' as $$
declare target_booking uuid; preview jsonb; confidence_value double precision;
declare declared_screen text; confirmed_screen text; consistency_value text; field_name text;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select t.booking_id into target_booking from public.pickup_task t
  join public.collector c on c.collector_id=t.collector_id
  join public.booking_appointment b on b.booking_id=t.booking_id
  where t.pickup_task_id=p_pickup_task_id and c.user_id=auth.uid()
    and t.task_status='arrived' and b.booking_status='arrived' for update of b,t;
  if target_booking is null then raise exception 'This pickup is no longer ready for inspection. Refresh the task.'; end if;
  preview := public.collector_preview_inspection(p_pickup_task_id,p_condition_answers);
  if p_preview_token is distinct from preview->>'preview_token' then
    raise exception 'The price preview changed. Refresh the suggested price and review the offer.';
  end if;
  if p_inspection_report is null or length(btrim(p_inspection_report)) not between 20 and 2000
    or p_proposed_price is null or p_proposed_price::text in ('NaN','Infinity','-Infinity')
    or p_proposed_price <= 0 or p_proposed_price > 99999999.99
    or p_proposed_price <> round(p_proposed_price,2)
    or (p_battery_health_pct is not null and p_battery_health_pct not between 0 and 100) then
    raise exception 'Enter a valid inspection report and buyback price (up to two decimal places).';
  end if;
  if p_proposed_price <> (preview->>'recommended_price')::numeric and
    length(btrim(coalesce(p_price_adjustment_reason,''))) not between 10 and 1000 then
    raise exception 'Explain why the final offer differs from the suggested price (10-1000 characters).';
  end if;
  if length(coalesce(p_price_adjustment_reason,'')) > 1000 then raise exception 'Adjustment reason is too long.'; end if;
  if coalesce(p_condition_answers->>'data_removal','') not in ('customer_removed','reset_at_facility') then
    raise exception 'Record the personal-data handling choice.';
  end if;
  if p_proof_image_url is null or p_proof_image_url not like
    auth.uid()::text || '/' || p_pickup_task_id::text || '/%.jpg' or
    not exists (select 1 from storage.objects where bucket_id='ecocycle-pickup-proofs' and name=p_proof_image_url) then
    raise exception 'Upload the on-site screen photo first.';
  end if;
  if jsonb_typeof(p_image_check) is distinct from 'object' or octet_length(p_image_check::text)>6000 then
    raise exception 'Complete the on-site photo check.';
  end if;
  foreach field_name in array array['prediction','model_version','image_sha256',
    'declared_screen_condition','confirmed_screen_condition','reason'] loop
    if jsonb_typeof(p_image_check->field_name) is distinct from 'string' then
      raise exception 'Invalid photo-check field: %.',field_name;
    end if;
  end loop;
  declared_screen := p_image_check->>'declared_screen_condition';
  confirmed_screen := p_image_check->>'confirmed_screen_condition';
  if declared_screen not in ('flawless','minor_scratches','heavy_scratches','cracked','not_working')
    or confirmed_screen is distinct from p_condition_answers->>'screen_condition'
    or p_image_check->>'prediction' not in ('cracked','scratches','no_obvious_crack','inconclusive')
    or (p_image_check->>'prediction' = 'scratches' and confirmed_screen <> declared_screen and confirmed_screen is distinct from
        private.screen_grade_for_scratches(declared_screen))
    or length(btrim(p_image_check->>'model_version')) not between 1 and 100
    or p_image_check->>'image_sha256' !~ '^[0-9A-Fa-f]{64}$'
    or length(p_image_check->>'reason') > 500 then
    raise exception 'Photo evidence must match the current screen answer.';
  end if;
  if p_image_check ? 'confidence' and jsonb_typeof(p_image_check->'confidence') <> 'null' then
    if jsonb_typeof(p_image_check->'confidence') is distinct from 'number' or
      (p_image_check->>'confidence')::numeric not between 0 and 1 then
      raise exception 'Photo confidence must be between 0 and 1.';
    end if;
    confidence_value := (p_image_check->>'confidence')::double precision;
  end if;
  consistency_value := case when p_image_check->>'prediction'='inconclusive' then 'inconclusive'
    when confirmed_screen='not_working' then 'not_applicable'
    when p_image_check->>'prediction'='scratches' then
      case when confirmed_screen in ('minor_scratches','heavy_scratches') then 'consistent' else 'possible_mismatch' end
    when (confirmed_screen='cracked')=(p_image_check->>'prediction'='cracked') then 'consistent'
    else 'possible_mismatch' end;
  if consistency_value in ('inconclusive','possible_mismatch','not_applicable') and
    length(btrim(coalesce(p_image_check->>'resolution_note',''))) not between 10 and 1000 then
    raise exception 'Record your physical check when the photo is inconclusive or differs (10-1000 characters).';
  end if;
  if length(coalesce(p_image_check->>'resolution_note',''))>1000 then raise exception 'Photo explanation is too long.'; end if;
  insert into public.pickup_inspection(pickup_task_id,booking_id,condition_answers,battery_health_pct,
    inspection_report,proposed_price,proof_image_url,recommended_price,pricing_snapshot,
    calculation_breakdown,price_adjustment_reason)
  values(p_pickup_task_id,target_booking,p_condition_answers,p_battery_health_pct,btrim(p_inspection_report),
    p_proposed_price,p_proof_image_url,(preview->>'recommended_price')::numeric,
    preview->'pricing_snapshot',preview->'calculation_breakdown',nullif(btrim(p_price_adjustment_reason),''));
  insert into public.inspection_image_check(pickup_task_id,photo_path,prediction,confidence,model_version,
    image_sha256,declared_screen_condition,confirmed_screen_condition,consistency_status,resolution_note,reason)
  values(p_pickup_task_id,p_proof_image_url,p_image_check->>'prediction',confidence_value,
    p_image_check->>'model_version',lower(p_image_check->>'image_sha256'),declared_screen,confirmed_screen,
    consistency_value,nullif(btrim(p_image_check->>'resolution_note'),''),p_image_check->>'reason');
  perform private.route_inspection_price(p_pickup_task_id);
end;
$$;
create or replace function private.inspection_review_payload(p_booking_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('booking_id',b.booking_id,'booking_status',b.booking_status,
    'device_name',concat_ws(' ',case when lower(trim(e.model))=lower(trim(e.brand)) or starts_with(lower(trim(e.model)),lower(trim(e.brand))||' ') then null else e.brand end,e.model,e.capacity),'item_id',b.item_id,
    'estimated_price',a.estimated_price,'original_answers',a.condition_answers,
    'collector_name',cp.display_name,'condition_answers',i.condition_answers,
    'battery_health_pct',i.battery_health_pct,'inspection_report',i.inspection_report,
    'proposed_price',i.proposed_price,'proof_image_url',i.proof_image_url,'evidence_photos',i.evidence_photos,'pickup_task_id',i.pickup_task_id,
    'payout_method',p.payout_method,'payout_status',p.payout_status,'cash_received',p.payout_method='cash' and p.received_at is not null,
    'offer_status',i.offer_status,'decline_reason',i.decline_reason,
    'inspected_at',i.inspected_at,'responded_at',i.responded_at,
    'process_rating',f.process_rating,'collector_rating',f.collector_rating,'rating_comment',f.comment,
    'recommended_price',i.recommended_price,'pricing_snapshot',i.pricing_snapshot,
    'calculation_breakdown',i.calculation_breakdown,'price_adjustment_reason',i.price_adjustment_reason,
    'price_review_status',i.price_review_status,'quote_version',i.quote_version,
    'price_review_note',i.price_review_note,'price_reviewed_at',i.price_reviewed_at,
    'image_check',case when ic.check_id is null then null else to_jsonb(ic) end)
  from public.booking_appointment b join public.e_waste_item e on e.item_id=b.item_id
  join public.pickup_inspection i on i.booking_id=b.booking_id
  join public.pickup_task t on t.pickup_task_id=i.pickup_task_id
  join public.collector c on c.collector_id=t.collector_id
  join public.profiles cp on cp.id=c.user_id
  left join lateral(select pa.* from public.price_appraisal pa where pa.item_id=b.item_id
    order by pa.appraised_at desc,pa.appraisal_id limit 1) a on true
  left join public.buyback_payout p on p.booking_id=b.booking_id
  left join public.collection_feedback f on f.booking_id=b.booking_id
  left join public.inspection_image_check ic on ic.pickup_task_id=i.pickup_task_id
  where b.booking_id=p_booking_id;
$$;
notify pgrst,'reload schema';
commit;
