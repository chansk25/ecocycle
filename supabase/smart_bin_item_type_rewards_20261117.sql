-- LOCAL REVIEW ONLY. Separate owner approval required before live SQL.
-- Smart Bin rewards use the accepted item type, without a load cell or weight input.
-- Keeps original/shared attributes, historical rules/earnings and other reward sources.
-- Installation changes no records, balances, rules, access flags or device functions.
begin;
set local lock_timeout='10s';
set local statement_timeout='30s';
do $$ begin
  if not exists(select 1 from pg_proc where oid=to_regprocedure('reward_private.post_verified_earn(uuid,text,uuid,text,timestamp with time zone,numeric,text)') and md5(replace(prosrc,E'\r\n',E'\n'))='8b9d50abe4b2ee93dbc8e22be471a8ce')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.get_smart_bin_demo(uuid)') and md5(replace(prosrc,E'\r\n',E'\n'))='caffd4ed0dfcb2ab9168e4a5f75fdf10')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.smart_bin_demo_step(text,text,uuid,text,uuid,text,text,numeric,uuid)') and md5(replace(prosrc,E'\r\n',E'\n'))='0dd8850e4938a70d3c565cb480713d1f')
    or not exists(select 1 from pg_proc where oid=to_regprocedure('public.admin_create_reward_rule(jsonb)') and md5(replace(prosrc,E'\r\n',E'\n'))='afaf85aa5012e37d7c61c83e70e77d03') then
    raise exception 'Unexpected reward/demo function version. Review before replacing it.';
  end if;
end $$;

create or replace function reward_private.post_verified_earn(
  p_customer uuid,p_source text,p_source_id uuid,p_category text,p_completed_at timestamptz,
  p_verified_weight_kg numeric,p_key text
) returns uuid language plpgsql security definer set search_path='' as $$
declare account uuid; rule public.reward_rule%rowtype; prior public.reward_transaction%rowtype;
  amount integer; bonus integer; weight numeric; entry uuid; inputs jsonb;
begin
  if p_source is null or p_source not in ('smart_bin_disposal','home_collection','marketplace_order')
    or p_source_id is null or p_completed_at is null or not isfinite(p_completed_at) or p_completed_at>now()
    or p_key is null or length(trim(p_key)) not between 1 and 160
    or (p_source<>'smart_bin_disposal' and p_verified_weight_kg is not null and (p_verified_weight_kg<0 or p_verified_weight_kg>1000
      or p_verified_weight_kg='NaN'::numeric)) then raise exception 'Invalid trusted reward inputs.'; end if;
  -- Global ordering before profile/customer/wallet locks also serializes retries
  -- across wallets. Foundation prioritizes correctness over posting throughput.
  perform pg_advisory_xact_lock(735031);
  account:=reward_private.provision(p_customer);
  if account is null or not reward_private.eligible(p_customer) then raise exception 'Active customer required.'; end if;
  perform 1 from public.reward_account where reward_account_id=account for update;
  inputs:=jsonb_build_object('category',p_category,'completed_at',p_completed_at);
  if p_source<>'smart_bin_disposal' then inputs:=inputs||jsonb_build_object('verified_weight_kg',p_verified_weight_kg); end if;
  select * into prior from public.reward_transaction where idempotency_key=p_key;
  if prior.reward_transaction_id is null then
    select * into prior from public.reward_transaction where source_type=p_source and source_id=p_source_id and transaction_type='earn';
  end if;
  if prior.reward_transaction_id is not null then
    if prior.reward_account_id<>account or prior.source_type<>p_source or prior.source_id is distinct from p_source_id
      or prior.transaction_type<>'earn' or (case when p_source='smart_bin_disposal' then (prior.calculation_breakdown->'inputs')-'verified_weight_kg' else prior.calculation_breakdown->'inputs' end) is distinct from inputs then
      raise exception 'Conflicting reward retry.';
    end if;
    return prior.reward_transaction_id;
  end if;
  select * into rule from public.reward_rule where is_active and source_type=p_source and item_category=p_category
    and effective_from<=p_completed_at and (effective_to is null or p_completed_at<effective_to);
  if rule.rule_id is null then raise exception 'No approved active reward rule.'; end if;
  -- Smart Bin rewards are per accepted item type; the compatibility weight argument is ignored.
  weight:=case when p_source='smart_bin_disposal' then 0 else coalesce(p_verified_weight_kg,0)*rule.weight_points_per_kg end;
  bonus:=case when p_completed_at>=rule.campaign_start_at and p_completed_at<rule.campaign_end_at then rule.campaign_bonus_points else 0 end;
  amount:=least(rule.max_points::numeric,floor(rule.base_points::numeric+weight+bonus))::integer;
  if amount=0 then return null; end if;
  insert into public.reward_transaction(reward_account_id,source_type,source_id,points,idempotency_key,rule_id,balance_after,calculation_breakdown)
    values(account,p_source,p_source_id,amount,p_key,rule.rule_id,0,
      jsonb_build_object('inputs',inputs,'base_points',rule.base_points,'campaign_points',bonus,'points',amount)
      ||case when p_source='smart_bin_disposal' then '{}'::jsonb else jsonb_build_object('weight_points',weight) end)
    returning reward_transaction_id into entry;
  return entry;
