import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';

export async function deleteDependencyScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin,newBin}) {
  await actor();
  // This directory harness omits the dedicated clearance-demo installation.
  // Reuse that migration's exact table definition; no hosted connection is used.
  const anytime=await readFile(new URL('supabase/smart_bin_clearance_anytime_20261121.sql',root),'utf8');
  await db.exec(anytime.match(/create table if not exists smart_bin_private\.clearance_anytime_bin \([\s\S]*?\n\);/)[0]);
  const migration=await readFile(new URL('supabase/smart_bin_delete_dependencies_20261125.sql',root),'utf8');
  const body=migration.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,'');
  const request=async code=>({p_bin_code:code,p_expected:await scalar('select smart_bin_private.bin_edit_snapshot(b) from public.smart_bin b where bin_code=$1',[code])});
  async function unused() {
    const code='DELETE-CHECK';await actor(admin);await rpc('admin_save_smart_bin',newBin(code));await actor();
    await q('insert into smart_bin_notification_private.bin_state(bin_code,fill_band,connected,ever_connected) values($1,0,false,false) on conflict do nothing',[code]);
    await q('insert into smart_bin_private.clearance_anytime_bin(bin_code) values($1)',[code]);
    await q('insert into smart_bin_private.intake_bin(bin_code) values($1)',[code]);
    return request(code);
  }
  const snapshot=async()=>{
    const out={};
    for(const table of ['public.smart_bin','public.disposal_record','public.qr_code_session',
      'smart_bin_private.device','public.bin_clearance','public.profiles','public.notification',
      'smart_bin_notification_private.bin_state','smart_bin_private.clearance_anytime_bin','smart_bin_private.intake_bin']) {
      out[table]=await scalar(`select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text),'[]') from ${table} t`);
    }
    return out;
  };
  const functions=()=>q(`select p.oid::regprocedure::text signature,md5(p.prosrc) body,p.proacl::text acl
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname in ('public','private','smart_bin_private','reward_private','smart_bin_notification_private')
      and p.oid<>'public.admin_delete_smart_bin(text,jsonb)'::regprocedure order by 1`);
  await test('reproduces legacy deletion failure with the reviewed operational cascades installed',async()=>{
    const req=await unused();await actor(admin);
    await rejects(()=>rpc('admin_delete_smart_bin',req),/Unexpected cascading/);
    assert.equal(await scalar('select count(*) from public.smart_bin where bin_code=$1',[req.p_bin_code]),1);
  });
  const before=await snapshot(),beforeFunctions=await functions();
  const acl=await scalar("select proacl::text from pg_proc where oid='public.admin_delete_smart_bin(text,jsonb)'::regprocedure");
  await db.exec(migration);
  assert.deepEqual(await snapshot(),before,'installation must change no rows');
  assert.deepEqual(await functions(),beforeFunctions,'all other functions remain unchanged');
  assert.equal(await scalar("select proacl::text from pg_proc where oid='public.admin_delete_smart_bin(text,jsonb)'::regprocedure"),acl);

  await test('unused bin deletes only its three reviewed operational rows and retains factual history',async()=>{
    const req=await unused(),past=await snapshot();await actor(admin);
    assert.equal(await rpc('admin_delete_smart_bin',req),req.p_bin_code);await actor();
    const after=await snapshot();
    for(const table of ['public.smart_bin','smart_bin_notification_private.bin_state',
      'smart_bin_private.clearance_anytime_bin','smart_bin_private.intake_bin']) {
      assert.deepEqual(after[table],past[table].filter(r=>r.bin_code!==req.p_bin_code));
      delete after[table];delete past[table];
    }
    assert.deepEqual(after,past);
    const audit=await scalar("select details from public.audit_log where action='smart_bin.deleted' and target_id=$1",[req.p_bin_code]);
    assert.equal(audit.before.bin_code,req.p_bin_code);assert.equal(audit.after,null);
  });
  for(const kind of ['cascade with rows','empty cascade','set null']) await test(`unreviewed ${kind} still blocks deletion`,async()=>{
    const req=await unused();
    await db.exec(`create table public.qa_unreviewed_bin_history(bin_code text references public.smart_bin(bin_code) on delete ${kind==='set null'?'set null':'cascade'})`);
    if(kind!=='empty cascade')await q('insert into public.qa_unreviewed_bin_history values($1)',[req.p_bin_code]);
    const past=await snapshot();await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/Unexpected cascading/);
    await actor();assert.deepEqual(await snapshot(),past);
  });
  await test('a second cascade column on a reviewed table is not implicitly allowed',async()=>{
    const req=await unused();
    await db.exec('alter table smart_bin_private.intake_bin add column other_bin text references public.smart_bin(bin_code) on delete cascade');
    const past=await snapshot();await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/Unexpected cascading/);
    await actor();assert.deepEqual(await snapshot(),past);
  });
  await test('an indirect history cascade through the notification checkpoint remains protected',async()=>{
    const req=await unused();
    await db.exec('create table public.qa_indirect_history(bin_code varchar references smart_bin_notification_private.bin_state(bin_code) on delete cascade)');
    await q('insert into public.qa_indirect_history values($1)',[req.p_bin_code]);
    const past=await snapshot();await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/Unexpected cascading/);
    await actor();assert.deepEqual(await snapshot(),past);
    assert.equal(await scalar('select count(*) from public.qa_indirect_history'),1);
  });
  await test('clearance history blocks deletion and rolls back operational cleanup',async()=>{
    const req=await unused();await q("insert into public.bin_clearance(bin_code,status) values($1,'cancelled')",[req.p_bin_code]);
    const past=await snapshot();await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/linked records.*Archive/);
    await actor();assert.deepEqual(await snapshot(),past);
  });
  await test('revoked hardware still prevents deleting a bin',async()=>{
    const req=await unused();
    await q("insert into smart_bin_private.device(bin_code,label,secret_hash,revoked_at) values($1,'Deletion guard fixture',decode(repeat('00',32),'hex'),now())",[req.p_bin_code]);
    const past=await snapshot();await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/linked records/);
    await actor();assert.deepEqual(await snapshot(),past);
  });
  await test('used bin disposal, QR, hardware and points history remain untouched',async()=>{
    const req=await request(bin),past=await snapshot();await actor(admin);
    await rejects(()=>rpc('admin_delete_smart_bin',req),/linked records/);
    await actor();assert.deepEqual(await snapshot(),past);
  });
  await test('archived bins and stale confirmations remain protected',async()=>{
    const req=await unused();await actor(admin);await rpc('admin_archive_smart_bin',req);
    await rejects(()=>rpc('admin_delete_smart_bin',req),/Archived bins/);
  });
  await test('changed directory metadata requires a fresh delete confirmation',async()=>{
    const req=await unused();await q("update public.smart_bin set address='Changed' where bin_code=$1",[req.p_bin_code]);
    await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/changed/);
  });
  await test('audit failure rolls back the bin and all operational cascade rows',async()=>{
    const req=await unused(),past=await snapshot();
    await db.exec(`create function public.qa_delete_audit_failure() returns trigger language plpgsql as $$ begin raise exception 'QA audit unavailable';end $$;
      create trigger qa_delete_audit_failure before insert on public.audit_log for each row execute function public.qa_delete_audit_failure()`);
    await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/QA audit unavailable/);
    await actor();assert.deepEqual(await snapshot(),past);
  });
  await test('a delete-suppressing trigger still cannot report a successful removal',async()=>{
    const req=await unused(),past=await snapshot();
    await db.exec(`create function public.qa_keep_delete_bin() returns trigger language plpgsql as $$ begin return null;end $$;
      create trigger qa_keep_delete_bin before delete on public.smart_bin for each row execute function public.qa_keep_delete_bin()`);
    await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/Deletion was not completed/);
    await actor();assert.deepEqual(await snapshot(),past);
  });
  await test('non-admin and service-role callers retain their existing restrictions',async()=>{
    const req=await unused();
    for(const [id,role] of [[customer,'authenticated'],[collector,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>rpc('admin_delete_smart_bin',req),/administrator|permission denied/);
    }
  });
  await test('reinstallation changes no rows or unrelated function definitions',async()=>{
    const past=await snapshot(),other=await functions();await db.exec(body);
    assert.deepEqual(await snapshot(),past);assert.deepEqual(await functions(),other);
  });
  await test('installation stops if the current function has an unreviewed body',async()=>{
    const definition=await scalar("select pg_get_functiondef('public.admin_delete_smart_bin(text,jsonb)'::regprocedure)");
    await db.exec(definition.replace('declare actor uuid;','declare /* unreviewed edit */ actor uuid;'));
    await rejects(()=>db.exec(body),/Unexpected Smart Bin delete function/);
  });
}
