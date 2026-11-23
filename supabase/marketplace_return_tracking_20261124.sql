-- Run after marketplace_logistics_20261124.sql. Existing returns keep their history.
begin;
alter table public.return_request add column if not exists return_address text,
  add column if not exists ship_by timestamptz, add column if not exists return_courier text,
  add column if not exists return_tracking_no text, add column if not exists return_sent_at timestamptz,
  add column if not exists shipping_proof_path text;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('ecocycle-return-proofs','ecocycle-return-proofs',false,5242880,array['image/jpeg','image/png']) on conflict(id) do nothing;
drop policy if exists "Owner uploads return evidence" on storage.objects;
create policy "Owner uploads return evidence" on storage.objects for insert to authenticated with check(
 bucket_id='ecocycle-return-proofs' and public.current_app_role()='customer' and
 split_part(name,'/',1)=auth.uid()::text and exists(
 select 1 from public.return_request r join public.customer c using(customer_id)
 where r.return_id::text=split_part(name,'/',2) and c.user_id=auth.uid() and r.request_type='return'
 and r.status='approved' and r.return_address is not null and r.received_at is null and
 (r.ship_by >= now() or r.return_sent_at is not null)));
drop policy if exists "Participants read return evidence" on storage.objects;
create policy "Participants read return evidence" on storage.objects for select to authenticated using(
 bucket_id='ecocycle-return-proofs' and (public.current_app_role()='admin' or
 (public.current_app_role()='customer' and split_part(name,'/',1)=auth.uid()::text)));

create or replace function public.admin_issue_return_instructions(p_return_id uuid,p_address text,p_note text,p_expected_deadline timestamptz)
returns void language plpgsql security definer set search_path='' as $$
declare r public.return_request%rowtype; buyer uuid;
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active administrator required.';end if;
 perform 1 from public.orders o join public.return_request x using(order_id) where x.return_id=p_return_id for update of o;
 select * into r from public.return_request where return_id=p_return_id for update;
 if r.request_type is distinct from 'return' or r.status not in ('requested','approved') or r.received_at is not null or r.return_sent_at is not null
 then raise exception 'This return is no longer awaiting instructions.';end if;
 if length(trim(coalesce(p_address,''))) not between 10 and 500 or length(coalesce(p_note,''))>500
 then raise exception 'Enter the complete return address (10–500 characters).'; end if;
 if r.status='approved' and r.return_address=trim(p_address) and r.ship_by>now()
 and r.admin_note is not distinct from nullif(trim(p_note),'') then return;end if;
 if r.ship_by is distinct from p_expected_deadline or r.ship_by>now() then raise exception 'Instructions changed. Refresh this order.';end if;
 update public.return_request set return_address=trim(p_address),ship_by=now()+interval '7 days',
   admin_note=nullif(trim(p_note),'') where return_id=p_return_id;
 if r.status='requested' then perform public.admin_decide_return(p_return_id,true,p_note);
 else
  select user_id into buyer from public.customer where customer_id=r.customer_id;
  perform private.notify(buyer,'return_update','Return instructions available','Open your order for the return address and posting deadline.','order',r.order_id,'return_instructions:'||gen_random_uuid()::text);
 end if;
 perform private.audit('return.instructions','order',r.order_id::text,'Return address and seven-day posting deadline issued.');
end $$;

create or replace function public.customer_submit_return_shipment(p_return_id uuid,p_courier text,p_tracking text,p_proof text,p_expected_courier text,p_expected_tracking text)
returns void language plpgsql security definer set search_path='' as $$
declare r public.return_request%rowtype; company text:=trim(p_courier); tracking text:=upper(trim(p_tracking)); path text;
begin
 if public.current_app_role() is distinct from 'customer'::public.app_role then raise exception 'Active customer required.';end if;
 select rr.* into r from public.return_request rr join public.customer c using(customer_id)
 where rr.return_id=p_return_id and c.user_id=auth.uid() for update of rr;
 if r.request_type is distinct from 'return' or r.status<>'approved' or r.return_address is null or r.received_at is not null then raise exception 'No approved return awaiting shipment.';end if;
 if r.return_sent_at is null and (r.ship_by is null or r.ship_by<now()) then raise exception 'Posting deadline passed. Ask EcoCycle to renew your instructions.';end if;
 if length(coalesce(company,'')) not between 2 and 60 or coalesce(tracking,'') !~ '^[A-Z0-9][A-Z0-9-]{2,58}[A-Z0-9]$' then raise exception 'Enter a courier and valid tracking number.';end if;
 path:=coalesce(p_proof,r.shipping_proof_path);
 if path is not null and (path not like auth.uid()::text||'/'||p_return_id::text||'/%' or not exists(
   select 1 from storage.objects where bucket_id='ecocycle-return-proofs' and name=path)) then raise exception 'Upload the return postage proof first.';end if;
 if r.return_courier=company and r.return_tracking_no=tracking and r.shipping_proof_path is not distinct from path then return;end if;
 if r.return_courier is distinct from p_expected_courier or r.return_tracking_no is distinct from p_expected_tracking then raise exception 'Return tracking changed. Refresh this order.';end if;
 update public.return_request set return_courier=company,return_tracking_no=tracking,shipping_proof_path=path,
 return_sent_at=coalesce(return_sent_at,now()) where return_id=p_return_id;
 perform private.audit('return.tracking','order',r.order_id::text,'Customer submitted return tracking.',
 jsonb_build_object('previous_courier',r.return_courier,'previous_tracking',r.return_tracking_no,'courier',company,'tracking',tracking));
 perform private.notify_admins('admin_return_requested','Return shipment updated',private.ref_code('ORD',r.order_id)||' · '||company||' · '||tracking,
 'order',r.order_id,'return_tracking:'||gen_random_uuid()::text);
