import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';

// Used by the existing disposable PostgreSQL harness AFTER current migrations.
export async function archiveDeleteScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin,newBin,editBin,binSnapshot}) {
  const migration=await readFile(new URL('supabase/smart_bin_archive_delete_20261111.sql',root),'utf8');
  const body=migration.replace(/^begin;$/m,'').replace(/\ncommit;\s*$/,'');
  const before=await q('select * from public.smart_bin order by bin_code');
  const fingerprints=()=>scalar(`select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,''),'|' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private')
    and p.proname not in ('admin_list_smart_bins','admin_archive_smart_bin','admin_delete_smart_bin','preserve_archived_bin','require_current_device_bin')`);
  const previousFunctions=await fingerprints();
  await db.exec(migration);
  assert.deepEqual((await q('select * from public.smart_bin order by bin_code')).map(({archived_at,...r})=>r),before);
  assert.equal(await fingerprints(),previousFunctions);
  const request=async(code=bin)=>({p_bin_code:code,p_expected:await scalar('select smart_bin_private.bin_edit_snapshot(b) from public.smart_bin b where bin_code=$1',[code])});
  const createUnused=async(code='UNUSED')=>{await actor(admin);await rpc('admin_save_smart_bin',newBin(code));await actor();return request(code);};
  const list=(p_status='all',p_search='',p_offset=0)=>rpc('admin_list_smart_bins',{p_status,p_search,p_offset});
  const history=async()=>({sessions:await q('select * from public.qr_code_session order by qr_session_id'),
    disposals:await q('select * from public.disposal_record order by disposal_id'),
    points:await q('select id,reward_points from public.profiles order by id')});

  await test('archive migration is repeatable without changing existing bins, functions or history',async()=>{
    const before=await q('select * from public.smart_bin order by bin_code'),past=await history();
    await db.exec(body);
    assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),before);
    assert.deepEqual(await history(),past);assert.equal(await fingerprints(),previousFunctions);
  });
  await test('list reports eligibility without exposing devices or credentials',async()=>{
    await createUnused();await actor(admin);const rows=await list();
    assert.equal(rows.find(r=>r.bin_code==='UNUSED').can_delete,true);
    assert.equal(rows.find(r=>r.bin_code===bin).can_delete,false);
    for(const r of rows) assert.deepEqual(Object.keys(r).sort(),['bin_code','location_name','address','latitude','longitude','status','fill_level','last_updated','archived_at','can_delete'].sort());
  });
  await test('archive retires a used bin, revokes devices and preserves all customer/reward history',async()=>{
    const past=await history(),before=(await q('select * from public.smart_bin where bin_code=$1',[bin]))[0],req=await request();
    await actor(null,'service_role');
    const device=await rpc('provision_smart_bin_device',{p_bin_code:bin,p_label:'Local archive test'});
    await actor(admin);assert.equal(await rpc('admin_archive_smart_bin',req),bin);
    const after=(await q('select * from public.smart_bin where bin_code=$1',[bin]))[0];
    assert.ok(after.archived_at);assert.deepEqual({...after,status:before.status,archived_at:null},before);
    await actor();assert.equal(await scalar('select count(*) from smart_bin_private.device where bin_code=$1 and revoked_at is null',[bin]),0);
    assert.deepEqual(await history(),past);
    await actor(null,'service_role');
    assert.equal((await rpc('smart_bin_device_telemetry',{p_device_id:device.device_id,p_device_secret:device.device_secret,
      p_sequence:0,p_fill_level:20,p_sampled_at:new Date().toISOString()})).code,'unauthorized');
    await rejects(()=>rpc('provision_smart_bin_device',{p_bin_code:bin,p_label:'Forbidden'}),/archived/);
    await actor(admin);assert.equal((await list()).some(r=>r.bin_code===bin),false);
    assert.equal((await list('archived')).find(r=>r.bin_code===bin).can_delete,false);
    await actor(customer);assert.equal(await scalar('select count(*) from public.smart_bin where bin_code=$1',[bin]),0);
    assert.ok(await scalar('select count(*) from public.disposal_record where bin_code=$1',[bin])>0);
    await rejects(()=>rpc('create_smart_bin_qr_session',{p_bin_code:bin}),/unavailable/i);
  });
  await test('archive retries do not duplicate audits or retirement times',async()=>{
    const req=await request();await actor(admin);await rpc('admin_archive_smart_bin',req);
    const at=await scalar('select archived_at from public.smart_bin where bin_code=$1',[bin]);
    await rpc('admin_archive_smart_bin',req);
    assert.equal(+new Date(await scalar('select archived_at from public.smart_bin where bin_code=$1',[bin])),+new Date(at));
    assert.equal(await scalar("select count(*) from public.audit_log where action='smart_bin.archived' and target_id=$1",[bin]),1);
  });
  for(const [kind,update] of [
    ['active QR',"session_status='active',closed_at=null,expired_at=now()+interval '2 minutes',verified_at=null,verified_device_id=null,verification_request_id=null,evidence_deadline=null"],
    ['deposit in progress',"session_status='used',closed_at=null,evidence_deadline=now()+interval '2 minutes'"],
  ]) await test(`archive waits for ${kind} without altering its history`,async()=>{
    await q(`update public.qr_code_session set ${update} where bin_code=$1`,[bin]);
    const past=await history(),req=await request();await actor(admin);
    await rejects(()=>rpc('admin_archive_smart_bin',req),/Wait for active/);
    await actor();assert.deepEqual(await history(),past);
    assert.equal(await scalar('select archived_at from public.smart_bin where bin_code=$1',[bin]),null);
  });
  await test('archived directory fields and enable setting cannot be changed',async()=>{
    const req=await request();await actor(admin);await rpc('admin_archive_smart_bin',req);
    await actor();await rejects(()=>q("update public.smart_bin set archived_at=null where bin_code=$1",[bin]),/archived/);
    const expected=await binSnapshot();await actor(admin);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected,{p_location_name:'Renamed',p_accepting_disposals:false})),/archived/);
    await rejects(()=>rpc('admin_save_smart_bin',editBin(expected)),/Connect the ESP32/);
    await rejects(()=>rpc('admin_delete_smart_bin',req),/Archived bins/);
  });
  await test('unused bin deletion removes only that bin and records an audit snapshot',async()=>{
    const req=await createUnused(),past=await history();await actor(admin);
    assert.equal(await rpc('admin_delete_smart_bin',req),'UNUSED');
    assert.equal(await scalar("select count(*) from public.smart_bin where bin_code='UNUSED'"),0);
    const audit=(await q("select details from public.audit_log where action='smart_bin.deleted' and target_id='UNUSED'"))[0];
    assert.equal(audit.details.before.bin_code,'UNUSED');assert.equal(audit.details.after,null);
    await actor();assert.deepEqual(await history(),past);
  });
  await test('a trigger cannot silently alter fill readings while archiving',async()=>{
    const req=await request(),before=await q('select * from public.smart_bin order by bin_code'),devices=await q('select * from smart_bin_private.device order by device_id');
    await db.exec(`create function public.qa_retire_touch() returns trigger language plpgsql as $$ begin new.last_updated=clock_timestamp();return new;end $$;
      create trigger qa_retire_touch before update on public.smart_bin for each row execute function public.qa_retire_touch();`);
    await actor(admin);await rejects(()=>rpc('admin_archive_smart_bin',req),/Unexpected bin changes/);
    await actor();assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),before);
    assert.deepEqual(await q('select * from smart_bin_private.device order by device_id'),devices);
  });
  await test('a delete-suppressing trigger cannot produce a false success or deletion audit',async()=>{
    const req=await createUnused();
    await db.exec(`create function public.qa_prevent_delete() returns trigger language plpgsql as $$ begin return null;end $$;
      create trigger qa_prevent_delete before delete on public.smart_bin for each row execute function public.qa_prevent_delete();`);
    await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/Deletion was not completed/);
    assert.equal(await scalar("select count(*) from public.smart_bin where bin_code='UNUSED'"),1);
    assert.equal(await scalar("select count(*) from public.audit_log where action='smart_bin.deleted' and target_id='UNUSED'"),0);
  });
  await test('unexpected cascade relationships block deletion rather than erase other data',async()=>{
    const req=await createUnused();
    await db.exec("create table public.qa_extra_bin_history(code text references public.smart_bin(bin_code) on delete cascade);insert into public.qa_extra_bin_history values('UNUSED');");
    await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/Unexpected cascading/);
    await actor();assert.equal(await scalar("select count(*) from public.qa_extra_bin_history where code='UNUSED'"),1);
  });
  for(const kind of ['expired QR','revoked ESP32','disposal history']) {
    await test(`delete rejects ${kind} even when disconnected or expired`,async()=>{
      let req;
      if(kind==='disposal history') req=await request();
      else {
        req=await createUnused();
        if(kind==='expired QR') {
          const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
          await q("insert into public.qr_code_session(customer_id,bin_code,session_status,created_at,expired_at,closed_at,failure_reason) values($1,'UNUSED','failed',now()-interval '10 minutes',now()-interval '8 minutes',now(),'cancelled')",[cid]);
        } else await q("insert into smart_bin_private.device(bin_code,label,secret_hash,revoked_at) values('UNUSED','Revoked fixture',decode(repeat('00',32),'hex'),now())");
      }
      await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/linked records/);
      assert.equal((await list()).find(r=>r.bin_code===req.p_bin_code).can_delete,false);
    });
  }
  await test('delete rechecks history created after an eligible menu was loaded',async()=>{
    const req=await createUnused();await actor(admin);assert.equal((await list()).find(r=>r.bin_code==='UNUSED').can_delete,true);
    await actor();await q("insert into smart_bin_private.device(bin_code,label,secret_hash) values('UNUSED','Late registration',decode(repeat('00',32),'hex'))");
    await actor(admin);await rejects(()=>rpc('admin_delete_smart_bin',req),/linked records/);
  });
  for(const action of ['archive','delete']) {
    await test(`${action} rejects stale/missing confirmations`,async()=>{
      const req=await createUnused();await q("update public.smart_bin set address='Changed' where bin_code='UNUSED'");
      await actor(admin);await rejects(()=>rpc(`admin_${action}_smart_bin`,req),/changed/);
      await rejects(()=>rpc(`admin_${action}_smart_bin`,{...req,p_expected:null}),/Select a bin/);
    });
    await test(`${action} rolls back if audit recording fails`,async()=>{
      const req=action==='archive'?await request():await createUnused();
      const bins=await q('select * from public.smart_bin order by bin_code'),devices=await q('select * from smart_bin_private.device order by device_id');
      await db.exec(`create function public.qa_fail_retire_audit() returns trigger language plpgsql as $$ begin raise exception 'QA audit unavailable';end $$;
        create trigger qa_fail_retire_audit before insert on public.audit_log for each row execute function public.qa_fail_retire_audit();`);
      await actor(admin);await rejects(()=>rpc(`admin_${action}_smart_bin`,req),/QA audit unavailable/);
      await actor();assert.deepEqual(await q('select * from public.smart_bin order by bin_code'),bins);
      assert.deepEqual(await q('select * from smart_bin_private.device order by device_id'),devices);
    });
  }
  await test('customer, collector, missing identity, anon and service role cannot manage retirement',async()=>{
    const req=await createUnused();
    for(const [id,role] of [[customer,'authenticated'],[collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);
      for(const [name,args] of [['admin_list_smart_bins',{}],['admin_archive_smart_bin',req],['admin_delete_smart_bin',req]]) {
        await rejects(()=>rpc(name,args),/administrator|permission denied/);
      }
    }
  });
  await test('inactive administrators and direct table writes cannot bypass management guards',async()=>{
    const req=await createUnused();await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin);await rejects(()=>list(),/administrator/);
    await rejects(()=>rpc('admin_archive_smart_bin',req),/administrator/);
    await rejects(()=>rpc('admin_delete_smart_bin',req),/administrator/);
    await rejects(()=>q("delete from public.smart_bin where bin_code='UNUSED'"),/permission denied/);
    await rejects(()=>q("update public.smart_bin set archived_at=now(),status='unavailable' where bin_code='UNUSED'"),/permission denied/);
  });
  await test('archive filtering and literal search preserve pagination semantics',async()=>{
    const req=await createUnused();await actor(admin);await rpc('admin_archive_smart_bin',req);
    assert.equal((await list('all','UNUSED')).length,0);
    assert.equal((await list('archived','new HALL')).length,1);
    assert.equal((await list('all','%')).length,0);
    assert.equal((await list('archived','',25)).length,0);
    await rejects(()=>list('all','',1),/valid Smart Bin/);
    await rejects(()=>list('bogus'),/valid Smart Bin/);
  });
  await test('customer history survives RLS hiding while collectors also cannot see retired locations',async()=>{
    const req=await request();await actor(admin);await rpc('admin_archive_smart_bin',req);
    for(const id of [customer,collector]) {await actor(id);assert.equal(await scalar('select count(*) from public.smart_bin where bin_code=$1',[bin]),0);}
    await actor(admin);assert.equal(await scalar('select count(*) from public.smart_bin where bin_code=$1',[bin]),1);
  });
  await test('read-only deployment role checks run without any writes',async()=>{
    await db.exec('set transaction read only');
    const roles=await db.exec(await readFile(new URL('tool/qa/smart_bin_archive_delete_roles.sql',root),'utf8'));
    assert.equal(roles.at(-1).rows[0].archive_delete_roles.all_passed,true);
  });
}
