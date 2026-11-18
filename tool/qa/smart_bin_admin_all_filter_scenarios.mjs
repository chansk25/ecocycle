import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';

export async function allFilterScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin}) {
  const sql=await readFile(new URL('supabase/smart_bin_admin_all_filter_20261111.sql',root),'utf8');
  const body=sql.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,'');
  const unchanged=()=>scalar(`select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,''),'|' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private')
    and p.proname<>'admin_list_smart_bins'`);
  const beforeFunctions=await unchanged(),beforeRows=await q('select * from public.smart_bin order by bin_code');
  await db.exec(sql);
  assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),beforeRows);
  assert.equal(await unchanged(),beforeFunctions);
  const list=(p_status='all',p_search='',p_offset=0)=>rpc('admin_list_smart_bins',{p_status,p_search,p_offset});
  async function archive() {
    const expected=await scalar('select smart_bin_private.bin_edit_snapshot(b) from public.smart_bin b where bin_code=$1',[bin]);
    await actor(admin);await rpc('admin_archive_smart_bin',{p_bin_code:bin,p_expected:expected});
  }
  await test('All includes archived bins, while Archived shows only archived bins',async()=>{
    await archive();
    const all=await list(),archived=await list('archived');
    assert.equal(all.length,beforeRows.length);
    assert.equal(all.find(r=>r.bin_code===bin).can_delete,false);
    assert.notEqual(all.find(r=>r.bin_code===bin).archived_at,null);
    assert.deepEqual(archived.map(r=>r.bin_code),[bin]);
  });
  for(const status of ['normal','almost_full','full','unavailable']) {
    await test(`${status} filters current bins only and never includes archived Unavailable`,async()=>{
      await q('update public.smart_bin set status=$1 where bin_code<>$2',[status,bin]);
      await archive();
      const rows=await list(status);
      assert.ok(rows.length>0);
      assert.ok(rows.every(r=>r.archived_at===null&&r.status===status));
      assert.ok(rows.every(r=>r.bin_code!==bin));
    });
  }
  await test('All searches archived and current bins by code, location and address literally',async()=>{
    await archive();
    for(const term of [bin,'Hall','Address']) assert.ok((await list('all',term)).some(r=>r.bin_code===bin));
    assert.equal((await list('all','%')).length,0);
    assert.equal((await list('all','_')).length,0);
  });
  await test('mixed All pagination is server-filtered and deterministic',async()=>{
    for(let i=0;i<28;i++) await q(`insert into public.smart_bin(bin_code,location_name,address,latitude,longitude,status,archived_at)
      values($1,'All filter fixture',$2,$3,$4,'unavailable',case when $5 then now() else null end)`,
      [`ALL-${String(i).padStart(2,'0')}`,`All fixture ${i}`,3+i/100,103+i/100,i%2===0]);
    await actor(admin);
    const first=await list('all','All filter fixture'),second=await list('all','All filter fixture',25);
    assert.equal(first.length,26);assert.equal(second.length,3);
    assert.deepEqual(first.slice(0,25).concat(second).map(r=>r.bin_code),Array.from({length:28},(_,i)=>`ALL-${String(i).padStart(2,'0')}`));
    assert.ok(first.some(r=>r.archived_at!==null)&&first.some(r=>r.archived_at===null));
  });
  await test('All remains admin-only and does not expose archived bins to customer maps',async()=>{
    await archive();await actor();
    for(const [id,role] of [[customer,'authenticated'],[collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>list(),/administrator|permission denied/);
      if(id!==null) assert.equal(await scalar('select count(*) from public.smart_bin where bin_code=$1',[bin]),0);
    }
    await actor();await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin);await rejects(()=>list(),/administrator/);
  });
  await test('filter update is repeatable and changes no other functions or bin data',async()=>{
    await db.exec(body);assert.equal(await unchanged(),beforeFunctions);
    assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),beforeRows);
  });
  await test('filter update refuses an unexpected list implementation',async()=>{
    await db.exec(`create or replace function public.admin_list_smart_bins(p_search text default '',p_status text default 'all',p_offset integer default 0)
      returns jsonb language sql as $$ select '[]'::jsonb $$;`);
    await rejects(()=>db.exec(body),/Unexpected Smart Bin list/);
  });
}
