-- Run after onsite_appraisal_20261116.sql. Additive and rerunnable.
-- Existing offers remain valid; only new/revised offers enter the approval gate.
begin;
alter table public.pickup_inspection
  add column if not exists price_review_status text not null default 'not_required'
    check (price_review_status in ('not_required','pending','approved','rejected')),
  add column if not exists quote_version integer not null default 1 check (quote_version > 0),
  add column if not exists price_reviewed_by uuid references public.profiles(id),
  add column if not exists price_reviewed_at timestamptz,
  add column if not exists price_review_note text,
  add column if not exists price_review_history jsonb not null default '[]'::jsonb;
alter table public.pickup_inspection drop constraint if exists pickup_inspection_offer_status_check;
alter table public.pickup_inspection add constraint pickup_inspection_offer_status_check
  check (offer_status in ('pending_customer','accepted','declined','pending_admin','revision_required'));

insert into public.notification_setting(event_key,category,audience,label) values
 ('admin_price_review','collection','admin','Manual collection price needs approval'),
 ('collector_price_review','collection','collector','Manual collection price reviewed'),
 ('customer_price_review','collection','customer','Inspected quote awaiting approval')
on conflict(event_key) do nothing;

create or replace function private.inspection_price_needs_review(p_recommended numeric,p_proposed numeric)
returns boolean language sql immutable set search_path='' as $$
 select p_recommended is null or p_recommended<=0 or
   abs(p_proposed-p_recommended)>least(p_recommended*0.10,100);
$$;

-- Called only from the validated submit/revision functions, within their locks.
create or replace function private.route_inspection_price(p_task uuid)
returns void language plpgsql security definer set search_path='' as $$
declare i public.pickup_inspection%rowtype; needs_review boolean; ctx record;
begin
 select * into strict i from public.pickup_inspection where pickup_task_id=p_task for update;
 needs_review:=private.inspection_price_needs_review(i.recommended_price,i.proposed_price);
 update public.pickup_inspection set
   offer_status=case when needs_review then 'pending_admin' else 'pending_customer' end,
   price_review_status=case when needs_review then 'pending' else 'not_required' end,
   price_reviewed_by=null,price_reviewed_at=null,price_review_note=null,
   price_review_history=price_review_history||jsonb_build_array(jsonb_build_object(
     'action','submitted','version',quote_version,'actor',auth.uid(),'at',now(),
     'recommended_price',recommended_price,'proposed_price',proposed_price,
     'reason',price_adjustment_reason,'requires_approval',needs_review,
     'max_difference_percent',10,'max_difference_rm',100))
 where pickup_task_id=p_task;
 update public.pickup_task set task_status=case when needs_review then 'arrived' else 'awaiting_customer' end,
   proof_image_url=i.proof_image_url where pickup_task_id=p_task;
 update public.booking_appointment set booking_status=case when needs_review then 'arrived' else 'awaiting_customer' end
   where booking_id=i.booking_id;
 perform private.audit('inspection.price_submitted','booking',i.booking_id::text,
   case when needs_review then 'Manual price awaiting administrator approval' else 'Inspected offer sent to customer' end,
   jsonb_build_object('version',i.quote_version,'recommended_price',i.recommended_price,'proposed_price',i.proposed_price));
 if needs_review then
   select * into ctx from private.booking_people(i.booking_id);
   perform private.notify_admins('admin_price_review','Price adjustment needs approval',
     private.ref_code('BK',i.booking_id)||': suggested '||private.rm(i.recommended_price)||
     ', proposed '||private.rm(i.proposed_price)||'. Open Home Collection > Active.',
     'booking',i.booking_id,'price_review:'||p_task||':'||i.quote_version);
   perform private.notify(ctx.customer_user,'customer_price_review','Inspection price under review',
     private.ref_code('BK',i.booking_id)||': EcoCycle is reviewing the inspected offer. No action or handover is required yet.',
     'booking',i.booking_id,'price_wait:'||p_task||':'||i.quote_version);
 end if;
end;
$$;