end $$;

create or replace function public.admin_create_reward_rule(p_rule jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare rule public.reward_rule%rowtype; id uuid;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.'; end if;
  if p_rule is null or jsonb_typeof(p_rule)<>'object' then raise exception 'Invalid rule.'; end if;
  perform pg_advisory_xact_lock(735032);
  rule:=jsonb_populate_record(null::public.reward_rule,p_rule);
  if rule.source_type='smart_bin_disposal' then rule.weight_points_per_kg:=0; end if;
  insert into public.reward_rule(rule_key,version,source_type,item_category,base_points,weight_points_per_kg,
    campaign_bonus_points,campaign_start_at,campaign_end_at,max_points,effective_from,effective_to,created_by)
  values(rule.rule_key,(select coalesce(max(version),0)+1 from public.reward_rule where rule_key=rule.rule_key),rule.source_type,
    rule.item_category,rule.base_points,coalesce(rule.weight_points_per_kg,0),coalesce(rule.campaign_bonus_points,0),
    rule.campaign_start_at,rule.campaign_end_at,rule.max_points,rule.effective_from,rule.effective_to,auth.uid()) returning rule_id into id;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
    values(auth.uid(),'admin','reward.rule_created','reward_rule',id::text,'Created inactive reward rule version',jsonb_build_object('rule_id',id));
  return id;
end $$;

create or replace function public.get_smart_bin_demo(p_customer_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor public.app_role:=public.current_app_role(); customer uuid; allowed boolean:=false;
  enabled boolean:=private.demo_enabled(); result jsonb; saved jsonb; accounts jsonb:='[]'; receipt jsonb;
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
      raise exception 'Choose an approved test account.' using errcode='22023';
    end if;
    allowed:=true;
  else
    select c.customer_id into customer from public.customer c where c.user_id=auth.uid() and c.customer_status='active';
    if customer is null or (p_customer_id is not null and p_customer_id<>customer) then
      raise exception 'Your own active customer account is required.' using errcode='42501';
    end if;
    select coalesce((select a.enabled from smart_bin_demo_private.access a where a.customer_id=customer),false) into allowed;
    if enabled and allowed then
      select state->'connected_results' into receipt from smart_bin_demo_private.workspace where customer_id=customer;
      saved:=jsonb_build_object(
        'session',(select to_jsonb(s) from public.qr_code_session s where s.customer_id=customer and s.is_demo order by s.created_at desc,s.qr_session_id desc limit 1),
        'records',(select coalesce(jsonb_agg(to_jsonb(d)||jsonb_build_object(
          'demo',true,
          'demo_rule_id',receipt->d.disposal_id::text->'rule_id',
          'demo_points',(select coalesce(sum(t.points),0) from public.reward_transaction t join public.reward_account a on a.reward_account_id=t.reward_account_id
            where a.customer_id=customer and t.source_type='smart_bin_disposal' and t.source_id=d.disposal_id)
        ) order by d.disposed_at desc,d.disposal_id desc),'[]') from (
          select * from public.disposal_record where customer_id=customer and is_demo order by disposed_at desc,disposal_id desc limit 25) d),
        'wallet',(select to_jsonb(a) from public.reward_account a where a.customer_id=customer),
        'transactions',(select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc,t.reward_transaction_id desc),'[]') from (
          select t.* from public.reward_transaction t join public.reward_account a on a.reward_account_id=t.reward_account_id
          join public.disposal_record d on d.disposal_id=t.source_id and d.customer_id=customer and d.is_demo
          where a.customer_id=customer and t.source_type='smart_bin_disposal'
          order by t.created_at desc,t.reward_transaction_id desc limit 25) t)
      );
    end if;
  end if;
  result:=jsonb_build_object('storage_mode','normal','reward_basis','item_type','enabled',enabled,'allowed',allowed,'is_admin',actor='admin',
    'customer_id',customer,'server_time',clock_timestamp(),'accounts',accounts,'state',saved);
  if enabled and allowed and actor='customer' then
    result:=result||jsonb_build_object(
      'bins',(select coalesce(jsonb_agg(jsonb_build_object('bin_code',b.bin_code,'location_name',b.location_name,
        'status',b.status,'fill_level',b.fill_level) order by b.bin_code),'[]') from public.smart_bin b where b.archived_at is null),
      'rules',(select coalesce(jsonb_agg(to_jsonb(r) order by r.item_category,r.version desc),'[]') from (
        select rule_id,rule_key,version,item_category,base_points,campaign_bonus_points,
          campaign_start_at,campaign_end_at,max_points,is_active,effective_from,effective_to
        from public.reward_rule where source_type='smart_bin_disposal' and is_active and effective_from<=now()
          and (effective_to is null or now()<effective_to) order by created_at desc limit 100) r));
  else result:=result||jsonb_build_object('bins','[]'::jsonb,'rules','[]'::jsonb); end if;
  return result;
