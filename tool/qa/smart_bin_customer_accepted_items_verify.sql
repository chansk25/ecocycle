-- Read-only definition and access checks; expect every value true.
select
  (select md5(replace(prosrc,E'\r\n',E'\n'))='81fa52a16c200898a3840c0cc1622576' and prosecdef and provolatile='s' and proconfig @> array['search_path=""'] and pronargs=0
    from pg_proc where oid=to_regprocedure('public.get_smart_bin_accepted_items()')) as approved_read_function,
  has_function_privilege('authenticated','public.get_smart_bin_accepted_items()','execute') as authenticated_grant,
  not has_function_privilege('anon','public.get_smart_bin_accepted_items()','execute') as anonymous_blocked,
  not has_function_privilege('service_role','public.get_smart_bin_accepted_items()','execute') as service_role_blocked;
