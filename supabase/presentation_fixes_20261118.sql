-- EcoCycle presentation fixes. Run once after the current collection/marketplace setup.
begin;

create or replace function private.ref_code(p_prefix text, p_id uuid)
returns text language sql immutable strict set search_path='' as $$
  select case when p_prefix = 'BK' and left(p_id::text,24)='ec0c0000-0000-4000-8000-'
    then 'BK-DEMO-' || coalesce(nullif(upper(ltrim(right(p_id::text,12),'0')),''),'0')
    else p_prefix || '-' || upper(left(p_id::text,8)) end;
$$;

create unique index if not exists booking_display_reference_unique
  on public.booking_appointment (private.ref_code('BK',booking_id));

-- Allocate ordinary IDs under a per-reference transaction lock. The unique index
-- also protects imports that explicitly supply a UUID.
create or replace function private.new_booking_uuid()
returns uuid language plpgsql volatile security definer set search_path='' as $$
declare candidate uuid; ref text;
begin
  loop
    candidate := gen_random_uuid();
    ref := private.ref_code('BK',candidate);
    if pg_try_advisory_xact_lock(hashtextextended('booking-ref:' || ref,0))
       and not exists (select 1 from public.booking_appointment b
                       where private.ref_code('BK', b.booking_id)=ref) then
      return candidate;
    end if;
  end loop;
end $$;
revoke all on function private.new_booking_uuid() from public, anon, authenticated;
grant execute on function private.new_booking_uuid() to service_role;
alter table public.booking_appointment alter column booking_id set default private.new_booking_uuid();

update public.notification n
set body=replace(n.body,'BK-EC0C0000',private.ref_code('BK',n.related_id))
where n.related_type='booking' and left(n.related_id::text,24)='ec0c0000-0000-4000-8000-'
  and n.body like '%BK-EC0C0000%';

-- The current incorrect uploaded image only. A later deliberate replacement survives a rerun.
update public.marketplace_product set image_path=null
where product_id='ec0c0000-0000-4000-8000-000000000601'
  and md5(image_path)='e8e1f99b1a62f951d1dee6c4ac12e2bb';
update public.order_item set product_snapshot=product_snapshot - 'image_path'
where product_id='ec0c0000-0000-4000-8000-000000000601'
  and md5(product_snapshot->>'image_path')='e8e1f99b1a62f951d1dee6c4ac12e2bb';

-- One snapshot gives a role-scoped page and its account-wide unread total.
create or replace function public.my_notification_page(
  p_before_at timestamptz default null, p_before_id uuid default null
) returns jsonb language sql stable security invoker set search_path='' as $$
  with candidates as (
    select n.* from public.notification n
    where n.recipient_id=(select auth.uid()) and
      (p_before_at is null or (n.created_at,n.notification_id)<(p_before_at,p_before_id))
    order by n.created_at desc,n.notification_id desc limit 101
  ), page as (
    select * from candidates order by created_at desc,notification_id desc limit 100
  )
  select jsonb_build_object(
    'rows',coalesce((select jsonb_agg(to_jsonb(p) order by created_at desc,notification_id desc) from page p),'[]'::jsonb),
    'has_more',(select count(*)>100 from candidates),
    'unread',(select count(*) from public.notification where recipient_id=(select auth.uid()) and read_at is null)
  );
$$;
revoke all on function public.my_notification_page(timestamptz,uuid) from public,anon;
grant execute on function public.my_notification_page(timestamptz,uuid) to authenticated;
notify pgrst,'reload schema';
commit;
