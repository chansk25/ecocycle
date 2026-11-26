-- Add the linked voucher title to authorised reward history reads.
begin;
set local lock_timeout='8s';
set local statement_timeout='30s';

do $$ begin
  if (select md5(replace(prosrc,E'\r\n',E'\n')) from pg_proc
      where oid=to_regprocedure('public.get_reward_history(uuid,timestamptz,uuid,text,text,timestamptz,timestamptz,integer)'))
      is distinct from '6495b2405c4cae5167c648985881ac76' then
    raise exception 'Unexpected reward history function. Review before installing.';
  end if;
end $$;

create or replace function public.get_reward_history(
  p_account_id uuid,p_before_at timestamptz default null,p_before_id uuid default null,
  p_source text default null,p_type text default null,p_from timestamptz default null,p_to timestamptz default null,p_limit integer default 20
) returns jsonb language plpgsql security definer set search_path='' as $$
declare customer uuid; result jsonb; admin_actor boolean;
begin
  if p_limit is null or p_limit not between 1 and 50 or ((p_before_at is null)<>(p_before_id is null))
    or (p_from is not null and p_to is not null and p_from>=p_to) then raise exception 'Invalid history page.'; end if;
  select customer_id into customer from public.reward_account where reward_account_id=p_account_id;
  if customer is null or not reward_private.can_read(customer) then raise exception 'Reward account access denied.'; end if;
  admin_actor:=public.current_app_role()='admin';
  select coalesce(jsonb_agg(
    (case when admin_actor then to_jsonb(t) else to_jsonb(t)-'actor_user_id'-'reason'-'calculation_breakdown' end)
    || (case when voucher.title is null then '{}'::jsonb else jsonb_build_object('voucher_title',voucher.title) end)
    order by t.created_at desc,t.reward_transaction_id desc),'[]'::jsonb) into result from (
    select * from public.reward_transaction where reward_account_id=p_account_id
      and (p_before_at is null or (created_at,reward_transaction_id)<(p_before_at,p_before_id))
      and (p_source is null or source_type=p_source) and (p_type is null or transaction_type=p_type)
      and (p_from is null or created_at>=p_from) and (p_to is null or created_at<p_to)
      order by created_at desc,reward_transaction_id desc limit p_limit+1) t
    left join lateral (
      select o.title from public.reward_redemption r join public.reward_offer o using(offer_id)
      where t.source_type='reward_redemption' and r.redemption_id=t.source_id
        and r.reward_account_id=t.reward_account_id
        and r.reward_transaction_id=coalesce(t.reverses_transaction_id,t.reward_transaction_id)
    ) voucher on true;
  return jsonb_build_object('rows',result);
end $$;

notify pgrst,'reload schema';
commit;
