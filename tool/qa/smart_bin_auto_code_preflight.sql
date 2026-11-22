-- Read only. Dependencies/names and a separately noted existing deletion guard.
select
  to_regclass('public.smart_bin') is not null as bins_present,
  to_regprocedure('public.admin_save_smart_bin(text,text,text,numeric,numeric,boolean,jsonb)') is not null as existing_save_present,
  to_regprocedure('public.current_app_role()') is not null as role_guard_present,
  (select position('pg_advisory_xact_lock' in prosrc)>0 from pg_proc where oid=to_regprocedure('smart_bin_private.admin_actor()')) as management_lock_present,
  to_regprocedure('public.admin_register_smart_bin(uuid,text,text,numeric,numeric)') is null as new_rpc_name_unused,
  to_regclass('smart_bin_private.registration_request') is null as receipt_name_unused,
  to_regclass('smart_bin_private.bin_code_number') is null as sequence_name_unused,
  (select md5(regexp_replace(prosrc,'\s+','','g'))='87fab4b601400f88237188541d5ca059' from pg_proc
    where oid=to_regprocedure('public.admin_delete_smart_bin(text,jsonb)')) as original_delete_guard,
  (select coalesce(jsonb_agg(conrelid::regclass::text),'[]'::jsonb) from pg_constraint
    where contype='f' and confrelid='public.smart_bin'::regclass and confdeltype not in ('a','r')) as cascading_bin_references;
