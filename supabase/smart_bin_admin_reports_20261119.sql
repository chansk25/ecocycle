-- Read-only admin reporting. Apply separately after owner approval.
-- Requires connected demo, shared rewards/vouchers and bin archive migrations.
-- No existing functions, tables, columns or business records are changed.
begin;

create or replace function public.admin_smart_bin_report_summary(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = '' set timezone = 'UTC' as $$
declare start_at timestamptz; end_at timestamptz;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501';
  end if;
  perform private.check_report_period(p_from,p_to);
  start_at := p_from::timestamp at time zone 'Asia/Kuala_Lumpur';
  end_at := (p_to+1)::timestamp at time zone 'Asia/Kuala_Lumpur';
  return jsonb_build_object(
    'bins', (select jsonb_build_object(
      'total',count(*),'archived',count(*) filter(where archived_at is not null),
      'normal',count(*) filter(where archived_at is null and status='normal'),
      'almost_full',count(*) filter(where archived_at is null and status='almost_full'),
      'full',count(*) filter(where archived_at is null and status='full'),
      'unavailable',count(*) filter(where archived_at is null and status='unavailable'),
      'connected',count(*) filter(where archived_at is null and exists(
        select 1 from smart_bin_private.device d where d.bin_code=b.bin_code
          and d.revoked_at is null and d.last_seen_at>=now()-interval '90 seconds'))
    ) from public.smart_bin b),
    'disposals', (select jsonb_build_object(
      'total',count(*),'accepted',count(*) filter(where disposal_status='accepted'),
      'rejected',count(*) filter(where disposal_status='rejected'),
      'pending',count(*) filter(where disposal_status='pending'),
      'reviewed',count(*) filter(where disposal_status='reviewed'),
      'real',count(*) filter(where not is_demo),'demo',count(*) filter(where is_demo)
    ) from public.disposal_record where disposed_at>=start_at and disposed_at<end_at),
    'items', (select coalesce(jsonb_agg(to_jsonb(i) order by i.item_type),'[]'::jsonb) from (
      select item_type,count(*) as total,
        count(*) filter(where disposal_status='accepted') as accepted,
        count(*) filter(where disposal_status='rejected') as rejected,
        count(*) filter(where disposal_status='pending') as pending,
        count(*) filter(where disposal_status='reviewed') as reviewed,
        count(*) filter(where is_demo) as demo,
        count(*) filter(where not is_demo) as real
      from public.disposal_record where disposed_at>=start_at and disposed_at<end_at group by item_type
    ) i),
    'qr_activity', (select jsonb_build_object(
      'total',count(*),'used',count(*) filter(where session_status='used'),
      'waiting',count(*) filter(where session_status='active' and expired_at>now()),
      'expired',count(*) filter(where session_status='expired' or (session_status='active' and expired_at<=now())),
      'failed',count(*) filter(where session_status='failed'),
      'real',count(*) filter(where not is_demo),'demo',count(*) filter(where is_demo)
    ) from public.qr_code_session where created_at>=start_at and created_at<end_at),
    'rewards', (select jsonb_build_object(
      'earned',coalesce(sum(points) filter(where transaction_type='earn'),0),
      'smart_bin_earned',coalesce(sum(points) filter(where transaction_type='earn' and source_type='smart_bin_disposal'),0),
      'redeemed',coalesce(sum(-points) filter(where transaction_type='redeem'),0),
      'reversed',coalesce(sum(-points) filter(where reverses_transaction_id is not null and points<0),0),
      'refunded',coalesce(sum(points) filter(where reverses_transaction_id is not null and points>0),0),
      'wallet_balance',(select coalesce(sum(total_points),0) from public.reward_account),
      'wallets',(select count(*) from public.reward_account),
      'vouchers_issued',(select count(*) from public.reward_redemption where issued_at>=start_at and issued_at<end_at),
      'vouchers_used',(select count(*) from public.reward_redemption where used_at>=start_at and used_at<end_at)
    ) from public.reward_transaction where created_at>=start_at and created_at<end_at)
  );
end $$;

-- Stable keyset pages: 500 rows plus one lookahead. Cursor is an identifier,
-- not a QR token, device secret or reward idempotency key.
create or replace function public.admin_smart_bin_report_rows(
  p_kind text,p_from date,p_to date,p_after text default null
) returns jsonb language plpgsql stable security definer set search_path = '' set timezone = 'UTC' as $$
declare start_at timestamptz; end_at timestamptz; result jsonb;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501';
  end if;
  perform private.check_report_period(p_from,p_to);
  if p_kind is null or p_kind not in ('smart_bins','disposals','qr_activity','reward_transactions','vouchers')
    or length(p_after)>200 then
    raise exception 'Choose a valid report and cursor.' using errcode='22023';
  end if;
  start_at := p_from::timestamp at time zone 'Asia/Kuala_Lumpur';
  end_at := (p_to+1)::timestamp at time zone 'Asia/Kuala_Lumpur';
  if p_kind='smart_bins' then
    select coalesce(jsonb_agg(to_jsonb(t) order by t._cursor collate "C"),'[]'::jsonb) into result from (
      select b.bin_code as _cursor,b.bin_code,b.location_name,b.address,b.latitude,b.longitude,
        case when b.archived_at is not null then 'archived' else b.status end as status,
        b.fill_level,b.last_updated,b.archived_at,
        case when b.archived_at is not null then 'Disconnected' when exists(
          select 1 from smart_bin_private.device d where d.bin_code=b.bin_code
          and d.revoked_at is null and d.last_seen_at>=now()-interval '90 seconds'
        ) then 'Connected' else 'Disconnected' end as connection
      from public.smart_bin b where p_after is null or b.bin_code collate "C">p_after collate "C"
      order by b.bin_code collate "C" limit 501
    ) t;
  elsif p_kind='disposals' then
    select coalesce(jsonb_agg(to_jsonb(t) order by t._cursor collate "C"),'[]'::jsonb) into result from (
      select d.disposal_id::text as _cursor,d.disposal_id,d.disposed_at,p.display_name as customer,d.customer_id,
        d.bin_code,b.location_name,d.item_type,d.disposal_status as status,
        case when d.is_demo then 'Demo' else 'Real' end as source,d.verified_at,
        points.awarded as awarded_points,points.reversed as reversed_points,
        points.awarded-points.reversed as net_points
      from public.disposal_record d
      left join public.customer c on c.customer_id=d.customer_id
      left join public.profiles p on p.id=c.user_id
      left join public.smart_bin b on b.bin_code=d.bin_code
      cross join lateral (
        select coalesce(sum(e.points),0) as awarded,coalesce(sum(-r.points),0) as reversed
        from public.reward_account a join public.reward_transaction e on e.reward_account_id=a.reward_account_id
          and e.source_type='smart_bin_disposal' and e.source_id=d.disposal_id and e.transaction_type='earn'
        left join public.reward_transaction r on r.reverses_transaction_id=e.reward_transaction_id
          and r.reward_account_id=e.reward_account_id
        where a.customer_id=d.customer_id
      ) points
      where d.disposed_at>=start_at and d.disposed_at<end_at
        and (p_after is null or d.disposal_id::text collate "C">p_after collate "C")
      order by d.disposal_id::text collate "C" limit 501
    ) t;
  elsif p_kind='qr_activity' then
    select coalesce(jsonb_agg(to_jsonb(t) order by t._cursor collate "C"),'[]'::jsonb) into result from (
      select q.qr_session_id::text as _cursor,q.qr_session_id,q.created_at,p.display_name as customer,q.customer_id,
        q.bin_code,b.location_name,
        case when q.session_status='active' and q.expired_at<=now() then 'expired' else q.session_status end as status,
        case when q.is_demo then 'Demo' else 'Real' end as source,
        q.expired_at,q.verified_at,q.closed_at,q.failure_reason
      from public.qr_code_session q left join public.customer c on c.customer_id=q.customer_id
      left join public.profiles p on p.id=c.user_id left join public.smart_bin b on b.bin_code=q.bin_code
      where q.created_at>=start_at and q.created_at<end_at
        and (p_after is null or q.qr_session_id::text collate "C">p_after collate "C")
      order by q.qr_session_id::text collate "C" limit 501
    ) t;
  elsif p_kind='reward_transactions' then
    select coalesce(jsonb_agg(to_jsonb(t) order by t._cursor collate "C"),'[]'::jsonb) into result from (
      select r.reward_transaction_id::text as _cursor,r.reward_transaction_id,r.created_at,
        p.display_name as customer,a.customer_id,r.source_type,r.source_id,
        case when d.disposal_id is null then null when d.is_demo then 'Demo' else 'Real' end as disposal_source,
        r.transaction_type,r.points,r.balance_after,r.reverses_transaction_id
      from public.reward_transaction r join public.reward_account a using(reward_account_id)
      left join public.customer c on c.customer_id=a.customer_id left join public.profiles p on p.id=c.user_id
      left join public.disposal_record d on r.source_type='smart_bin_disposal' and d.disposal_id=r.source_id
      where r.created_at>=start_at and r.created_at<end_at
        and (p_after is null or r.reward_transaction_id::text collate "C">p_after collate "C")
      order by r.reward_transaction_id::text collate "C" limit 501
    ) t;
  else
    select coalesce(jsonb_agg(to_jsonb(t) order by t._cursor collate "C"),'[]'::jsonb) into result from (
      select r.redemption_id::text as _cursor,r.redemption_id,r.issued_at,p.display_name as customer,a.customer_id,
        o.title,o.points_cost,o.discount_cents/100.0 as discount_rm,o.minimum_spend_cents/100.0 as minimum_order_rm,
        case when r.redemption_status in ('issued','reserved') and r.expires_at<=now() then 'expired'
          else r.redemption_status end as status,r.expires_at,r.used_at
      from public.reward_redemption r join public.reward_offer o using(offer_id)
      join public.reward_account a using(reward_account_id)
      left join public.customer c on c.customer_id=a.customer_id left join public.profiles p on p.id=c.user_id
      where r.issued_at>=start_at and r.issued_at<end_at
        and (p_after is null or r.redemption_id::text collate "C">p_after collate "C")
      order by r.redemption_id::text collate "C" limit 501
    ) t;
  end if;
  return result;
end $$;

revoke all on function public.admin_smart_bin_report_summary(date,date),
  public.admin_smart_bin_report_rows(text,date,date,text) from public,anon,authenticated,service_role;
grant execute on function public.admin_smart_bin_report_summary(date,date),
  public.admin_smart_bin_report_rows(text,date,date,text) to authenticated;
notify pgrst,'reload schema';
commit;
