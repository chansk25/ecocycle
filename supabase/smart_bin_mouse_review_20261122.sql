-- Apply after smart_bin_mouse_rewards_20261122.sql and clearance door support.
begin;
set local lock_timeout='8s';

create table smart_bin_private.mouse_cycle_reward_bin (
  bin_code text primary key references public.smart_bin(bin_code),
  enabled boolean not null default false,
  enabled_since timestamptz not null default clock_timestamp()
);
alter table smart_bin_private.mouse_cycle_reward_bin enable row level security;
revoke all on smart_bin_private.mouse_cycle_reward_bin from public,anon,authenticated,service_role;
insert into smart_bin_private.mouse_cycle_reward_bin(bin_code,enabled)
  select bin_code,true from public.smart_bin where bin_code='SB-ABC-003';

alter table smart_bin_private.ai_recognition
  add column cycle_confirmed boolean,
  add column credited_basis text check (credited_basis in ('tray_empty','demo_cycle','admin_review')),
  add column reviewed_by uuid references public.profiles(id),
  add column reviewed_at timestamptz,
  add constraint sb_mouse_review_actor_time check ((reviewed_by is null)=(reviewed_at is null));
-- Earlier accepted rows used only an empty after-image. Keep that provenance.
update smart_bin_private.ai_recognition set credited_basis='tray_empty' where recognition_status='accepted';
do $$ declare key_name name; begin
  select conname into strict key_name from pg_constraint
    where conrelid='smart_bin_private.ai_recognition'::regclass and contype='c'
    and pg_get_constraintdef(oid) like '%recognition_status%' and pg_get_constraintdef(oid) like '%after_outcome%';
  execute format('alter table smart_bin_private.ai_recognition drop constraint %I',key_name);
end $$;
alter table smart_bin_private.ai_recognition add constraint sb_mouse_credit_evidence check(
  (recognition_status='accepted')=(credited_basis is not null)
  and (credited_basis is distinct from 'tray_empty' or after_outcome='empty')
  and (credited_basis is distinct from 'demo_cycle' or cycle_confirmed is true)
  and (credited_basis is distinct from 'admin_review' or reviewed_by is not null)
  and (recognition_status<>'accepted' or pending_reason is null));

create table smart_bin_private.mouse_rephoto (
  command_id uuid primary key default gen_random_uuid(),
  disposal_id uuid not null unique references smart_bin_private.ai_recognition(disposal_id),
  requested_at timestamptz not null default clock_timestamp(),
  claimed_at timestamptz, finished_at timestamptz, photo bytea,
  check (finished_at is null or claimed_at is not null),
  check (photo is null or (finished_at is not null and octet_length(photo) between 4 and 262144))
);
alter table smart_bin_private.mouse_rephoto enable row level security;
revoke all on smart_bin_private.mouse_rephoto from public,anon,authenticated,service_role;

create function smart_bin_private.mouse_rephoto_until(d public.disposal_record,r smart_bin_private.ai_recognition)
returns timestamptz language sql volatile set search_path='' as $$
  select d.disposed_at+interval '90 seconds' where d.disposal_status='pending'
    and r.recognition_status='manual_review' and r.cycle_confirmed is not null
    and r.pending_reason in ('object_present','tray_uncertain')
    and d.disposed_at+interval '90 seconds'>clock_timestamp()
    and not exists(select 1 from public.qr_code_session q where q.bin_code=d.bin_code
      and q.qr_session_id<>d.qr_session_id and q.verified_at>=d.disposed_at)
    and not exists(select 1 from smart_bin_private.clearance_door_command cmd
      join public.bin_clearance t on t.task_id=cmd.task_id where t.bin_code=d.bin_code
      and (cmd.created_at>=d.disposed_at or cmd.claimed_at>=d.disposed_at or cmd.finished_at>=d.disposed_at))
    and not exists(select 1 from public.bin_clearance t where t.bin_code=d.bin_code and t.status='arrived');
$$;

