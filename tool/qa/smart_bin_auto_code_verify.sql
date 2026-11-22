-- Read-only installed code and private object/grant checks. Expect every boolean true.
select
  (select md5(regexp_replace(prosrc,'\s+','','g'))='24b17c2a31a28cf862a7c8cb082e86c0' and prosecdef
    and proconfig @> array['search_path=""'] from pg_proc
    where oid=to_regprocedure('public.admin_register_smart_bin(uuid,text,text,numeric,numeric)')) as approved_body,
  has_function_privilege('authenticated','public.admin_register_smart_bin(uuid,text,text,numeric,numeric)','execute') as admin_rpc_grant,
  not has_function_privilege('anon','public.admin_register_smart_bin(uuid,text,text,numeric,numeric)','execute') as anonymous_blocked,
  not has_function_privilege('service_role','public.admin_register_smart_bin(uuid,text,text,numeric,numeric)','execute') as service_role_blocked,
  (select relrowsecurity from pg_class where oid='smart_bin_private.registration_request'::regclass) as receipt_rls,
  (select count(*)=5 from information_schema.columns where table_schema='smart_bin_private' and table_name='registration_request') as five_private_attributes,
  not exists(select 1 from pg_constraint where conrelid='smart_bin_private.registration_request'::regclass and contype='f') as no_new_deletion_restriction,
  not exists(select 1 from unnest(array['anon','authenticated','service_role']) r
    where has_table_privilege(r,'smart_bin_private.registration_request','select,insert,update,delete')
      or has_sequence_privilege(r,'smart_bin_private.bin_code_number','usage,select,update')) as private_access_blocked,
  (select not seqcycle from pg_sequence where seqrelid='smart_bin_private.bin_code_number'::regclass) as counter_never_cycles;
