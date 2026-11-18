-- Admin catalogue editing and soft deletion. Apply only after owner approval.
-- Installation changes no offers, entitlements, balances or checkout functions.
begin;
do $$
begin
  if to_regprocedure('public.admin_create_reward_offer(jsonb)') is null
    or to_regprocedure('public.admin_publish_reward_offer(uuid,boolean)') is null
    or to_regprocedure('reward_private.guard_offer()') is null
    or not exists(select 1 from pg_proc where oid='public.admin_create_reward_offer(jsonb)'::regprocedure and md5(replace(prosrc,E'\r\n',E'\n'))='05e04ed3855d4ba318ee883b97c948c0')
    or not exists(select 1 from pg_proc where oid='public.admin_publish_reward_offer(uuid,boolean)'::regprocedure and md5(replace(prosrc,E'\r\n',E'\n'))='e912d9c745c261cf161bf2805d39d300')
    or not exists(select 1 from pg_proc where oid='reward_private.guard_offer()'::regprocedure and md5(replace(prosrc,E'\r\n',E'\n'))='a322526e053b124e3125a68410ff4f7d')
    or not exists(select 1 from pg_proc where oid='public.get_reward_catalogue(uuid)'::regprocedure and md5(replace(prosrc,E'\r\n',E'\n'))='afc78cca1d2093557a61feee0e05165e')
    or exists(select 1 from information_schema.columns where table_schema='public' and table_name='reward_offer' and column_name='deleted_at') then
    raise exception 'Unexpected voucher schema. Review before applying admin actions.';
  end if;
end $$;

alter table public.reward_offer add column deleted_at timestamptz;
alter table public.reward_offer add constraint reward_offer_deleted_inactive
  check(deleted_at is null or (not is_active and isfinite(deleted_at)));

create or replace function reward_private.guard_offer()
returns trigger language plpgsql set search_path='' as $$
begin
  if tg_op='DELETE' then raise exception 'Voucher versions are retained.'; end if;
  if old.deleted_at is not null then raise exception 'Deleted vouchers cannot be changed.'; end if;
  if (to_jsonb(new)-array['is_active','redeemed_count','deleted_at'])<>(to_jsonb(old)-array['is_active','redeemed_count','deleted_at']) then
    raise exception 'Create a new voucher version.'; end if;
  if new.is_active and exists(select 1 from public.reward_offer o where o.offer_key=new.offer_key
    and (o.deleted_at is not null or o.version>new.version)) then
    raise exception 'This voucher changed or was deleted. Refresh the catalogue.' using errcode='40001'; end if;
  return new;
end $$;

create function reward_private.checked_admin_offer(p_offer_id uuid,p_expected jsonb)
returns public.reward_offer language plpgsql security definer set search_path='' as $$
declare original public.reward_offer%rowtype; expected public.reward_offer%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.' using errcode='42501'; end if;
  -- Same ordering as redemption; serialize edits, publication, deletion and stock.
  perform pg_advisory_xact_lock(735031);
  perform pg_advisory_xact_lock(735033);
  select * into original from public.reward_offer where offer_id=p_offer_id for update;
  if original.offer_id is null then raise exception 'Voucher not found.' using errcode='22023'; end if;
  if original.deleted_at is not null or exists(select 1 from public.reward_offer o where o.offer_key=original.offer_key and o.version>original.version) then
    raise exception 'This voucher changed or was deleted. Refresh the catalogue.' using errcode='40001'; end if;
  if p_expected is null or jsonb_typeof(p_expected)<>'object' then raise exception 'Refresh this voucher before continuing.' using errcode='40001'; end if;
  expected:=jsonb_populate_record(null::public.reward_offer,p_expected);
  if to_jsonb(expected) is distinct from to_jsonb(original)
    or p_expected-array(select jsonb_object_keys(to_jsonb(original)))<> '{}'::jsonb then
    raise exception 'This voucher changed. Refresh the catalogue.' using errcode='40001'; end if;
  return original;
end $$;