create or replace function smart_bin_private.station_snapshot(s public.qr_code_session, include_photo boolean)
returns jsonb language plpgsql set search_path='' as $$
declare result jsonb; receipt jsonb;
begin
  result:=smart_bin_private.station_snapshot_before_mouse_reward(s,include_photo);
  if s.declared_category='computer_mouse' then
    select jsonb_build_object(
      'stage',case when d.disposal_status='rejected' then 'mouse_rejected'
        when t.reward_transaction_id is not null then 'mouse_rewarded' else 'mouse_pending' end,
      'points',coalesce(t.points,0),'disposal_id',d.disposal_id,'pending_reason',r.pending_reason,
      'credited_basis',r.credited_basis,'review_note',r.review_note,
      'can_recheck',w.until is not null and cmd.command_id is null,
      'rephoto_until',case when cmd.finished_at is null then w.until end,
      'recheck_status',case when cmd.command_id is null then null when cmd.photo is not null then 'available'
        when cmd.finished_at is not null then 'failed' when w.until is null then 'expired'
        when cmd.claimed_at is null then 'requested' else 'capturing' end)
      into receipt from public.disposal_record d join smart_bin_private.ai_recognition r using(disposal_id)
      left join smart_bin_private.mouse_rephoto cmd using(disposal_id)
      cross join lateral(select smart_bin_private.mouse_rephoto_until(d,r) as until) w
      left join public.reward_transaction t on t.source_type='smart_bin_disposal' and t.source_id=d.disposal_id
      and t.transaction_type='earn' where d.qr_session_id=s.qr_session_id;
  end if;
  return result || coalesce(receipt,'{}'::jsonb);
end $$;

create function smart_bin_private.credit_mouse_hundred(d public.disposal_record, rate_at timestamptz)
returns boolean language plpgsql set search_path='' as $$
declare movement uuid; credited int;
begin
  if not reward_private.eligible(d.customer_id) or not exists(select 1 from public.reward_rule where
    source_type='smart_bin_disposal' and item_category='computer_mouse' and is_active and effective_from<=rate_at
    and (effective_to is null or effective_to>rate_at)) then return false; end if;
  movement:=reward_private.post_verified_earn(d.customer_id,'smart_bin_disposal',d.disposal_id,
    'computer_mouse',rate_at,null,'smart-bin-mouse:'||d.disposal_id);
  select points into credited from public.reward_transaction where reward_transaction_id=movement;
  if credited is distinct from 100 then raise sqlstate 'P0M01' using message='Mouse tariff differs from 100'; end if;
  return true;
exception when sqlstate 'P0M01' then return false; -- rollback this partial ledger attempt
end $$;
drop function public.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text);
create function public.smart_bin_mouse_drop_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_command_id uuid,p_capture_id uuid,p_outcome text,p_photo_base64 text default null,p_cycle_confirmed boolean default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare authz jsonb; cust uuid; s public.qr_code_session; tray smart_bin_private.station_command;
  cap smart_bin_private.station_command; d public.disposal_record; prior smart_bin_private.ai_recognition;
  jpg bytea; reason text; stamp timestamptz; rate_at timestamptz; basis text;
