import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function autoCodeScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin}) {
  const migration=await readFile(new URL('supabase/smart_bin_auto_code_20261121.sql',root),'utf8');
  const body=migration.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,'');
  const before=await q('select * from public.smart_bin order by bin_code');
  const functions=await q("select oid,prosrc from pg_proc where pronamespace in ('public'::regnamespace,'smart_bin_private'::regnamespace) order by oid");
  await db.exec(migration);await db.exec(migration);
  const verified=(await q(await readFile(new URL('tool/qa/smart_bin_auto_code_verify.sql',root),'utf8')))[0];
  for(const [key,value] of Object.entries(verified)) assert.equal(value,true,key);
  assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),before);
  for(const f of functions) assert.equal(await scalar('select prosrc from pg_proc where oid=$1',[f.oid]),f.prosrc);
  const make=(changes={})=>({p_request_id:randomUUID(),p_location_name:'Auto hall',p_address:'Auto address',p_latitude:3.1,p_longitude:103.1,...changes});
  const register=args=>rpc('admin_register_smart_bin',args);
  const reset=()=>scalar("select setval('smart_bin_private.bin_code_number',1,false)");
  const request=async(code)=>({p_bin_code:code,p_expected:await scalar('select smart_bin_private.bin_edit_snapshot(b) from public.smart_bin b where bin_code=$1',[code])});
  await test('automatic code install preserves every bin and all pre-existing function bodies',async()=>{
    assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),before);
    assert.equal(await scalar('select count(*)::int from smart_bin_private.registration_request'),0);
  });
  await test('automatic code registration is active-admin only and private allocation is inaccessible',async()=>{
    for(const id of [null,customer,collector]) {
      await actor(id);await rejects(()=>register(make()),/permission denied|administrator/i);
    }
    await actor();await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin);await rejects(()=>register(make()),/administrator/i);
    for(const role of ['anon','authenticated','service_role']) {
      await actor();assert.equal(await scalar("select has_table_privilege($1,'smart_bin_private.registration_request','select,insert,update,delete')",[role]),false);
      assert.equal(await scalar("select has_sequence_privilege($1,'smart_bin_private.bin_code_number','usage,select,update')",[role]),false);
    }
  });
  await test('registration assigns SB-0001 as Unavailable and emits exactly one existing audit event',async()=>{
    await reset();const args=make();await actor(admin);const code=await register(args);assert.equal(code,'SB-0001');
    await actor();const row=(await q('select * from public.smart_bin where bin_code=$1',[code]))[0];
    assert.equal(row.status,'unavailable');assert.equal(Number(row.fill_level),0);assert.equal(row.location_name,'Auto hall');
    assert.equal(await scalar("select count(*)::int from public.audit_log where action='smart_bin.registered' and target_id=$1",[code]),1);
    assert.equal(await scalar('select actor_id::text from smart_bin_private.registration_request where request_id=$1',[args.p_request_id]),admin);
  });
  await test('lost-response retry returns the same code without another bin, counter increment or audit entry',async()=>{
    await reset();const args=make();await actor(admin);const code=await register(args);
    assert.equal(await register({...args,p_location_name:' Auto hall ',p_latitude:'3.1000'}),code);
    await actor();assert.equal(await scalar('select count(*)::int from smart_bin_private.registration_request'),1);
    assert.equal(await scalar("select last_value::int from smart_bin_private.bin_code_number"),1);
    assert.equal(await scalar("select count(*)::int from public.audit_log where action='smart_bin.registered' and target_id=$1",[code]),1);
  });
  await test('registration request cannot be replayed with different details or by another admin',async()=>{
    await reset();const args=make();await actor(admin);await register(args);
    await rejects(()=>register({...args,p_address:'Changed address'}),/different details/);
    await actor();const second=randomUUID();await q('insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())',[second,`${second}@example.invalid`]);
    await q("update public.profiles set role='admin' where id=$1",[second]);
    await actor(second);await rejects(()=>register(args),/different details/);
  });
  await test('invalid registration values reject without consuming a code or storing a retry record',async()=>{
    await reset();await actor(admin);
    for(const change of [{p_request_id:null},{p_location_name:' '},{p_address:' '},{p_latitude:91},{p_longitude:181},{p_latitude:'NaN'}]) {
      await rejects(()=>register(make(change)),/Provide/);
    }
    await actor();assert.equal(await scalar('select count(*)::int from smart_bin_private.registration_request'),0);
    assert.equal(await scalar('select is_called from smart_bin_private.bin_code_number'),false);
  });
  await test('new codes skip existing archived codes and deletion never lets automatic registration reuse a code',async()=>{
    await reset();await actor(admin);
    await rpc('admin_save_smart_bin',{p_bin_code:'SB-0001',p_location_name:'Legacy',p_address:'Legacy address',p_latitude:4,p_longitude:104,p_accepting_disposals:false});
    await actor();const archive=await request('SB-0001');await actor(admin);await rpc('admin_archive_smart_bin',archive);
    const args=make(),code=await register(args);assert.equal(code,'SB-0002');
    // Privileged fixture removal isolates receipt retention. The pre-existing
    // Delete RPC currently rejects the notification checkpoint's cascade FK;
    // this unrelated guard is intentionally not changed by the new migration.
    await actor();await q('delete from public.smart_bin where bin_code=$1',[code]);await actor(admin);
    await rejects(()=>register(args),/already added and later deleted/);
    await actor();await reset();await actor(admin);
    assert.equal(await register(make()),'SB-0003');
  });
  await test('automatic code padding grows beyond four digits without truncation',async()=>{
    await scalar("select setval('smart_bin_private.bin_code_number',9999,false)");await actor(admin);
    assert.equal(await register(make()),'SB-9999');
    assert.equal(await register(make({p_address:'Auto-code second padding fixture',p_latitude:3.2})),'SB-10000');
  });
  await test('location uniqueness failure rolls back its new bin and registration receipt',async()=>{
    await reset();const args=make();await actor(admin);await register(args);
    await rejects(()=>register({...args,p_request_id:randomUUID()}),/duplicate|unique/i);
    await actor();assert.equal(await scalar('select count(*)::int from smart_bin_private.registration_request'),1);
    assert.equal(await scalar("select count(*)::int from public.smart_bin where bin_code like 'SB-%' and location_name='Auto hall'"),1);
  });
  await test('receipt insertion failure atomically rolls back the new bin and its audit',async()=>{
    await reset();await db.exec(`create function pg_temp.reject_receipt() returns trigger language plpgsql as $$begin raise exception 'Receipt fixture rejected'; end$$;
      create trigger reject_receipt before insert on smart_bin_private.registration_request for each row execute function pg_temp.reject_receipt();`);
    await actor(admin);await rejects(()=>register(make()),/Receipt fixture rejected/);
    await actor();assert.equal(await scalar("select count(*)::int from public.smart_bin where bin_code='SB-0001'"),0);
    assert.equal(await scalar("select count(*)::int from public.audit_log where target_id='SB-0001'"),0);
  });
  await test('reinstall keeps the next code and retained idempotency mapping',async()=>{
    await reset();const args=make();await actor(admin);await register(args);await actor();await db.exec(body);
    await actor(admin);assert.equal(await register(args),'SB-0001');
    assert.equal(await register(make({p_address:'Next address',p_latitude:3.3})),'SB-0002');
    await actor();assert.equal(await scalar("select has_function_privilege('service_role','public.admin_register_smart_bin(uuid,text,text,numeric,numeric)','execute')"),false);
  });
}