end $$;

create or replace function private.check_return_milestones() returns trigger language plpgsql set search_path='' as $$
begin
 if new.request_type<>'return' then return new;end if;
 if old.status='requested' and new.status='approved' and (new.return_address is null or new.ship_by is null)
 then raise exception 'Use Return instructions to approve this physical return.';end if;
 if new.received_at is not null and old.received_at is null and new.status<>'refunded' and new.refund_started_at is null and new.return_sent_at is null
 then raise exception 'Wait for the customer to submit return tracking.';end if;
 if old.refund_started_at is null and new.refund_started_at is not null and
 (new.received_at is null or new.inspected_at is null or new.inspection_passed is distinct from true)
 then raise exception 'Record receipt and a passed inspection before refunding.';end if;
 if old.refund_started_at is not null and old.inspection_passed=true and
 (new.inspection_passed is distinct from old.inspection_passed or new.inspection_note is distinct from old.inspection_note)
 then raise exception 'Inspection is locked once a refund has started.';end if;
 return new;
end $$;
drop trigger if exists check_return_milestones on public.return_request;
create trigger check_return_milestones before update on public.return_request for each row execute function private.check_return_milestones();

revoke all on function private.check_return_milestones(),public.admin_issue_return_instructions(uuid,text,text,timestamptz),
 public.customer_submit_return_shipment(uuid,text,text,text,text,text) from public,anon;
grant execute on function public.admin_issue_return_instructions(uuid,text,text,timestamptz),
 public.customer_submit_return_shipment(uuid,text,text,text,text,text) to authenticated;

create or replace function private.notify_return_change()
returns trigger language plpgsql security definer set search_path = '' as $$
declare buyer uuid;
declare order_ref text;
begin
  begin
    select c.user_id into buyer from public.customer c
    where c.customer_id = new.customer_id;
    order_ref := private.ref_code('ORD', new.order_id);
    if tg_op = 'INSERT' then
      perform private.notify_admins('admin_return_requested',
        case when new.request_type = 'cancel' then 'Cancellation requested'
          else 'Return requested' end,
        order_ref || ': ' || replace(new.reason_code, '_', ' ') || '. Review it in Orders.',
        'order', new.order_id, 'admin_return_requested:' || new.return_id);
      perform private.audit('return.requested', 'order', new.order_id::text,
        order_ref || ': ' || new.request_type || ' requested (' || new.reason_code || ')');
    elsif new.status is distinct from old.status then
      perform private.notify(buyer, 'return_update',
        case new.status
          when 'approved' then case when new.request_type='return' then 'Return approved' else 'Cancellation approved' end
          when 'rejected' then 'Request declined'
          when 'refunded' then 'Refund sent'
          else 'Request updated' end,
        case new.status
          when 'approved' then order_ref || case when new.request_type='return' then ': open Return instructions for your posting address and deadline.' else ': cancellation approved. Your refund is awaiting submission.' end
          when 'rejected' then order_ref || ': your request was declined' ||
            coalesce(' (' || new.admin_note || ')', '') || '.'
          when 'refunded' then private.rm(new.refund_amount) || ' for ' || order_ref ||
            ' was refunded to your original payment method. Reference ' || new.refund_ref || '.'
          else order_ref || ' was updated.' end,
        'order', new.order_id, 'return_update:' || new.return_id || ':' || new.status);
      perform private.audit('return.' || new.status, 'order', new.order_id::text,
        order_ref || ': request ' || new.status ||
          case when new.status = 'refunded' then ' ' || private.rm(new.refund_amount) else '' end,
        jsonb_build_object('note', new.admin_note, 'refund_ref', new.refund_ref));
    end if;
  exception when others then
    raise warning 'EcoCycle notification skipped: %', sqlerrm;
  end;
  return null;
end;
$$;
create or replace function private.notify_return_inspection() returns trigger
language plpgsql security definer set search_path='' as $$
declare buyer uuid; message text;
begin
 if new.inspected_at is distinct from old.inspected_at or new.inspection_passed is distinct from old.inspection_passed then
   message:=case when new.status='refunded' then 'Inspection recorded. View the findings with your refund in the order.' when new.inspection_passed then 'Inspection passed. Your refund is awaiting submission.' else 'Inspection needs follow-up. View the findings in your order.' end;
 elsif new.received_at is distinct from old.received_at then message:='EcoCycle received your return. Inspection is next.';
 else return null;end if;
 select user_id into buyer from public.customer where customer_id=new.customer_id;
 perform private.notify(buyer,'return_update','Return progress',private.ref_code('ORD',new.order_id)||' · '||message,'order',new.order_id,'return_progress:'||gen_random_uuid()::text);
 return null;
end $$;
drop trigger if exists notify_return_inspection on public.return_request;
create trigger notify_return_inspection after update of received_at,inspected_at on public.return_request for each row execute function private.notify_return_inspection();
revoke all on function private.notify_return_inspection() from public,anon,authenticated;
commit;