begin
  -- The score, customer, bin and reward rule are derived from device-bound records.
  if p_outcome is null or p_outcome not in ('empty','occupied','uncertain')
    or (p_cycle_confirmed is false and (p_outcome<>'uncertain' or p_photo_base64 is not null))
    or p_command_id is null or p_capture_id is null or (p_outcome<>'uncertain' and p_photo_base64 is null) then
    return jsonb_build_object('ok',false,'code','invalid_result');
  end if;
  if p_photo_base64 is not null then
    if octet_length(p_photo_base64) not between 8 and 349528 then return jsonb_build_object('ok',false,'code','invalid_photo'); end if;
    begin jpg:=decode(p_photo_base64,'base64');
    exception when data_exception then return jsonb_build_object('ok',false,'code','invalid_photo'); end;
    if octet_length(jpg) not between 4 and 262144 or substring(jpg from 1 for 3)<>decode('ffd8ff','hex')
       or substring(jpg from octet_length(jpg)-1 for 2)<>decode('ffd9','hex') then
      return jsonb_build_object('ok',false,'code','invalid_photo');
    end if;
  end if;

  -- Follow both existing lock orders: reward global -> profile -> customer,
  -- and the bin's authentication path device -> profile -> customer -> session.
  perform pg_advisory_xact_lock(735031);
  authz:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (authz->>'ok')::boolean then return authz; end if;
  select customer_id into cust from public.qr_code_session where qr_session_id=p_qr_session_id
    and not is_demo and bin_code=authz->>'bin_code' and verified_device_id=p_device_id
    and session_status='used' and declared_category='computer_mouse';
  if not found then return jsonb_build_object('ok',false,'code','unverified_session'); end if;
  perform 1 from public.profiles p join public.customer c on c.user_id=p.id where c.customer_id=cust for update of p;
  perform 1 from public.customer where customer_id=cust for update;
  select * into s from public.qr_code_session where qr_session_id=p_qr_session_id for update;
  select * into tray from smart_bin_private.station_command where qr_session_id=s.qr_session_id
    and command_id=p_command_id and kind='open_tray' and claimed_at is not null;
  if not found then return jsonb_build_object('ok',false,'code','unclaimed_command'); end if;
  select * into cap from smart_bin_private.station_command where qr_session_id=s.qr_session_id and kind='capture'
    order by created_at desc,command_id desc limit 1;
  if cap.command_id is distinct from p_capture_id or cap.succeeded is not true or cap.finished_at>tray.created_at
      or smart_bin_private.tray_recognition_stage(s.declared_category,cap.recognition) is distinct from 'item_matched' then
    return jsonb_build_object('ok',false,'code','invalid_result');
  end if;

  select * into d from public.disposal_record where qr_session_id=s.qr_session_id;
  if found then
    select * into prior from smart_bin_private.ai_recognition where disposal_id=d.disposal_id;
    if not found or d.recorded_by_device_id<>p_device_id or d.device_event_id<>tray.command_id
        or prior.cycle_confirmed is distinct from p_cycle_confirmed or prior.capture_command_id<>p_capture_id or prior.after_outcome<>p_outcome or prior.after_photo is distinct from jpg then
      return jsonb_build_object('ok',false,'code','result_conflict');
    end if;
    return smart_bin_private.station_snapshot(s,false)||jsonb_build_object('replayed',true);
  end if;
  -- A bare legacy ACK or explicit abort cannot be promoted into an award.
  -- A transport outage after a valid physical claim can outlive both deadlines.
  if tray.succeeded is not null or (s.closed_at is not null and s.failure_reason is distinct from 'no_disposal_event') then
    return jsonb_build_object('ok',false,'code','session_closed');
  end if;
  if exists(select 1 from public.disposal_record where recorded_by_device_id=p_device_id and device_event_id=p_command_id) then
    return jsonb_build_object('ok',false,'code','result_conflict');
  end if;
  stamp:=clock_timestamp();
  -- Retried reports use the original authorized movement time for the tariff.
  rate_at:=least(tray.claimed_at,transaction_timestamp());
  if p_cycle_confirmed is true and exists(select 1 from smart_bin_private.mouse_cycle_reward_bin
      where bin_code=s.bin_code and enabled and enabled_since<=tray.claimed_at) then
    basis:='demo_cycle';
  elsif p_outcome='empty' and jpg is distinct from cap.photo and p_cycle_confirmed is not false then
    basis:='tray_empty';
  end if;
  reason:=case when basis is null and p_outcome='occupied' then 'object_present'
    when basis is null then 'tray_uncertain' when not reward_private.eligible(cust) then 'account_unavailable' end;
  insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,
      disposed_at,recorded_by_device_id,device_event_id)
    values(cust,s.bin_code,s.qr_session_id,'computer_mouse','pending',tray.claimed_at,p_device_id,tray.command_id)
    returning * into d;
  if reason is null then
    if not smart_bin_private.credit_mouse_hundred(d,rate_at) then reason:='reward_unavailable'; end if;
  end if;
  if reason is null then
    update public.disposal_record set disposal_status='accepted',verified_at=stamp where disposal_id=d.disposal_id;
  end if;
  insert into smart_bin_private.ai_recognition(disposal_id,detected_item,confidence_score,recognition_status,
    pending_reason,recognized_at,capture_command_id,after_outcome,after_photo,cycle_confirmed,credited_basis)
    values(d.disposal_id,'computer_mouse',round(100*(cap.recognition->>'confidence')::numeric,2),
      case when reason is null then 'accepted' else 'manual_review' end,reason,stamp,cap.command_id,p_outcome,jpg,p_cycle_confirmed,case when reason is null then basis end);
  update smart_bin_private.station_command set succeeded=coalesce(p_cycle_confirmed,jpg is not null),finished_at=stamp where command_id=tray.command_id;
  update public.qr_code_session set closed_at=stamp,failure_reason=null where qr_session_id=s.qr_session_id;
  return smart_bin_private.station_snapshot(s,false)||jsonb_build_object('replayed',false);
