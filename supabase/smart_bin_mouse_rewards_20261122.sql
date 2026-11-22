-- Apply after smart_bin_tray_recognition_20261122.sql and the item-type reward core.
begin;

create table smart_bin_private.ai_recognition (
  recognition_id uuid primary key default gen_random_uuid(),
  disposal_id uuid not null unique references public.disposal_record(disposal_id),
  detected_item text not null check (detected_item='computer_mouse'),
  confidence_score numeric(5,2) not null default 0 check (confidence_score between 0 and 100),
  recognition_status text not null default 'pending' check (recognition_status in ('pending','accepted','manual_review','rejected')),
  review_note text,
  recognized_at timestamptz not null default now(),
  capture_command_id uuid not null unique references smart_bin_private.station_command(command_id),
  after_outcome text not null check (after_outcome in ('empty','occupied','uncertain')),
  after_photo bytea check (octet_length(after_photo) between 4 and 262144),
  pending_reason text check (pending_reason in ('object_present','tray_uncertain','reward_unavailable','account_unavailable')),
  check (recognition_status<>'accepted' or (after_outcome='empty' and pending_reason is null)),
  check (recognition_status<>'manual_review' or pending_reason is not null),
  check (after_outcome='uncertain' or after_photo is not null)
);
alter table smart_bin_private.ai_recognition enable row level security;
revoke all on smart_bin_private.ai_recognition from public,anon,authenticated,service_role;

alter function smart_bin_private.station_snapshot(public.qr_code_session,boolean)
  rename to station_snapshot_before_mouse_reward;
create function smart_bin_private.station_snapshot(s public.qr_code_session, include_photo boolean)
returns jsonb language plpgsql set search_path='' as $$
declare result jsonb; receipt jsonb;
begin
  result:=smart_bin_private.station_snapshot_before_mouse_reward(s,include_photo);
  if s.declared_category='computer_mouse' then
    select jsonb_build_object('stage',case when t.reward_transaction_id is null then 'mouse_pending' else 'mouse_rewarded' end,
      'points',coalesce(t.points,0),'disposal_id',d.disposal_id,'pending_reason',r.pending_reason)
      into receipt from public.disposal_record d join smart_bin_private.ai_recognition r using(disposal_id)
      left join public.reward_transaction t on t.source_type='smart_bin_disposal' and t.source_id=d.disposal_id
        and t.transaction_type='earn' where d.qr_session_id=s.qr_session_id;
  end if;
  return result || coalesce(receipt,'{}'::jsonb);
end $$;
revoke all on function smart_bin_private.station_snapshot(public.qr_code_session,boolean) from public,anon,authenticated,service_role;

create function public.smart_bin_mouse_drop_result(p_device_id uuid,p_device_secret text,p_qr_session_id uuid,
  p_command_id uuid,p_capture_id uuid,p_outcome text,p_photo_base64 text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare authz jsonb; cust uuid; s public.qr_code_session; tray smart_bin_private.station_command;
  cap smart_bin_private.station_command; d public.disposal_record; prior smart_bin_private.ai_recognition;
  jpg bytea; reason text; stamp timestamptz; rate_at timestamptz; movement uuid; credited integer;
begin
  -- The score, customer, bin and reward rule are derived from device-bound records.
  if p_outcome is null or p_outcome not in ('empty','occupied','uncertain')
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
        or prior.capture_command_id<>p_capture_id or prior.after_outcome<>p_outcome or prior.after_photo is distinct from jpg then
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
  reason:=case when p_outcome='occupied' then 'object_present'
    when p_outcome<>'empty' or jpg=cap.photo then 'tray_uncertain'
    when not reward_private.eligible(cust) then 'account_unavailable'
    when not exists(select 1 from public.reward_rule where is_active and source_type='smart_bin_disposal'
      and item_category='computer_mouse' and effective_from<=rate_at and (effective_to is null or effective_to>rate_at))
      then 'reward_unavailable' end;
  insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,
      disposed_at,recorded_by_device_id,device_event_id)
    values(cust,s.bin_code,s.qr_session_id,'computer_mouse','pending',tray.claimed_at,p_device_id,tray.command_id)
    returning * into d;
  if reason is null then
    -- Use the same ledger, rule engine and notification triggers as the wallet.
    -- A changed rate rolls back the attempted movement and its notifications.
    begin
      movement:=reward_private.post_verified_earn(cust,'smart_bin_disposal',d.disposal_id,
        'computer_mouse',rate_at,null,'smart-bin-mouse:'||d.disposal_id);
      select points into credited from public.reward_transaction where reward_transaction_id=movement;
      if credited is distinct from 100 then raise sqlstate 'P0M01' using message='Mouse reward rate changed'; end if;
    exception when sqlstate 'P0M01' then reason:='reward_unavailable';
    end;
  end if;
  if reason is null then
    update public.disposal_record set disposal_status='accepted',verified_at=stamp where disposal_id=d.disposal_id;
  end if;
  insert into smart_bin_private.ai_recognition(disposal_id,detected_item,confidence_score,recognition_status,
    pending_reason,recognized_at,capture_command_id,after_outcome,after_photo)
    values(d.disposal_id,'computer_mouse',round(100*(cap.recognition->>'confidence')::numeric,2),
      case when reason is null then 'accepted' else 'manual_review' end,reason,stamp,cap.command_id,p_outcome,jpg);
  update smart_bin_private.station_command set succeeded=(jpg is not null),finished_at=stamp where command_id=tray.command_id;
  update public.qr_code_session set closed_at=stamp,failure_reason=null where qr_session_id=s.qr_session_id;
  return smart_bin_private.station_snapshot(s,false)||jsonb_build_object('replayed',false);
end $$;
revoke all on function public.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function public.smart_bin_mouse_drop_result(uuid,text,uuid,uuid,uuid,text,text) to service_role;
notify pgrst,'reload schema';
commit;