create function public.admin_save_reward_offer(p_offer jsonb,p_offer_id uuid default null,p_expected jsonb default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare original public.reward_offer%rowtype; offer public.reward_offer%rowtype; id uuid; field text; count_so_far integer:=0;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.' using errcode='42501'; end if;
  if p_offer is null or jsonb_typeof(p_offer)<>'object'
    or p_offer-array['offer_key','title','points_cost','discount_cents','minimum_spend_cents','validity_days','stock_limit','terms']<>'{}'::jsonb then
    raise exception 'Invalid voucher fields.' using errcode='22023'; end if;
  foreach field in array array['offer_key','title','terms'] loop
    if jsonb_typeof(p_offer->field) is distinct from 'string' then raise exception 'Enter the voucher details.' using errcode='22023'; end if;
  end loop;
  foreach field in array array['points_cost','discount_cents','minimum_spend_cents','validity_days','stock_limit'] loop
    if field='stock_limit' and (not p_offer ? field or p_offer->field='null'::jsonb) then continue; end if;
    if jsonb_typeof(p_offer->field) is distinct from 'number' then raise exception 'Enter valid whole numbers.' using errcode='22023'; end if;
    if (p_offer->>field)::numeric<0 or (p_offer->>field)::numeric>2147483647
      or trunc((p_offer->>field)::numeric)<>(p_offer->>field)::numeric then raise exception 'Enter valid whole numbers.' using errcode='22023'; end if;
  end loop;
  perform pg_advisory_xact_lock(735031);
  perform pg_advisory_xact_lock(735033);
  offer:=jsonb_populate_record(null::public.reward_offer,p_offer);
  offer.offer_key:=trim(offer.offer_key); offer.title:=trim(offer.title); offer.terms:=trim(offer.terms);
  if p_offer_id is null then
    if p_expected is not null then raise exception 'Invalid new voucher request.' using errcode='22023'; end if;
    if exists(select 1 from public.reward_offer o where o.offer_key=offer.offer_key) then
      raise exception 'This offer key already exists. Edit the existing voucher or use a new key.' using errcode='22023'; end if;
  else
    original:=reward_private.checked_admin_offer(p_offer_id,p_expected);
    if offer.offer_key is distinct from original.offer_key then raise exception 'The offer key cannot be changed.' using errcode='22023'; end if;
    count_so_far:=original.redeemed_count;
    if (offer.title,offer.points_cost,offer.discount_cents,offer.minimum_spend_cents,offer.validity_days,offer.stock_limit,offer.terms)
      is not distinct from (original.title,original.points_cost,original.discount_cents,original.minimum_spend_cents,original.validity_days,original.stock_limit,original.terms) then
      return original.offer_id;
    end if;
  end if;
  if offer.stock_limit is not null and offer.stock_limit<count_so_far then raise exception 'Stock limit cannot be lower than vouchers already redeemed.' using errcode='22023'; end if;
  -- Retain old versions for owned vouchers; keep cumulative stock on the new version.
  update public.reward_offer set is_active=false where offer_key=offer.offer_key and is_active;
  insert into public.reward_offer(offer_key,version,title,reward_kind,points_cost,discount_cents,minimum_spend_cents,
    validity_days,stock_limit,redeemed_count,is_active,available_from,available_to,terms,created_by)
  values(offer.offer_key,(select coalesce(max(o.version),0)+1 from public.reward_offer o where o.offer_key=offer.offer_key),offer.title,
    'marketplace_discount',offer.points_cost,offer.discount_cents,offer.minimum_spend_cents,offer.validity_days,offer.stock_limit,
    count_so_far,coalesce(original.is_active,false),coalesce(original.available_from,now()),original.available_to,offer.terms,auth.uid()) returning offer_id into id;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary,details)
    values(auth.uid(),'admin',case when p_offer_id is null then 'reward.offer_created' else 'reward.offer_edited' end,
      'reward_offer',id::text,case when p_offer_id is null then 'Created inactive voucher offer' else 'Edited voucher; existing entitlements preserved' end,
      jsonb_build_object('previous_offer_id',p_offer_id,'offer_id',id));
  return id;
end $$;