end $$;

-- Reuse all existing list filters, sort order and paging. Evidence is fetched only on opening a record.
alter function public.admin_list_smart_bin_disposals(text,text,integer,text,text) set schema smart_bin_private;
revoke all on function smart_bin_private.admin_list_smart_bin_disposals(text,text,integer,text,text) from public,anon,authenticated,service_role;
create function public.admin_list_smart_bin_disposals(p_search text default '',p_status text default 'all',
  p_offset integer default 0,p_sort text default 'recorded_desc',p_period text default 'all')
returns jsonb language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(v.row || jsonb_build_object('mouse_review',r.disposal_id is not null)
    order by v.ord),'[]'::jsonb) from jsonb_array_elements(
    smart_bin_private.admin_list_smart_bin_disposals(p_search,p_status,p_offset,p_sort,p_period))
    with ordinality v(row,ord) left join smart_bin_private.ai_recognition r on r.disposal_id=(v.row->>'disposal_id')::uuid
$$;

create function public.admin_mouse_review_detail(p_disposal_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501';
  end if;
  select jsonb_build_object('disposal_id',d.disposal_id,'disposal_status',d.disposal_status,
    'pending_reason',r.pending_reason,'review_note',r.review_note,'reviewed_at',r.reviewed_at,'reviewed_by',r.reviewed_by,
    'after_outcome',r.after_outcome,'cycle_confirmed',r.cycle_confirmed,'credited_basis',r.credited_basis,
    'before_photo_base64',replace(encode(c.photo,'base64'),chr(10),''),
    'after_photo_base64',replace(encode(r.after_photo,'base64'),chr(10),''),
    'recheck_photo_base64',replace(encode(re.photo,'base64'),chr(10),''),
    'points',coalesce(t.points,0))
  into result from public.disposal_record d join smart_bin_private.ai_recognition r using(disposal_id)
    join smart_bin_private.station_command c on c.command_id=r.capture_command_id
    left join smart_bin_private.mouse_rephoto re using(disposal_id)
    left join public.reward_transaction t on t.source_type='smart_bin_disposal' and t.source_id=d.disposal_id and t.transaction_type='earn'
  where d.disposal_id=p_disposal_id and not d.is_demo and d.item_type='computer_mouse';
  if not found then raise exception 'Mouse review not found.' using errcode='P0002'; end if;
  return result;
end $$;

create function public.admin_decide_mouse_review(p_disposal_id uuid,p_decision text,p_reason text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare admin_id uuid:=auth.uid(); d public.disposal_record; r smart_bin_private.ai_recognition;
  note text:=nullif(btrim(p_reason,E' \t\n\r'),''); stamp timestamptz;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501'; end if;
  if p_decision is null or p_decision not in ('approve','reject') or length(note)>500 or (p_decision='reject' and note is null) then
    raise exception 'Rejection requires a reason of 1 to 500 characters.' using errcode='22023'; end if;
  perform pg_advisory_xact_lock(735031);
  perform 1 from public.profiles where id=admin_id and role='admin' and status='active' and deleted_at is null for share;
  if not found then raise exception 'Active administrator required.' using errcode='42501'; end if;
  select * into d from public.disposal_record where disposal_id=p_disposal_id and item_type='computer_mouse' and not is_demo for update;
  select * into r from smart_bin_private.ai_recognition where disposal_id=d.disposal_id for update;
  if not found then raise exception 'Mouse review not found.' using errcode='P0002'; end if;
  if r.reviewed_at is not null then
    if ((p_decision='approve' and d.disposal_status='accepted') or (p_decision='reject' and d.disposal_status='rejected'))
        and r.review_note is not distinct from note then return public.admin_mouse_review_detail(d.disposal_id); end if;
    raise exception 'A decision has already been recorded. Reload the review.' using errcode='40001';
  end if;
  if d.disposal_status<>'pending' or r.recognition_status<>'manual_review' then
    raise exception 'Only a pending mouse disposal can be reviewed.' using errcode='55000'; end if;
  stamp:=clock_timestamp();
  if p_decision='approve' then
    if not smart_bin_private.credit_mouse_hundred(d,least(d.disposed_at,transaction_timestamp())) then
      raise exception 'The account or its 100-point mouse reward rule is unavailable. The disposal remains pending.' using errcode='55000';
    end if;
    update public.disposal_record set disposal_status='accepted', verified_at=stamp where disposal_id=d.disposal_id;
  else
    update public.disposal_record set disposal_status='rejected',verified_at=null where disposal_id=d.disposal_id;
  end if;
  update smart_bin_private.ai_recognition set reviewed_by=admin_id,reviewed_at=stamp,review_note=note,
    recognition_status=case when p_decision='approve' then 'accepted' else 'rejected' end,
    credited_basis=case when p_decision='approve' then 'admin_review' end,pending_reason=null where disposal_id=d.disposal_id;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
    values(admin_id,'admin','smart_bin.mouse_review','disposal_record',d.disposal_id::text,'Decided mouse disposal review',
      jsonb_build_object('decision',p_decision,'previous_reason',r.pending_reason,'reason',note,
        'points',case when p_decision='approve' then 100 else 0 end));
  return public.admin_mouse_review_detail(d.disposal_id);
end $$;

-- The customer can request one supplemental photo for review. A photo never reopens the tray or credits the wallet.
create function public.request_mouse_recheck(p_disposal_id uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare d public.disposal_record; r smart_bin_private.ai_recognition; s public.qr_code_session;
begin
  select d0.* into d from public.disposal_record d0 join public.customer c on c.customer_id=d0.customer_id
    join public.profiles p on p.id=c.user_id where d0.disposal_id=p_disposal_id and c.user_id=auth.uid()
    and c.customer_status='active' and p.role='customer' and p.status='active' and p.deleted_at is null
    and d0.item_type='computer_mouse' and not d0.is_demo for update of d0;
  if not found then return jsonb_build_object('ok',false,'code','recheck_unavailable'); end if;
  select * into r from smart_bin_private.ai_recognition where disposal_id=d.disposal_id;
  select * into s from public.qr_code_session where qr_session_id=d.qr_session_id;
  if exists(select 1 from smart_bin_private.mouse_rephoto where disposal_id=d.disposal_id) then
    return smart_bin_private.station_snapshot(s,false);
  end if;
  if smart_bin_private.mouse_rephoto_until(d,r) is null then
    return jsonb_build_object('ok',false,'code','recheck_unavailable'); end if;
  insert into smart_bin_private.mouse_rephoto(disposal_id) values(d.disposal_id);
  return smart_bin_private.station_snapshot(s,false);
end $$;

create function smart_bin_private.mouse_rephoto_device(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  submitting boolean,p_command_id uuid,p_photo_base64 text)
returns jsonb language plpgsql set search_path='' as $$
declare authz jsonb; d public.disposal_record; r smart_bin_private.ai_recognition;
  cmd smart_bin_private.mouse_rephoto; deadline timestamptz; jpg bytea;
begin
  authz:=smart_bin_private.authenticate_device(p_device_id,p_device_secret);
  if not (authz->>'ok')::boolean then return authz; end if;
  select d0.* into d from public.disposal_record d0 join public.qr_code_session s using(qr_session_id)
    where s.qr_session_id=p_qr_session_id and s.verified_device_id=p_device_id and s.bin_code=authz->>'bin_code'
    and not s.is_demo and s.declared_category='computer_mouse' and d0.recorded_by_device_id=p_device_id
    and d0.bin_code=s.bin_code and d0.item_type='computer_mouse' and not d0.is_demo for update of d0;
  if not found then return jsonb_build_object('ok',false,'code','unverified_session'); end if;
  select * into r from smart_bin_private.ai_recognition where disposal_id=d.disposal_id;
  select * into cmd from smart_bin_private.mouse_rephoto where disposal_id=d.disposal_id;
  if submitting then
    if p_command_id is null or cmd.command_id is distinct from p_command_id or cmd.claimed_at is null then
      return jsonb_build_object('ok',false,'code','unclaimed_command'); end if;
    if p_photo_base64 is not null then
      if octet_length(p_photo_base64) not between 8 and 349528 then return jsonb_build_object('ok',false,'code','invalid_photo'); end if;
      begin jpg:=decode(p_photo_base64,'base64');
      exception when data_exception then return jsonb_build_object('ok',false,'code','invalid_photo'); end;
      if octet_length(jpg) not between 4 and 262144 or substring(jpg from 1 for 3)<>decode('ffd8ff','hex')
        or substring(jpg from octet_length(jpg)-1 for 2)<>decode('ffd9','hex') then
        return jsonb_build_object('ok',false,'code','invalid_photo'); end if;
    end if;
    if cmd.finished_at is not null then
      if cmd.photo is distinct from jpg then return jsonb_build_object('ok',false,'code','result_conflict'); end if;
      return jsonb_build_object('ok',true,'replayed',true);
    end if;
  end if;
  deadline:=smart_bin_private.mouse_rephoto_until(d,r);
  if deadline is null then return jsonb_build_object('ok',false,'code','recheck_unavailable'); end if;
  if submitting then
    update smart_bin_private.mouse_rephoto set finished_at=clock_timestamp(),photo=jpg where command_id=cmd.command_id;
    return jsonb_build_object('ok',true,'replayed',false);
  end if;
  if cmd.command_id is null or cmd.finished_at is not null then return jsonb_build_object('ok',true,'command',null); end if;
  update smart_bin_private.mouse_rephoto set claimed_at=coalesce(claimed_at,clock_timestamp()) where command_id=cmd.command_id;
  return jsonb_build_object('ok',true,'command',jsonb_build_object('id',cmd.command_id,'expires_at',deadline));
end $$;
create function public.smart_bin_mouse_rephoto_claim(p_device_id uuid,p_device_secret text,p_qr_session_id uuid)
returns jsonb language sql security definer set search_path='' as $$
  select smart_bin_private.mouse_rephoto_device(p_device_id,p_device_secret,p_qr_session_id,false,null,null)
$$;
create function public.smart_bin_mouse_rephoto_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_command_id uuid,p_photo_base64 text default null)
returns jsonb language sql security definer set search_path='' as $$
  select smart_bin_private.mouse_rephoto_device(p_device_id,p_device_secret,p_qr_session_id,true,p_command_id,p_photo_base64)
$$;
revoke all on function smart_bin_private.mouse_rephoto_device(uuid,text,uuid,boolean,uuid,text),
  smart_bin_private.mouse_rephoto_until(public.disposal_record,smart_bin_private.ai_recognition),
  smart_bin_private.credit_mouse_hundred(public.disposal_record,timestamptz)
  from public,anon,authenticated,service_role;
revoke all on function public.admin_list_smart_bin_disposals(text,text,integer,text,text),
  public.admin_mouse_review_detail(uuid),public.admin_decide_mouse_review(uuid,text,text),public.request_mouse_recheck(uuid),
  public.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text,boolean),
  public.smart_bin_mouse_rephoto_claim(uuid,text,uuid),public.smart_bin_mouse_rephoto_result(uuid,text,uuid,uuid,text)
  from public,anon,authenticated,service_role;
grant execute on function public.admin_list_smart_bin_disposals(text,text,integer,text,text),
  public.admin_mouse_review_detail(uuid),public.admin_decide_mouse_review(uuid,text,text),
  public.request_mouse_recheck(uuid) to authenticated;
grant execute on function public.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text,boolean),
  public.smart_bin_mouse_rephoto_claim(uuid,text,uuid),public.smart_bin_mouse_rephoto_result(uuid,text,uuid,uuid,text)
  to service_role;
notify pgrst,'reload schema';
commit;
