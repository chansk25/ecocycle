-- Read-only inspection of the live test-bin assignment options contract.
select jsonb_build_object(
 'normal_options',(select prosrc from pg_proc where oid=to_regprocedure('public.bin_clearance_options(uuid,date)')),
 'anytime_options',(select jsonb_build_object('arguments',pg_get_function_arguments(oid),'body',prosrc) from pg_proc where pronamespace='public'::regnamespace and proname='bin_clearance_anytime_options'),
 'enabled_anytime_bins',(select coalesce(jsonb_agg(bin_code),'[]') from smart_bin_private.clearance_anytime_bin where enabled)
) as options;
