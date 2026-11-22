-- Proposed installation: obtain separate owner approval before live execution.
-- Existing bin records/codes, columns and functions remain unchanged.
begin;
set local lock_timeout='10s';
create sequence if not exists smart_bin_private.bin_code_number as bigint no cycle;
revoke all on sequence smart_bin_private.bin_code_number from public,anon,authenticated,service_role;

-- Retained after bin deletion: a lost response must never create a second bin,
-- and automatic allocation must never reuse one of these permanent codes.
create table if not exists smart_bin_private.registration_request (
  request_id uuid primary key,
  actor_id uuid not null,
  bin_code varchar(50) not null unique,
  request_data jsonb not null check(jsonb_typeof(request_data)='object'),
  created_at timestamptz not null default now()
);
alter table smart_bin_private.registration_request enable row level security;
revoke all on smart_bin_private.registration_request from public,anon,authenticated,service_role;

create or replace function public.admin_register_smart_bin(
  p_request_id uuid,p_location_name text,p_address text,p_latitude numeric,p_longitude numeric
) returns text language plpgsql security definer set search_path='' as $$
declare actor uuid; previous smart_bin_private.registration_request; details jsonb;
  number bigint; code text;
begin
  -- The helper locks the active profile and existing management work first.
  actor:=smart_bin_private.admin_actor();
  if public.current_app_role() is distinct from 'admin'::public.app_role then
    raise exception 'An active administrator account is required.' using errcode='42501';
  end if;
  -- Reuses the existing global management lock, including manual/legacy saves.
  if p_request_id is null or nullif(btrim(p_location_name),'') is null
    or length(btrim(p_location_name))>255 or nullif(btrim(p_address),'') is null
    or length(btrim(p_address))>65535 or p_latitude is null or not(p_latitude between -90 and 90)
    or p_longitude is null or not(p_longitude between -180 and 180) then
    raise exception 'Provide a location name, address and valid coordinates.' using errcode='22023';
  end if;
  details:=jsonb_build_object('location_name',btrim(p_location_name),'address',btrim(p_address),
    'latitude',p_latitude,'longitude',p_longitude);
  select * into previous from smart_bin_private.registration_request where request_id=p_request_id;
  if found then
    if previous.actor_id is distinct from actor or previous.request_data is distinct from details then
      raise exception 'This registration request already has different details. Close the form and refresh the bin list.' using errcode='22023';
    end if;
    if not exists(select 1 from public.smart_bin where bin_code=previous.bin_code) then
      raise exception 'This bin was already added and later deleted. Refresh the bin list before adding another bin.' using errcode='55000';
    end if;
    return previous.bin_code;
  end if;
  loop
    number:=nextval('smart_bin_private.bin_code_number'::regclass);
    code:='SB-'||lpad(number::text,greatest(4,length(number::text)),'0');
    exit when not exists(select 1 from public.smart_bin b where b.bin_code=code)
      and not exists(select 1 from smart_bin_private.registration_request r where r.bin_code=code);
  end loop;
  -- Existing validation, location uniqueness, audit and Unavailable status apply.
  perform public.admin_save_smart_bin(code,p_location_name,p_address,p_latitude,p_longitude,false,null);
  insert into smart_bin_private.registration_request(request_id,actor_id,bin_code,request_data)
    values(p_request_id,actor,code,details);
  return code;
end $$;
revoke all on function public.admin_register_smart_bin(uuid,text,text,numeric,numeric)
  from public,anon,authenticated,service_role;
grant execute on function public.admin_register_smart_bin(uuid,text,text,numeric,numeric) to authenticated;
notify pgrst,'reload schema';
commit;
