-- LOCAL REVIEW ONLY. Separate owner approval is required for live installation.
-- Isolated demo state; no real bin/device/QR/disposal/wallet/ledger is mutated.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
create schema smart_bin_demo_private;
revoke all on schema smart_bin_demo_private from public,anon,authenticated,service_role;
create table smart_bin_demo_private.access (
  customer_id uuid primary key references public.customer(customer_id),
  enabled boolean not null,
  granted_by uuid not null references public.profiles(id),
  updated_at timestamptz not null default now()
);
create table smart_bin_demo_private.workspace (
  customer_id uuid primary key references public.customer(customer_id),
  state jsonb not null check(jsonb_typeof(state)='object'),
  updated_at timestamptz not null default now()
);
alter table smart_bin_demo_private.access enable row level security;
alter table smart_bin_demo_private.workspace enable row level security;
revoke all on all tables in schema smart_bin_demo_private from public,anon,authenticated,service_role;

create function public.get_smart_bin_demo(p_customer_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor public.app_role:=public.current_app_role(); customer uuid; allowed boolean:=false;
  enabled boolean:=private.demo_enabled(); result jsonb; saved jsonb; accounts jsonb:='[]';
begin
  if actor is null or actor not in ('customer','admin') then
    raise exception 'An active customer or administrator account is required.' using errcode='42501';
  end if;
  if actor='admin' then
    select coalesce(jsonb_agg(jsonb_build_object('customer_id',a.customer_id,'name',p.display_name,
      'email',p.email,'enabled',a.enabled) order by p.display_name,a.customer_id),'[]') into accounts
      from smart_bin_demo_private.access a join public.customer c on c.customer_id=a.customer_id
      join public.profiles p on p.id=c.user_id;
    customer:=p_customer_id;
    if customer is not null and not exists(select 1 from smart_bin_demo_private.access where customer_id=customer) then
      raise exception 'Choose a registered test account.' using errcode='22023';
    end if;
    allowed:=true;
  else
    select c.customer_id into customer from public.customer c where c.user_id=auth.uid() and c.customer_status='active';
    if customer is null or (p_customer_id is not null and p_customer_id<>customer) then
      raise exception 'Your own active customer account is required.' using errcode='42501';
    end if;
    select coalesce((select a.enabled from smart_bin_demo_private.access a where a.customer_id=customer),false) into allowed;
  end if;
  if actor='admin' or (enabled and allowed) then
    select state-'qr_hash' into saved from smart_bin_demo_private.workspace where customer_id=customer;
  end if;
  result:=jsonb_build_object('enabled',enabled,'allowed',allowed,'is_admin',actor='admin',
    'customer_id',customer,'server_time',clock_timestamp(),'accounts',accounts,'state',saved);
  if enabled and allowed then
    result:=result||jsonb_build_object(
      'bins',(select coalesce(jsonb_agg(jsonb_build_object('bin_code',b.bin_code,'location_name',b.location_name,
        'status',b.status,'fill_level',b.fill_level) order by b.bin_code),'[]') from public.smart_bin b where b.archived_at is null),
      'rules',(select coalesce(jsonb_agg(to_jsonb(r) order by r.item_category,r.version desc),'[]') from
        (select rule_id,rule_key,version,item_category,base_points,weight_points_per_kg,campaign_bonus_points,
          campaign_start_at,campaign_end_at,max_points,is_active,effective_from,effective_to
        from public.reward_rule where source_type='smart_bin_disposal' order by created_at desc limit 100) r));
  else result:=result||jsonb_build_object('bins','[]'::jsonb,'rules','[]'::jsonb);
  end if;
  return result;
end $$;

create function public.admin_set_smart_bin_demo_access(p_email text,p_enabled boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare customer uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501';
  end if;
  if p_enabled is null or p_email is null or length(btrim(p_email)) not between 3 and 254 then
    raise exception 'Enter a test customer email address.' using errcode='22023';
  end if;
  select c.customer_id into customer from public.profiles p join public.customer c on c.user_id=p.id
    where lower(p.email)=lower(btrim(p_email)) and (not p_enabled or
      (p.role='customer' and p.status='active' and p.deleted_at is null and c.customer_status='active')) for share of p,c;
  if customer is null then raise exception 'No active customer account matches this email.' using errcode='22023'; end if;
  insert into smart_bin_demo_private.access(customer_id,enabled,granted_by) values(customer,p_enabled,auth.uid())
    on conflict(customer_id) do update set enabled=excluded.enabled,granted_by=excluded.granted_by,updated_at=now();
  return public.get_smart_bin_demo(customer);
end $$;

create function public.smart_bin_demo_step(
  p_action text,p_bin_code text default null,p_session_id uuid default null,p_qr_payload text default null,
  p_disposal_id uuid default null,p_item_type text default null,p_result text default null,
  p_weight_kg numeric default null,p_rule_id uuid default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare customer uuid; saved jsonb; session jsonb; record jsonb; wallet jsonb; tx jsonb;
  records jsonb; transactions jsonb; stamp timestamptz; sid uuid; did uuid;
  secret text; payload text; expected_hash text; account uuid; result jsonb; idx integer;
  rule public.reward_rule%rowtype; points integer:=0; weight_points numeric:=0; bonus integer:=0;
  current_points integer; request_parts text[]; sample boolean:=false;
begin
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Your own active customer account is required.' using errcode='42501';
  end if;
  -- Locks serialize account closure, access revocation and switch changes with a step.
  perform 1 from public.profiles where id=auth.uid() and role='customer' and status='active' and deleted_at is null for share;
  if not found then raise exception 'An active customer account is required.' using errcode='42501'; end if;
  select c.customer_id into customer from public.customer c where c.user_id=auth.uid() and c.customer_status='active' for share;
  if customer is null then raise exception 'An active customer account is required.' using errcode='42501'; end if;
  perform 1 from private.app_setting where setting_key='demo_arrival' and enabled for share;
  if not found then raise exception 'Demo shortcuts are off. Ask an administrator to turn them on.' using errcode='42501'; end if;
  perform 1 from smart_bin_demo_private.access where customer_id=customer and enabled for share;
  if not found then raise exception 'Ask an administrator to approve this account for Smart Bin demos.' using errcode='42501'; end if;
  if p_action is null or p_action not in ('create','scan','deposit','result','cancel','reset') then
    raise exception 'Choose a supported demo action.' using errcode='22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('smart-bin-demo:'||customer::text,0));
  select state into saved from smart_bin_demo_private.workspace where customer_id=customer for update;
  stamp:=clock_timestamp();
  if p_action='reset' then
    delete from smart_bin_demo_private.workspace where customer_id=customer;
    return public.get_smart_bin_demo();
  end if;
  if saved is null then
    account:=gen_random_uuid();
    saved:=jsonb_build_object('wallet',jsonb_build_object('reward_account_id',account,'customer_id',customer,
      'total_points',0,'tier_level','basic','updated_at',stamp),
      'session',null,'records','[]'::jsonb,'transactions','[]'::jsonb);
  end if;
  session:=saved->'session'; records:=saved->'records'; transactions:=saved->'transactions'; wallet:=saved->'wallet';
  sid:=(session->>'qr_session_id')::uuid;
  if p_action='create' then
    if p_bin_code is null or not exists(select 1 from public.smart_bin where bin_code=p_bin_code
      and archived_at is null and status in ('normal','almost_full') and fill_level<90 for share) then
      raise exception 'Choose a current Normal or Almost full bin with space.' using errcode='22023';
    end if;
    if jsonb_array_length(records)>=25 then raise exception 'Reset the demo before adding more records.' using errcode='22023'; end if;
    if exists(select 1 from jsonb_array_elements(records) r where r->>'disposal_status'='pending') then
      raise exception 'Set the pending demo recognition result first.' using errcode='22023';
    end if;
    if session->>'session_status'='active' and (session->>'expired_at')::timestamptz>stamp
      and p_session_id is distinct from sid then raise exception 'A demo QR already exists. Refresh before retrying.' using errcode='40001'; end if;
    if session->>'session_status'='used' and session->>'closed_at' is null
      and (session->>'evidence_deadline')::timestamptz>stamp then
      raise exception 'Deposit the demo item or wait for this session to end.' using errcode='22023';
    end if;
    sid:=gen_random_uuid(); secret:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
    payload:='ecocycle:demo-disposal:v1:'||sid::text||':'||secret;
    session:=jsonb_build_object('qr_session_id',sid,'customer_id',customer,'bin_code',p_bin_code,
      'session_status','active','created_at',stamp,'expired_at',stamp+interval '120 seconds',
      'verified_at',null,'verified_device_id',null,'verification_request_id',null,
      'evidence_deadline',null,'closed_at',null,'failure_reason',null);
    saved:=saved||jsonb_build_object('qr_hash',encode(sha256(convert_to(payload,'UTF8')),'hex'));
  else
    if sid is null or p_session_id is distinct from sid then
      raise exception 'This demo session changed. Refresh and try again.' using errcode='40001';
    end if;
    if p_action='scan' then
      request_parts:=string_to_array(p_qr_payload,':');
      if p_qr_payload is null or length(p_qr_payload)>256 or array_length(request_parts,1)<>5
        or request_parts[1]<>'ecocycle' or request_parts[2]<>'demo-disposal' or request_parts[3]<>'v1'
        or request_parts[4]<>sid::text or encode(sha256(convert_to(p_qr_payload,'UTF8')),'hex') is distinct from saved->>'qr_hash' then
        raise exception 'This demo QR does not match your session.' using errcode='22023';
      end if;
      if session->>'session_status'='used' then return public.get_smart_bin_demo(); end if;
      if session->>'session_status'<>'active' or (session->>'expired_at')::timestamptz<=stamp then
        raise exception 'This demo QR has expired or was cancelled.' using errcode='22023';
      end if;
      if not exists(select 1 from public.smart_bin where bin_code=session->>'bin_code'
        and archived_at is null and status in ('normal','almost_full') and fill_level<90 for share) then
        raise exception 'The selected bin is no longer available.' using errcode='22023';
      end if;
      session:=session||jsonb_build_object('session_status','used','verified_at',stamp,'evidence_deadline',stamp+interval '5 minutes');
    elsif p_action='cancel' then
      if session->>'session_status'='failed' then return public.get_smart_bin_demo(); end if;
      if session->>'session_status'<>'active' then raise exception 'Only an unscanned demo QR can be cancelled.' using errcode='22023'; end if;
      session:=session||jsonb_build_object('session_status','failed','closed_at',stamp,'failure_reason','cancelled');
    elsif p_action='deposit' then
      if exists(select 1 from jsonb_array_elements(records) r where r->>'qr_session_id'=sid::text) then return public.get_smart_bin_demo(); end if;
      if session->>'session_status'<>'used' or session->>'closed_at' is not null or (session->>'evidence_deadline')::timestamptz<=stamp then
        raise exception 'Scan the demo QR and deposit within five minutes.' using errcode='22023';
      end if;
      did:=gen_random_uuid();
      record:=jsonb_build_object('disposal_id',did,'customer_id',customer,'bin_code',session->>'bin_code',
        'qr_session_id',sid,'item_type','unclassified','disposal_status','pending','disposed_at',stamp,
        'recorded_by_device_id',null,'device_event_id',null,'verified_at',null,'demo',true);
      records:=jsonb_build_array(record)||records;
      session:=session||jsonb_build_object('closed_at',stamp);
    elsif p_action='result' then
      select value,ordinality::integer-1 into record,idx from jsonb_array_elements(records) with ordinality
        where value->>'disposal_id'=p_disposal_id::text and value->>'qr_session_id'=sid::text;
      if record is null then raise exception 'Choose the deposited demo item.' using errcode='22023'; end if;
      if p_result is null or p_result not in ('accepted','rejected') or p_item_type is null
        or p_item_type not in ('usb_cable','phone_charger','wired_earphones','computer_mouse')
        or p_weight_kg is null or p_weight_kg<0 or p_weight_kg>1000 or p_weight_kg='NaN'::numeric then
        raise exception 'Choose an item/result and a demo weight from 0 to 1000 kg.' using errcode='22023';
      end if;
      if record->>'disposal_status'<>'pending' then
        if record->>'disposal_status'=p_result and record->>'item_type'=p_item_type
          and (record->>'demo_weight_kg')::numeric=p_weight_kg
          and (record->>'demo_rule_id')::uuid is not distinct from p_rule_id then return public.get_smart_bin_demo(); end if;
        raise exception 'This demo result is already final. Start another demo to try a different result.' using errcode='40001';
      end if;
      if p_result='accepted' then
        if p_rule_id is null then points:=10; sample:=true;
        else
          select * into rule from public.reward_rule where rule_id=p_rule_id and source_type='smart_bin_disposal' and item_category=p_item_type;
          if rule.rule_id is null then raise exception 'Choose a Smart Bin rule for this item.' using errcode='22023'; end if;
          weight_points:=p_weight_kg*rule.weight_points_per_kg;
          bonus:=case when stamp>=rule.campaign_start_at and stamp<rule.campaign_end_at then rule.campaign_bonus_points else 0 end;
          points:=least(rule.max_points::numeric,floor(rule.base_points::numeric+weight_points+bonus))::integer;
        end if;
      end if;
      current_points:=(wallet->>'total_points')::integer;
      if current_points::bigint+points>2147483647 then raise exception 'Reset the demo wallet before adding more points.' using errcode='22023'; end if;
      record:=record||jsonb_build_object('item_type',p_item_type,'disposal_status',p_result,
        'verified_at',case when p_result='accepted' then stamp else null end,
        'demo_weight_kg',p_weight_kg,'demo_rule_id',p_rule_id,'demo_sample_rate',sample,'demo_points',points);
      records:=jsonb_set(records,array[idx::text],record);
      if points>0 then
        wallet:=wallet||jsonb_build_object('total_points',current_points+points,'updated_at',stamp);
        tx:=jsonb_build_object('reward_transaction_id',gen_random_uuid(),'reward_account_id',wallet->>'reward_account_id',
          'source_type','smart_bin_disposal','source_id',p_disposal_id,'points',points,'transaction_type','earn',
          'created_at',stamp,'idempotency_key','demo:'||p_disposal_id::text,'rule_id',p_rule_id,
          'balance_after',current_points+points,'reverses_transaction_id',null,'actor_user_id',auth.uid(),
          'reason','Demo only; cannot be redeemed','calculation_breakdown',jsonb_build_object('demo',true,
            'sample_rate',sample,'base_points',case when sample then 10 else rule.base_points end,
            'weight_points',weight_points,'campaign_points',bonus,'points',points));
        transactions:=jsonb_build_array(tx)||transactions;
      end if;
    end if;
  end if;
  saved:=saved||jsonb_build_object('session',session,'records',records,'transactions',transactions,'wallet',wallet);
  insert into smart_bin_demo_private.workspace(customer_id,state) values(customer,saved)
    on conflict(customer_id) do update set state=excluded.state,updated_at=stamp;
  result:=public.get_smart_bin_demo();
  if payload is not null then result:=result||jsonb_build_object('qr_payload',payload); end if;
  return result;
end $$;

revoke all on function public.get_smart_bin_demo(uuid),public.admin_set_smart_bin_demo_access(text,boolean),
  public.smart_bin_demo_step(text,text,uuid,text,uuid,text,text,numeric,uuid) from public,anon,authenticated,service_role;
grant execute on function public.get_smart_bin_demo(uuid),public.admin_set_smart_bin_demo_access(text,boolean),
  public.smart_bin_demo_step(text,text,uuid,text,uuid,text,text,numeric,uuid) to authenticated;
notify pgrst,'reload schema';
commit;