create or replace function public.admin_review_inspection_price(
 p_booking_id uuid,p_expected_version integer,p_approve boolean,p_note text default null
)
returns void language plpgsql security definer set search_path='' as $$
declare i public.pickup_inspection%rowtype; task uuid; ctx record; note_value text:=nullif(btrim(p_note),'');
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
 if p_approve is null then raise exception 'Choose approve or return for revision.'; end if;
 if (not p_approve and length(coalesce(note_value,''))<10) or length(coalesce(note_value,''))>1000 then
   raise exception 'Explain the requested correction (10-1000 characters).'; end if;
 select t.pickup_task_id into task from public.booking_appointment b join public.pickup_task t on t.booking_id=b.booking_id
 where b.booking_id=p_booking_id and b.booking_status='arrived' and t.task_status='arrived' for update of b,t;
 select * into i from public.pickup_inspection where pickup_task_id=task for update;
 if i.pickup_task_id is null or i.offer_status<>'pending_admin' or i.price_review_status<>'pending'
   or i.quote_version is distinct from p_expected_version then
   raise exception 'This offer changed or was already reviewed. Refresh the inspection.'; end if;
 select * into ctx from private.booking_people(p_booking_id);
 if ctx.collector_user=auth.uid() then raise exception 'Another administrator must review your own inspection.'; end if;
 update public.pickup_inspection set price_review_status=case when p_approve then 'approved' else 'rejected' end,
   offer_status=case when p_approve then 'pending_customer' else 'revision_required' end,
   price_reviewed_by=auth.uid(),price_reviewed_at=now(),price_review_note=note_value,
   price_review_history=price_review_history||jsonb_build_array(jsonb_build_object(
     'action',case when p_approve then 'approved' else 'rejected' end,'version',quote_version,
     'actor',auth.uid(),'at',now(),'proposed_price',proposed_price,'note',note_value))
 where pickup_task_id=task;
 if p_approve then
   update public.pickup_task set task_status='awaiting_customer' where pickup_task_id=task;
   update public.booking_appointment set booking_status='awaiting_customer' where booking_id=p_booking_id;
 else
   -- Collector subscriptions watch pickup_task; publish the review change too.
   update public.pickup_task set task_status=task_status where pickup_task_id=task;
   update public.booking_appointment set booking_status=booking_status where booking_id=p_booking_id;
 end if;
 perform private.notify(ctx.collector_user,'collector_price_review',
   case when p_approve then 'Price adjustment approved' else 'Revise the inspected price' end,
   private.ref_code('BK',p_booking_id)||case when p_approve then ': awaiting the customer decision.' else ': '||note_value end,
   'booking',p_booking_id,'price_decision:'||task||':'||i.quote_version);
 perform private.audit('inspection.price_'||case when p_approve then 'approved' else 'rejected' end,
   'booking',p_booking_id::text,coalesce(note_value,'Manual adjustment approved'),
   jsonb_build_object('version',i.quote_version,'proposed_price',i.proposed_price));
end;
$$;

create or replace function public.collector_revise_inspection_price(
 p_booking_id uuid,p_expected_version integer,p_proposed_price numeric,p_reason text
)
returns void language plpgsql security definer set search_path='' as $$
declare task uuid; i public.pickup_inspection%rowtype;
begin
 if public.current_app_role() is distinct from 'collector'::public.app_role then raise exception 'Active collector required.'; end if;
 if p_proposed_price is null or p_proposed_price::text in ('NaN','Infinity','-Infinity') or
   p_proposed_price<=0 or p_proposed_price>99999999.99 or p_proposed_price<>round(p_proposed_price,2) then
   raise exception 'Enter a positive price with up to two decimal places.'; end if;
 if length(btrim(coalesce(p_reason,''))) not between 10 and 1000 then
   raise exception 'Explain the revised offer (10-1000 characters).'; end if;
 select t.pickup_task_id into task from public.booking_appointment b join public.pickup_task t on t.booking_id=b.booking_id
 join public.collector c on c.collector_id=t.collector_id
 where b.booking_id=p_booking_id and c.user_id=auth.uid() and b.booking_status='arrived' and t.task_status='arrived'
 for update of b,t;
 select * into i from public.pickup_inspection where pickup_task_id=task for update;
 if i.pickup_task_id is null or i.offer_status<>'revision_required' or i.quote_version is distinct from p_expected_version then
   raise exception 'This offer is not awaiting your revision. Refresh the inspection.'; end if;
 update public.pickup_inspection set proposed_price=p_proposed_price,price_adjustment_reason=btrim(p_reason),
   quote_version=quote_version+1 where pickup_task_id=task;
 perform private.route_inspection_price(task);
end;
$$;

-- Defence in depth: a pending/rejected adjustment cannot be accepted or completed.
create or replace function private.guard_inspection_price_acceptance()
returns trigger language plpgsql set search_path='' as $$
begin
 if new.offer_status in ('pending_customer','accepted') and new.price_review_status in ('pending','rejected') then
   raise exception 'Administrator approval is required before the customer can accept.';
 end if;
 return new;
end;
$$;
drop trigger if exists guard_inspection_price_acceptance on public.pickup_inspection;
create trigger guard_inspection_price_acceptance before update on public.pickup_inspection
 for each row execute function private.guard_inspection_price_acceptance();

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
    or p_image_check->>'prediction' not in ('cracked','no_obvious_crack','inconclusive')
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
    'device_name',trim(e.brand || ' ' || e.model || ' ' || e.capacity),'item_id',b.item_id,
    'estimated_price',a.estimated_price,'original_answers',a.condition_answers,
    'collector_name',cp.display_name,'condition_answers',i.condition_answers,
    'battery_health_pct',i.battery_health_pct,'inspection_report',i.inspection_report,
    'proposed_price',i.proposed_price,'proof_image_url',i.proof_image_url,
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
  left join public.collection_feedback f on f.booking_id=b.booking_id
  left join public.inspection_image_check ic on ic.pickup_task_id=i.pickup_task_id
  where b.booking_id=p_booking_id;
$$;



revoke execute on function private.inspection_price_needs_review(numeric,numeric),
 private.route_inspection_price(uuid),private.guard_inspection_price_acceptance() from public,anon,authenticated;
revoke execute on function public.admin_review_inspection_price(uuid,integer,boolean,text),
 public.collector_revise_inspection_price(uuid,integer,numeric,text) from public,anon,authenticated;
grant execute on function public.admin_review_inspection_price(uuid,integer,boolean,text),
 public.collector_revise_inspection_price(uuid,integer,numeric,text) to authenticated;
notify pgrst,'reload schema';
commit;
