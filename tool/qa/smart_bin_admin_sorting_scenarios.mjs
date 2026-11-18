import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';

export async function sortingScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector}) {
  const migration=await readFile(new URL('supabase/smart_bin_admin_sorting_20261111.sql',root),'utf8');
  const body=migration.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,'');
  const fingerprint=()=>scalar(`select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,''),'|' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private') and p.proname<>'admin_list_smart_bins_sorted'`);
  const beforeFunctions=await fingerprint(),beforeRows=await q('select * from public.smart_bin order by bin_code');
  await db.exec(migration);
  assert.equal(await fingerprint(),beforeFunctions);
  assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),beforeRows);
  const sorted=(p_sort='code_asc',p_status='all',p_search='',p_offset=0)=>rpc('admin_list_smart_bins_sorted',{p_sort,p_status,p_search,p_offset});
  async function threeBins() {
    for(const [code,name,fill,year,archived] of [['A','Zebra',80,2020,false],['B','alpha',10,2022,false],['C','Bravo',80,2021,true]]) {
      await q(`insert into public.smart_bin(bin_code,location_name,address,latitude,longitude,fill_level,status,last_updated,archived_at)
        values($1,$2,$3,$4,104,$5,$6,$7,case when $8 then now() else null end)`,
        [`SORT-${code}`,name,`SORT fixture ${code}`,4+code.charCodeAt(0)/100,fill,archived?'unavailable':'normal',`${year}-01-01T00:00:00Z`,archived]);
    }
  }
  for(const [sort,expected] of Object.entries({code_asc:['A','B','C'],code_desc:['C','B','A'],name_asc:['B','C','A'],name_desc:['A','C','B'],fill_asc:['B','A','C'],fill_desc:['A','C','B'],updated_desc:['B','C','A'],updated_asc:['A','C','B']})) {
    await test(`server sorts ${sort} across current and archived bins with code tie-breaks`,async()=>{
      await threeBins();await actor(admin);const rows=await sorted(sort,'all','SORT fixture');
      assert.deepEqual(rows.map(r=>r.bin_code),expected.map(c=>`SORT-${c}`));
      assert.ok(rows.every(r=>!('_sort_rank' in r)));
      assert.equal(rows.find(r=>r.bin_code==='SORT-C').can_delete,false);
    });
  }
  await test('sorting preserves search, Archived/status filters and literal wildcard behavior',async()=>{
    await threeBins();await actor(admin);
    assert.deepEqual((await sorted('fill_desc','archived','SORT fixture')).map(r=>r.bin_code),['SORT-C']);
    assert.deepEqual((await sorted('name_asc','normal','SORT fixture')).map(r=>r.bin_code),['SORT-B','SORT-A']);
    assert.equal((await sorted('fill_asc','all','%')).length,0);
  });
  const sorts=['code_asc','code_desc','name_asc','name_desc','fill_asc','fill_desc','updated_desc','updated_asc'];
  for(const sort of sorts) await test(`${sort} sorts the full query before pagination`,async()=>{
    for(let i=0;i<32;i++) await q(`insert into public.smart_bin(bin_code,location_name,address,latitude,longitude,fill_level,status,last_updated,archived_at)
      values($1::text,$2,'Sort pagination fixture '||$1::text,$3,105,$4,'unavailable',$5,case when $6 then now() else null end)`,
      [`PAGE-SORT-${String(i).padStart(2,'0')}`,`Location ${String(31-i).padStart(2,'0')}`,5+i/100,i%3,`2021-01-${String(1+i%5).padStart(2,'0')}T00:00:00Z`,i%2===0]);
    const originals=await q("select * from public.smart_bin where address like 'Sort pagination fixture %'");
    const [field,direction]=sort.split('_');
    const value=r=>field==='code'?r.bin_code:field==='name'?r.location_name.toLowerCase():field==='fill'?Number(r.fill_level):+new Date(r.last_updated);
    originals.sort((a,b)=>{const x=value(a),y=value(b);return (x<y?-1:x>y?1:0)*(direction==='desc'?-1:1)||a.bin_code.localeCompare(b.bin_code);});
    await actor(admin);
    const first=await sorted(sort,'all','Sort pagination fixture'),second=await sorted(sort,'all','Sort pagination fixture',25);
    assert.equal(first.length,26);assert.equal(second.length,7);
    assert.deepEqual(first.slice(0,25).concat(second).map(r=>r.bin_code),originals.map(r=>r.bin_code));
  });
  await test('sorted default matches legacy All list without modifying that API',async()=>{
    await actor(admin);assert.deepEqual(await sorted(),await rpc('admin_list_smart_bins',{}));
  });
  await test('unknown or injected sort expressions and invalid pages are rejected',async()=>{
    await actor(admin);
    for(const sort of [null,'fill_level desc; delete from public.smart_bin','random','']) await rejects(()=>sorted(sort),/valid Smart Bin/);
    await rejects(()=>sorted('code_asc','all','',1),/valid Smart Bin/);
  });
  await test('sorted list remains admin-only and direct reads still hide archived bins',async()=>{
    await threeBins();
    for(const [id,role] of [[customer,'authenticated'],[collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>sorted('fill_desc'),/administrator|permission denied/);
      if(id!==null)assert.equal(await scalar("select count(*) from public.smart_bin where bin_code='SORT-C'"),0);
    }
    await actor();await q("update public.profiles set status='inactive' where id=$1",[admin]);await actor(admin);
    await rejects(()=>sorted(),/administrator/);
  });
  await test('sorting migration is repeatable with no bin or existing-function changes',async()=>{
    await db.exec(body);assert.equal(await fingerprint(),beforeFunctions);
    assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),beforeRows);
  });
  await test('sorting migration stops for an unexpected existing sorting function',async()=>{
    await db.exec(`create or replace function public.admin_list_smart_bins_sorted(p_search text default '',p_status text default 'all',p_offset integer default 0,p_sort text default 'code_asc')
      returns jsonb language sql as $$ select '[]'::jsonb $$;`);
    await rejects(()=>db.exec(body),/Unexpected existing sorted-list/);
  });
  await test('sorting deployment role checks are valid in an enforced read-only transaction',async()=>{
    await db.exec('set transaction read only');
    const result=await db.exec(await readFile(new URL('tool/qa/smart_bin_admin_sorting_roles.sql',root),'utf8'));
    assert.equal(result.at(-1).rows[0].sorting_roles.all_passed,true);
  });
}
