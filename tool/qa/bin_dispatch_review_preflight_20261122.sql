-- Read-only feature availability and verification policy inspection.
select
 to_regclass('public.bin_clearance') is not null as clearance_table_present,
 to_regprocedure('public.bin_clearance_list(text)') is not null as list_rpc_present,
 to_regprocedure('public.bin_clearance_options(uuid,date)') is not null as shift_options_present,
 to_regprocedure('public.dispatch_bin_clearance(uuid,integer,uuid)') is not null as assignment_rpc_present,
 to_regprocedure('public.advance_bin_clearance(uuid,integer,text,text)') is not null as collector_steps_present,
 exists(select 1 from pg_trigger where tgrelid='public.smart_bin'::regclass and tgname='queue_bin_clearance' and tgenabled='O') as queue_trigger_present,
 exists(select 1 from storage.buckets where id='bin-clearance-proof' and not public) as private_photo_bucket_present,
 (select prosrc from pg_proc where oid=to_regprocedure('private.bin_clearance_fill()')) as queue_policy,
 (select prosrc from pg_proc where oid=to_regprocedure('private.verify_bin_clearance()')) as completion_policy;
