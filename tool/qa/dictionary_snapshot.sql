-- Read-only schema metadata. No account, order, payment, secret or GPS rows.
select jsonb_build_object(
  'tables', coalesce((select jsonb_agg(jsonb_build_object(
    'schema',n.nspname,'name',c.relname,'rls',c.relrowsecurity,
    'comment',obj_description(c.oid,'pg_class'),
    'columns',(select jsonb_agg(jsonb_build_object(
      'name',a.attname,'ordinal',a.attnum,'type',format_type(a.atttypid,a.atttypmod),
      'nullable',not a.attnotnull,'default',pg_get_expr(d.adbin,d.adrelid),
      'identity',a.attidentity,'generated',a.attgenerated,
      'comment',col_description(a.attrelid,a.attnum)
    ) order by a.attnum) from pg_attribute a left join pg_attrdef d on d.adrelid=a.attrelid and d.adnum=a.attnum
      where a.attrelid=c.oid and a.attnum>0 and not a.attisdropped),
    'constraints',coalesce((select jsonb_agg(jsonb_build_object(
      'name',k.conname,'kind',k.contype,'definition',pg_get_constraintdef(k.oid,true),
      'columns',(select jsonb_agg(a.attname order by u.ord) from unnest(k.conkey) with ordinality u(num,ord) join pg_attribute a on a.attrelid=k.conrelid and a.attnum=u.num),
      'target_schema',fn.nspname,'target_table',fc.relname,
      'target_columns',(select jsonb_agg(a.attname order by u.ord) from unnest(k.confkey) with ordinality u(num,ord) join pg_attribute a on a.attrelid=k.confrelid and a.attnum=u.num)
    ) order by k.conname) from pg_constraint k left join pg_class fc on fc.oid=k.confrelid left join pg_namespace fn on fn.oid=fc.relnamespace where k.conrelid=c.oid),'[]'::jsonb),
    'indexes',coalesce((select jsonb_agg(jsonb_build_object('name',ic.relname,'unique',i.indisunique,'definition',pg_get_indexdef(i.indexrelid))) from pg_index i join pg_class ic on ic.oid=i.indexrelid where i.indrelid=c.oid),'[]'::jsonb)
  ) order by n.nspname,c.relname) from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where c.relkind in ('r','p') and (n.nspname in ('public','private') or n.nspname='auth' and c.relname='users')),'[]'::jsonb),
  'enums',coalesce((select jsonb_agg(e) from (select n.nspname as schema,t.typname as name,jsonb_agg(e.enumlabel order by e.enumsortorder) as values from pg_type t join pg_namespace n on n.oid=t.typnamespace join pg_enum e on e.enumtypid=t.oid where n.nspname in ('public','private') group by n.nspname,t.typname) e),'[]'::jsonb),
  'policies',coalesce((select jsonb_agg(to_jsonb(p)) from pg_policies p where schemaname in ('public','private')),'[]'::jsonb),
  'functions',coalesce((select jsonb_agg(jsonb_build_object('schema',n.nspname,'name',p.proname,'arguments',pg_get_function_arguments(p.oid),'returns',pg_get_function_result(p.oid),'security_definer',p.prosecdef) order by n.nspname,p.proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private') and p.prokind='f'),'[]'::jsonb)
) as dictionary_snapshot;
