-- Run once in Supabase SQL Editor after the Home Collection and live tracking setup.
begin;

create schema if not exists private;
create table if not exists private.collector_work_photo (
  collector_id uuid primary key references public.collector(collector_id) on delete cascade,
  approved_path text unique,
  pending_path text unique,
  submitted_at timestamptz not null default now(),
  last_decision text check (last_decision in ('approved','rejected')),
  reviewed_at timestamptz,
  reviewed_by uuid references public.profiles(id) on delete set null
);
revoke all on private.collector_work_photo from public, anon, authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('collector-work-photos','collector-work-photos',false,2097152,array['image/png'])
on conflict(id) do update set public=false,file_size_limit=2097152,allowed_mime_types=array['image/png'];

create or replace function public.staff_collector_work_photos(p_collectors uuid[])
returns table(collector_id uuid, approved_path text, pending_path text, last_decision text)
language sql stable security definer set search_path='' as $$
  select c.collector_id, w.approved_path, w.pending_path, w.last_decision
  from public.collector c left join private.collector_work_photo w using(collector_id)
  where c.collector_id=any(p_collectors)
    and (public.current_app_role()='admin' or (public.current_app_role()='collector' and c.user_id=auth.uid()))
$$;

create or replace function public.customer_pickup_collectors(p_bookings uuid[])
returns table(booking_id uuid, collector_name text, vehicle_no text, approved_path text)
language sql stable security definer set search_path='' as $$
  select b.booking_id,p.display_name::text,c.vehicle_no::text,w.approved_path
  from public.booking_appointment b
  join public.customer customer on customer.customer_id=b.customer_id
  join public.pickup_task t on t.booking_id=b.booking_id
  join public.collector c on c.collector_id=t.collector_id
  join public.profiles p on p.id=c.user_id
  left join private.collector_work_photo w on w.collector_id=c.collector_id
  where public.current_app_role()='customer' and customer.user_id=auth.uid()
    and (p_bookings is null or b.booking_id=any(p_bookings))
    and b.booking_status in ('assigned','en_route','arrived','awaiting_customer')
    and p.role='collector' and p.status='active'
$$;

-- Return the same identity snapshot for the tracking card and the handover code.
create or replace function public.customer_tracking_details(p_booking_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Active customer account required.';
  end if;
  select jsonb_build_object(
    'booking_id',b.booking_id,'booking_status',b.booking_status,
    'pickup_address',b.pickup_address,'pickup_date',b.pickup_date,'pickup_time',b.pickup_time,
    'pickup_lat',b.pickup_lat,'pickup_lng',b.pickup_lng,'pickup_task_id',t.pickup_task_id,
    'collector_name',p.display_name,'vehicle_no',c.vehicle_no,'approved_path',identity.approved_path
  ) into result
  from public.booking_appointment b join public.customer customer on customer.customer_id=b.customer_id
  left join public.pickup_task t on t.booking_id=b.booking_id
  left join public.collector c on c.collector_id=t.collector_id
  left join public.profiles p on p.id=c.user_id
  left join public.customer_pickup_collectors(array[p_booking_id]) identity on identity.booking_id=b.booking_id
  where b.booking_id=p_booking_id and customer.user_id=auth.uid();
  return result;
end $$;

drop policy if exists "Collector uploads own work photo" on storage.objects;
create policy "Collector uploads own work photo" on storage.objects for insert to authenticated with check (
  bucket_id='collector-work-photos' and public.current_app_role()='collector'
  and name ~ ('^'||auth.uid()::text||'/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.]png$')
);
drop policy if exists "Read collector work photos" on storage.objects;
create policy "Read collector work photos" on storage.objects for select to authenticated using (
  bucket_id='collector-work-photos' and (
    public.current_app_role()='admin'
    or (public.current_app_role()='collector' and split_part(name,'/',1)=auth.uid()::text)
    or (public.current_app_role()='customer' and name in
      (select approved_path from public.customer_pickup_collectors(null) where approved_path is not null))
  )
);

create or replace function public.collector_submit_work_photo(p_path text)
returns void language plpgsql security definer set search_path='' as $$
declare id uuid;
begin
  if public.current_app_role() is distinct from 'collector'::public.app_role then
    raise exception 'Active collector account required.';
  end if;
  select collector_id into strict id from public.collector where user_id=auth.uid() for update;
  if p_path is null or p_path !~ ('^'||auth.uid()::text||'/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}[.]png$')
      or not exists(select 1 from storage.objects where bucket_id='collector-work-photos' and name=p_path) then
    raise exception 'Upload a work photo before submitting.';
  end if;
  if exists(select 1 from private.collector_work_photo where collector_id=id and p_path in (pending_path,approved_path)) then
    return;
  end if;
  insert into private.collector_work_photo as w(collector_id,pending_path) values(id,p_path)
  on conflict(collector_id) do update set pending_path=excluded.pending_path,submitted_at=now()
  where w.pending_path is null;
  if not found then raise exception 'A work photo is already awaiting review.'; end if;
end $$;

create or replace function public.admin_review_collector_work_photo(p_collector uuid,p_path text,p_approve boolean)
returns text language plpgsql security definer set search_path='' as $$
declare photo private.collector_work_photo%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.'; end if;
  select * into photo from private.collector_work_photo where collector_id=p_collector for update;
  if not found or p_path is null or photo.pending_path is distinct from p_path or p_approve is null then
    raise exception 'This photo is no longer awaiting review. Refresh the team.';
  end if;
  if p_approve and not exists(select 1 from storage.objects where bucket_id='collector-work-photos' and name=p_path) then
    raise exception 'Photo unavailable. Request a new work photo.';
  end if;
  update private.collector_work_photo set
    approved_path=case when p_approve then pending_path else approved_path end,
    pending_path=null,last_decision=case when p_approve then 'approved' else 'rejected' end,
    reviewed_at=now(),reviewed_by=auth.uid() where collector_id=p_collector;
  return case when p_approve then photo.approved_path else photo.pending_path end;
end $$;

create or replace function public.collector_work_photo_removable(p_path text)
returns boolean language sql stable security definer set search_path='' as $$
  select (public.current_app_role()='admin' or (public.current_app_role()='collector' and split_part(p_path,'/',1)=auth.uid()::text))
    and not exists(select 1 from private.collector_work_photo where approved_path=p_path or pending_path=p_path)
$$;
drop policy if exists "Clean unused work photos" on storage.objects;
create policy "Clean unused work photos" on storage.objects for delete to authenticated using (
  bucket_id='collector-work-photos' and public.collector_work_photo_removable(name)
);
revoke all on function public.staff_collector_work_photos(uuid[]),public.customer_pickup_collectors(uuid[]),
  public.collector_submit_work_photo(text),public.admin_review_collector_work_photo(uuid,text,boolean),
  public.collector_work_photo_removable(text) from public,anon;
grant execute on function public.staff_collector_work_photos(uuid[]),public.customer_pickup_collectors(uuid[]),
  public.collector_submit_work_photo(text),public.admin_review_collector_work_photo(uuid,text,boolean),
  public.collector_work_photo_removable(text) to authenticated;
notify pgrst,'reload schema';
commit;