create or replace function public.admin_create_reward_offer(p_offer jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare o public.reward_offer%rowtype; id uuid;
begin
 if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.'; end if;
 perform pg_advisory_xact_lock(735031);
 perform pg_advisory_xact_lock(735033);
 o:=jsonb_populate_record(null::public.reward_offer,p_offer);
 o.offer_key:=trim(o.offer_key);
 if exists(select 1 from public.reward_offer existing where existing.offer_key=trim(o.offer_key)) then
   raise exception 'This offer key already exists. Edit the existing voucher or use a new key.' using errcode='22023'; end if;
 insert into public.reward_offer(offer_key,version,title,reward_kind,points_cost,discount_cents,minimum_spend_cents,
   validity_days,stock_limit,available_from,available_to,terms,created_by)
 values(o.offer_key,(select coalesce(max(version),0)+1 from public.reward_offer where offer_key=o.offer_key),o.title,
   'marketplace_discount',o.points_cost,o.discount_cents,o.minimum_spend_cents,o.validity_days,o.stock_limit,
   coalesce(o.available_from,now()),o.available_to,o.terms,auth.uid()) returning offer_id into id;
 insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary)
   values(auth.uid(),'admin','reward.offer_created','reward_offer',id::text,'Created inactive voucher offer');
 return id;
end $$;

create function public.admin_change_reward_offer_state(p_offer_id uuid,p_active boolean,p_expected jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare original public.reward_offer%rowtype;
begin
  original:=reward_private.checked_admin_offer(p_offer_id,p_expected);
  if p_active is null then raise exception 'Choose publication state.' using errcode='22023'; end if;
  if original.is_active=p_active then return; end if;
  update public.reward_offer set is_active=false where offer_key=original.offer_key and is_active;
  update public.reward_offer set is_active=p_active where offer_id=p_offer_id;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary)
    values(auth.uid(),'admin','reward.offer_published','reward_offer',p_offer_id::text,'Changed voucher publication');
end $$;

create or replace function public.admin_publish_reward_offer(p_offer_id uuid,p_active boolean)
returns void language plpgsql security definer set search_path='' as $$
declare original public.reward_offer%rowtype;
begin
  if public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Administrator required.' using errcode='42501'; end if;
  perform pg_advisory_xact_lock(735031); perform pg_advisory_xact_lock(735033);
  select * into original from public.reward_offer where offer_id=p_offer_id for update;
  perform public.admin_change_reward_offer_state(p_offer_id,p_active,to_jsonb(original));
end $$;

create function public.admin_delete_reward_offer(p_offer_id uuid,p_expected jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare original public.reward_offer%rowtype;
begin
  original:=reward_private.checked_admin_offer(p_offer_id,p_expected);
  update public.reward_offer set is_active=false where offer_key=original.offer_key and is_active;
  update public.reward_offer set deleted_at=now() where offer_id=p_offer_id;
  insert into public.audit_log(actor_id,actor_role,action,target_type,target_id,summary)
    values(auth.uid(),'admin','reward.offer_deleted','reward_offer',p_offer_id::text,'Removed voucher from catalogue; existing entitlements preserved');
end $$;

create or replace function public.get_reward_catalogue(p_after uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
  if not exists(select 1 from public.customer c where c.user_id=auth.uid() and reward_private.eligible(c.customer_id))
    and public.current_app_role() is distinct from 'admin'::public.app_role then raise exception 'Active customer required.'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(t) order by t.offer_id),'[]') from (select * from public.reward_offer o
    where o.deleted_at is null and not exists(select 1 from public.reward_offer newer where newer.offer_key=o.offer_key and newer.version>o.version)
      and (public.current_app_role()='admin' or (o.is_active and o.available_from<=now() and (o.available_to is null or o.available_to>now())))
      and (p_after is null or o.offer_id>p_after) order by o.offer_id limit 21) t);
end $$;

revoke all on function reward_private.checked_admin_offer(uuid,jsonb) from public,anon,authenticated,service_role;
revoke all on function public.admin_save_reward_offer(jsonb,uuid,jsonb),public.admin_change_reward_offer_state(uuid,boolean,jsonb),
  public.admin_delete_reward_offer(uuid,jsonb),public.admin_create_reward_offer(jsonb),public.admin_publish_reward_offer(uuid,boolean),
  public.get_reward_catalogue(uuid) from public,anon,authenticated,service_role;
grant execute on function public.admin_save_reward_offer(jsonb,uuid,jsonb),public.admin_change_reward_offer_state(uuid,boolean,jsonb),
  public.admin_delete_reward_offer(uuid,jsonb),public.admin_create_reward_offer(jsonb),public.admin_publish_reward_offer(uuid,boolean),
  public.get_reward_catalogue(uuid) to authenticated;
commit;