end $$;

create or replace function public.smart_bin_demo_step(
  p_action text,p_bin_code text default null,p_session_id uuid default null,p_qr_payload text default null,
  p_disposal_id uuid default null,p_item_type text default null,p_result text default null,
  p_weight_kg numeric default null,p_rule_id uuid default null
) returns jsonb language plpgsql security definer set search_path='' as $$
declare customer uuid; stamp timestamptz; reward_at timestamptz:=now(); session public.qr_code_session%rowtype;
  disposal public.disposal_record%rowtype; rule public.reward_rule%rowtype; prior jsonb;
  sid uuid; secret text; payload text; parts text[]; result jsonb; transaction_id uuid;
begin
  -- p_weight_kg is retained only for old clients; it is not required, stored or used.
  if public.current_app_role() is distinct from 'customer'::public.app_role then
    raise exception 'Your own active customer account is required.' using errcode='42501';
  end if;
  if p_action is null or p_action not in ('create','scan','deposit','result','cancel','reset') then
    raise exception 'Choose a supported demo action.' using errcode='22023'; end if;
  -- Match the reward core's global -> profile -> customer -> wallet lock order.
  perform pg_advisory_xact_lock(735031);
  select c.customer_id into customer from public.customer c where c.user_id=auth.uid();
  if customer is null then raise exception 'An active customer account is required.' using errcode='42501'; end if;
  perform smart_bin_private.lock_customer(customer);
  perform 1 from private.app_setting where setting_key='demo_arrival' and enabled for share;
  if not found then raise exception 'Demo shortcuts are off.' using errcode='42501'; end if;
  perform 1 from smart_bin_demo_private.access where customer_id=customer and enabled for share;
  if not found then raise exception 'Ask an administrator to approve this account for demo shortcuts.' using errcode='42501'; end if;
  stamp:=clock_timestamp();
  if p_action='create' then
    perform 1 from public.smart_bin where bin_code=p_bin_code and archived_at is null
      and status in ('normal','almost_full') and fill_level<90 for share;
    if not found then raise exception 'Choose a current Normal or Almost full bin with space.' using errcode='22023'; end if;
    if exists(select 1 from public.disposal_record where customer_id=customer and disposal_status='pending') then
      raise exception 'Set the pending disposal recognition result first.' using errcode='22023'; end if;
    if exists(select 1 from public.qr_code_session where customer_id=customer and session_status='used'
      and closed_at is null and evidence_deadline>stamp) then raise exception 'Complete the current deposit attempt first.' using errcode='22023'; end if;
    if (select count(*) from public.qr_code_session where customer_id=customer and created_at>stamp-interval '1 hour')>=30 then
      raise exception 'Too many QR codes. Please try again later.' using errcode='22023'; end if;
    select * into session from public.qr_code_session where customer_id=customer and session_status='active' for update;
    if found then
      if not session.is_demo and session.expired_at>stamp then raise exception 'Cancel the active hardware QR on the regular disposal page first.' using errcode='22023'; end if;
      if session.is_demo and session.expired_at>stamp and p_session_id is distinct from session.qr_session_id then
        raise exception 'A demo QR already exists. Reload before retrying.' using errcode='40001'; end if;
      update public.qr_code_session set session_status=case when expired_at<=stamp then 'expired' else 'failed' end,
        closed_at=stamp,failure_reason=case when expired_at<=stamp then 'expired' else 'replaced' end
        where qr_session_id=session.qr_session_id;
    end if;
    if exists(select 1 from public.qr_code_session where customer_id=customer and created_at>stamp-interval '5 seconds') then
      raise exception 'Wait five seconds before generating another QR.' using errcode='22023'; end if;
    sid:=gen_random_uuid(); secret:=smart_bin_private.new_secret();
    insert into public.qr_code_session(qr_session_id,customer_id,bin_code,session_status,created_at,expired_at,is_demo)
      values(sid,customer,p_bin_code,'active',stamp,stamp+interval '120 seconds',true);
    insert into smart_bin_private.session_secret(qr_session_id,token_hash) values(sid,smart_bin_private.hash_secret(secret));
    payload:='ecocycle:demo-disposal:v1:'||sid::text||':'||secret;
  else
    if p_action='reset' and p_session_id is null then
      select * into session from public.qr_code_session where customer_id=customer and is_demo order by created_at desc,qr_session_id desc limit 1 for update;
    else select * into session from public.qr_code_session where qr_session_id=p_session_id and customer_id=customer and is_demo for update; end if;
    if session.qr_session_id is null then raise exception 'Choose your own saved demo QR activity.' using errcode='40001'; end if;
    if p_action='scan' then
      parts:=string_to_array(p_qr_payload,':');
      if p_qr_payload is null or length(p_qr_payload)>256 or array_length(parts,1)<>5 or parts[1]<>'ecocycle'
        or parts[2]<>'demo-disposal' or parts[3]<>'v1' or parts[4]<>session.qr_session_id::text
        or not exists(select 1 from smart_bin_private.session_secret where qr_session_id=session.qr_session_id
          and token_hash=smart_bin_private.hash_secret(parts[5])) then
        raise exception 'This demo QR does not match your saved session.' using errcode='22023'; end if;
      if session.session_status='used' then return public.get_smart_bin_demo(); end if;
      if session.session_status<>'active' or session.expired_at<=stamp then raise exception 'This QR has expired or was cancelled.' using errcode='22023'; end if;
      perform 1 from public.smart_bin where bin_code=session.bin_code and archived_at is null
        and status in ('normal','almost_full') and fill_level<90 for share;
      if not found then raise exception 'The selected bin is no longer available.' using errcode='22023'; end if;
      update public.qr_code_session set session_status='used',verified_at=stamp,
        verification_request_id=gen_random_uuid(),evidence_deadline=stamp+interval '5 minutes' where qr_session_id=session.qr_session_id;
    elsif p_action in ('cancel','reset') then
      if p_action='cancel' and session.session_status not in ('active','failed') then
        raise exception 'Only an unscanned QR can be cancelled.' using errcode='22023'; end if;
      if session.session_status='active' then
        update public.qr_code_session set session_status='failed',closed_at=stamp,failure_reason='cancelled' where qr_session_id=session.qr_session_id;
      elsif p_action='reset' and session.session_status='used' then
        update public.qr_code_session set closed_at=coalesce(closed_at,stamp),failure_reason=coalesce(failure_reason,'demo_ended') where qr_session_id=session.qr_session_id;
        update public.disposal_record set disposal_status='rejected' where qr_session_id=session.qr_session_id and customer_id=customer and is_demo and disposal_status='pending';
      end if;
    elsif p_action='deposit' then
      if exists(select 1 from public.disposal_record where qr_session_id=session.qr_session_id and customer_id=customer and is_demo) then return public.get_smart_bin_demo(); end if;
      if session.session_status<>'used' or session.closed_at is not null or session.evidence_deadline<=stamp then
        raise exception 'Scan the demo QR and deposit within five minutes.' using errcode='22023'; end if;
      insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,disposed_at,is_demo)
        values(customer,session.bin_code,session.qr_session_id,'unclassified','pending',stamp,true);
      update public.qr_code_session set closed_at=stamp where qr_session_id=session.qr_session_id;
    elsif p_action='result' then
      select * into disposal from public.disposal_record where disposal_id=p_disposal_id and customer_id=customer
        and qr_session_id=session.qr_session_id and is_demo for update;
      if disposal.disposal_id is null then raise exception 'Choose your own deposited demo item.' using errcode='22023'; end if;
      if p_result is null or p_result not in ('accepted','rejected') or p_item_type is null
        or p_item_type not in ('usb_cable','phone_charger','wired_earphones','computer_mouse') then
        raise exception 'Choose a supported item type and an accepted or rejected result.' using errcode='22023'; end if;
      if disposal.disposal_status<>'pending' then
        select state->'connected_results'->disposal.disposal_id::text into prior from smart_bin_demo_private.workspace where customer_id=customer;
        if prior->>'result'=p_result and prior->>'item_type'=p_item_type
          and (prior->>'rule_id')::uuid is not distinct from p_rule_id then return public.get_smart_bin_demo(); end if;
        raise exception 'This saved result is already final.' using errcode='40001';
      end if;
      if p_result='accepted' then
        select * into rule from public.reward_rule where source_type='smart_bin_disposal' and item_category=p_item_type and is_active
          and effective_from<=reward_at and (effective_to is null or reward_at<effective_to) for share;
        if rule.rule_id is null then raise exception 'No active Smart Bin reward rule for this item. Ask an administrator to configure Rewards.' using errcode='22023'; end if;
        if p_rule_id is distinct from rule.rule_id then raise exception 'The active reward rule changed. Reload before accepting.' using errcode='40001'; end if;
      end if;
      update public.disposal_record set item_type=p_item_type,disposal_status=p_result,
        verified_at=case when p_result='accepted' then stamp else null end where disposal_id=disposal.disposal_id;
      if p_result='accepted' then
        -- Use the reward core's transaction-time contract for rate/campaign eligibility.
        transaction_id:=reward_private.post_verified_earn(customer,'smart_bin_disposal',disposal.disposal_id,p_item_type,reward_at,null,'smart-bin-demo:'||disposal.disposal_id::text);
      end if;
      prior:=jsonb_build_object('result',p_result,'item_type',p_item_type,'rule_id',p_rule_id,'transaction_id',transaction_id);
      insert into smart_bin_demo_private.workspace(customer_id,state)
        values(customer,jsonb_build_object('connected_results',jsonb_build_object(disposal.disposal_id::text,prior)))
        on conflict(customer_id) do update set state=smart_bin_demo_private.workspace.state||jsonb_build_object('connected_results',
          coalesce(smart_bin_demo_private.workspace.state->'connected_results','{}'::jsonb)||jsonb_build_object(disposal.disposal_id::text,prior)),updated_at=stamp;
    end if;
  end if;
  result:=public.get_smart_bin_demo();
  if payload is not null then result:=result||jsonb_build_object('qr_payload',payload); end if;
  return result;
end $$;

revoke all on function reward_private.post_verified_earn(uuid,text,uuid,text,timestamptz,numeric,text) from public,anon,authenticated,service_role;
revoke all on function public.admin_create_reward_rule(jsonb),public.get_smart_bin_demo(uuid),
  public.smart_bin_demo_step(text,text,uuid,text,uuid,text,text,numeric,uuid) from public,anon,service_role;
grant execute on function public.admin_create_reward_rule(jsonb),public.get_smart_bin_demo(uuid),
  public.smart_bin_demo_step(text,text,uuid,text,uuid,text,text,numeric,uuid) to authenticated;
notify pgrst,'reload schema';
commit;
