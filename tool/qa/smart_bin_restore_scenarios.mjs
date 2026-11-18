import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';

export async function restoreScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin,editBin,binSnapshot}) {
  const migration=await readFile(new URL('supabase/smart_bin_restore_20261111.sql',root),'utf8');
  const body=migration.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,'');
  const untouchedFunctions=()=>scalar(`select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,''),'|' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private')
    and p.proname not in ('preserve_archived_bin','admin_restore_smart_bin')`);
  const functionsBefore=await untouchedFunctions(),binsBefore=await q('select * from public.smart_bin order by bin_code');
  await db.exec(migration);
  assert.equal(await untouchedFunctions(),functionsBefore);
  assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),binsBefore);
  const restoreRequest=()=>scalar(`select jsonb_build_object('p_bin_code',b.bin_code,'p_expected',smart_bin_private.bin_edit_snapshot(b),'p_archived_at',b.archived_at)
    from public.smart_bin b where b.bin_code=$1`,[bin]);
  const archive=async()=>{
    await actor();const expected=await binSnapshot();await actor(admin);
    await rpc('admin_archive_smart_bin',{p_bin_code:bin,p_expected:expected});
    await actor();return restoreRequest();
  };
  const history=()=>q(`select jsonb_build_object(
    'sessions',(select jsonb_agg(to_jsonb(s) order by qr_session_id) from public.qr_code_session s),
    'disposals',(select jsonb_agg(to_jsonb(d) order by disposal_id) from public.disposal_record d),
    'devices',(select jsonb_agg(to_jsonb(d) order by device_id) from smart_bin_private.device d),
    'points',(select jsonb_agg(jsonb_build_array(id,reward_points) order by id) from public.profiles)) as snapshot`);

  await test('restore migration is repeatable without changing bin/device data or other functions',async()=>{
    const before=await history();await db.exec(body);
    assert.deepEqual(await history(),before);assert.equal(await untouchedFunctions(),functionsBefore);
    assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),binsBefore);
  });
  await test('restore preserves history and revoked credentials and returns bin as Unavailable',async()=>{
    const req=await archive(),before=(await q('select * from public.smart_bin where bin_code=$1',[bin]))[0],past=await history();
    await actor(admin);assert.equal(await rpc('admin_restore_smart_bin',req),bin);
    const after=(await q('select * from public.smart_bin where bin_code=$1',[bin]))[0];
    assert.deepEqual(after,{...before,archived_at:null});assert.equal(after.status,'unavailable');
    await actor();assert.deepEqual(await history(),past);
    assert.equal(await scalar("select count(*) from public.audit_log where action='smart_bin.restored' and target_id=$1",[bin]),1);
    await actor(customer);assert.equal(await scalar('select status from public.smart_bin where bin_code=$1',[bin]),'unavailable');
    await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin}),/unavailable/i);
    await actor(admin);const listed=await rpc('admin_list_smart_bins',{});
    assert.equal(listed.find(b=>b.bin_code===bin).archived_at,null);
    assert.equal(listed.find(b=>b.bin_code===bin).can_delete,false);
  });
  await test('restored bins require a new connected ESP32 before enabling',async()=>{
    const req=await archive();await actor(admin);await rpc('admin_restore_smart_bin',req);
    await actor();const expected=await binSnapshot();await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/Connect the ESP32/);
    await actor(null,'service_role');const device=await rpc('provision_smart_bin_device',{p_bin_code:bin,p_label:'Disposable restored bin test'});
    assert.equal((await rpc('smart_bin_device_telemetry',{p_device_id:device.device_id,p_device_secret:device.device_secret,p_sequence:0,p_fill_level:35,p_sampled_at:new Date().toISOString()})).ok,true);
    await actor();const fresh=await binSnapshot();await actor(admin);
    await rpc('admin_save_smart_bin',editBin(fresh));
    assert.equal(await scalar('select status from public.smart_bin where bin_code=$1',[bin]),'normal');
  });
  await test('replayed restore reports already current without another audit',async()=>{
    const req=await archive();await actor(admin);await rpc('admin_restore_smart_bin',req);
    await rejects(()=>rpc('admin_restore_smart_bin',req),/already current/);
    assert.equal(await scalar("select count(*) from public.audit_log where action='smart_bin.restored' and target_id=$1",[bin]),1);
  });
  await test('a confirmation from an earlier archive cycle cannot restore a later archive',async()=>{
    const old=await archive();await actor(admin);await rpc('admin_restore_smart_bin',old);
    const latest=await archive();assert.notEqual(latest.p_archived_at,old.p_archived_at);
    await actor(admin);await rejects(()=>rpc('admin_restore_smart_bin',old),/changed/);
    assert.equal(await rpc('admin_restore_smart_bin',latest),bin);
  });
  for(const bad of ['missing archive timestamp','wrong snapshot','missing bin']) {
    await test(`restore rejects ${bad}`,async()=>{
      const req=await archive();
      if(bad==='missing archive timestamp')req.p_archived_at=null;
      if(bad==='wrong snapshot')req.p_expected={...req.p_expected,address:'Different'};
      if(bad==='missing bin')req.p_bin_code='NO-SUCH-BIN';
      await actor(admin);await rejects(()=>rpc('admin_restore_smart_bin',req),/Select an archived|changed|no longer exists/);
    });
  }
  await test('restore rolls back completely if audit recording fails',async()=>{
    const req=await archive(),before=await q('select * from public.smart_bin order by bin_code'),past=await history();
    await db.exec(`create function public.qa_fail_restore_audit() returns trigger language plpgsql as $$ begin raise exception 'QA audit unavailable';end $$;
      create trigger qa_fail_restore_audit before insert on public.audit_log for each row execute function public.qa_fail_restore_audit();`);
    await actor(admin);await rejects(()=>rpc('admin_restore_smart_bin',req),/QA audit unavailable/);
    await actor();assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),before);assert.deepEqual(await history(),past);
  });
  await test('restore refuses unexpected trigger changes to fill/timestamps',async()=>{
    const req=await archive();
    await db.exec(`create function public.qa_restore_touch() returns trigger language plpgsql as $$ begin new.last_updated=clock_timestamp();return new;end $$;
      create trigger zz_qa_restore_touch before update on public.smart_bin for each row execute function public.qa_restore_touch();`);
    await actor(admin);await rejects(()=>rpc('admin_restore_smart_bin',req),/Unexpected bin changes/);
    assert.notEqual(await scalar('select archived_at from public.smart_bin where bin_code=$1',[bin]),null);
  });
  await test('restore and direct archive-field updates remain admin-only',async()=>{
    const req=await archive();
    for(const [id,role] of [[customer,'authenticated'],[collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>rpc('admin_restore_smart_bin',req),/administrator|permission denied/);
      if(role==='authenticated') await rejects(()=>q('update public.smart_bin set archived_at=null where bin_code=$1',[bin]),/permission denied/);
    }
    await actor();await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin);await rejects(()=>rpc('admin_restore_smart_bin',req),/administrator/);
  });
  await test('archived bins still reject editing and manual enabling after restore support',async()=>{
    await archive();const expected=await binSnapshot();await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected,{p_location_name:'Changed',p_accepting_disposals:false})),/Restore it before/);
    await rejects(()=>q('update public.smart_bin set archived_at=null,status=\'normal\' where bin_code=$1',[bin]),/permission denied/);
  });
  await test('restore guard cannot be used by non-admin through direct privileged updates',async()=>{
    await archive();await actor();
    await rejects(()=>q('update public.smart_bin set archived_at=null where bin_code=$1',[bin]),/Restore it before/);
  });
  await test('migration stops for an unexpected archive guard instead of overwriting it',async()=>{
    await db.exec(`create or replace function smart_bin_private.preserve_archived_bin() returns trigger language plpgsql as $$ begin return new; end $$;`);
    await rejects(()=>db.exec(body),/Unexpected archive backend/);
  });
}
