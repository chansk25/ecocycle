import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function ruleDeleteScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin}) {
  const rules=await q('select to_jsonb(r) as row from public.reward_rule r order by rule_id');
  const wallet=await q('select * from public.reward_account order by reward_account_id');
  const ledger=await q('select * from public.reward_transaction order by reward_transaction_id');
  await db.exec(await readFile(new URL('supabase/reward_rule_delete_20261117.sql',root),'utf8'));
  assert.deepEqual(await q("select to_jsonb(r)-'deleted_at' as row from public.reward_rule r order by rule_id"),rules);
  assert.deepEqual(await q('select * from public.reward_account order by reward_account_id'),wallet);
  assert.deepEqual(await q('select * from public.reward_transaction order by reward_transaction_id'),ledger);
  const list=()=>rpc('admin_list_reward_rules',{});
  const latest=async(key='delete-usb')=>(await list()).find(r=>r.rule_key===key);
  const data=(points=10,key='delete-usb')=>({rule_key:key,source_type:'smart_bin_disposal',item_category:'usb_cable',base_points:points});
  const save=(points,row)=>rpc('admin_save_reward_rule',{p_rule:JSON.stringify(data(points,row.rule_key)),p_rule_id:row.rule_id,p_expected:JSON.stringify(row)});
  const state=(row,active)=>rpc('admin_change_reward_rule_state',{p_rule_id:row.rule_id,p_active:active,p_expected:JSON.stringify(row)});
  const remove=row=>rpc('admin_delete_reward_rule',{p_rule_id:row.rule_id,p_expected:JSON.stringify(row)});
  async function create({active=true,key='delete-usb',points=10}={}) {
    await actor(admin);await rpc('admin_save_reward_rule',{p_rule:JSON.stringify(data(points,key))});
    let row=await latest(key);if(active){await state(row,true);row=await latest(key);}return row;
  }
  await test('rule deletion adds only a nullable deletion attribute and keeps private table grants',async()=>{
    assert.equal(await scalar("select count(*)::integer from information_schema.columns where table_schema='public' and table_name='reward_rule'"),18);
    const field=(await q("select is_nullable,data_type from information_schema.columns where table_schema='public' and table_name='reward_rule' and column_name='deleted_at'"))[0];
    assert.deepEqual(field,{is_nullable:'YES',data_type:'timestamp with time zone'});
    for(const role of ['anon','authenticated','service_role']) assert.equal(await scalar("select has_table_privilege($1,'public.reward_rule','UPDATE,DELETE')",[role]),false);
  });
  await test('delete hides the latest published rule and stops new awards without removing history rows',async()=>{
    const row=await create();await remove(row);assert.equal((await list()).length,0);
    await actor();const deleted=(await q('select * from public.reward_rule where rule_id=$1',[row.rule_id]))[0];
    assert.notEqual(deleted.deleted_at,null);assert.equal(deleted.is_active,false);assert.equal(deleted.base_points,10);
    assert.equal(await scalar("select count(*)::integer from public.audit_log where action='reward.rule_deleted'"),1);
    const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
    await rejects(()=>scalar("select reward_private.post_verified_earn($1,'smart_bin_disposal',$2,'usb_cable',now(),null,$3)",[cid,randomUUID(),randomUUID()]),/No approved active reward rule/);
  });
  await test('inactive unused rules can be deleted from the same menu',async()=>{
    const row=await create({active:false});await remove(row);assert.equal((await list()).length,0);
  });
  await test('old revisions cannot reappear in the list after the latest rule is deleted',async()=>{
    let row=await create();const old=row;await save(25,row);row=await latest();await remove(row);
    assert.equal((await list()).length,0);await actor();
    assert.equal(await scalar('select base_points from public.reward_rule where rule_id=$1',[old.rule_id]),10);
    assert.equal(await scalar('select count(*)::integer from public.reward_rule where deleted_at is not null'),1);
  });
  await test('legacy publication cannot reactivate an older revision of a deleted rule',async()=>{
    const row=await create();await save(25,row);const current=await latest();await remove(current);
    await rejects(()=>rpc('admin_set_reward_rule_active',{p_rule_id:row.rule_id,p_active:true}),/deleted/);
  });
  await test('deleted keys cannot be reused through the legacy create endpoint',async()=>{
    const row=await create();await remove(row);
    await rejects(()=>rpc('admin_create_reward_rule',{p_rule:JSON.stringify({...data(),max_points:10,effective_from:'2020-01-01T00:00:00Z'})}),/deleted/);
    await rejects(()=>rpc('admin_save_reward_rule',{p_rule:JSON.stringify(data())}),/was deleted/);
  });
  await test('deleted rules reject later edits or publication through the simple APIs',async()=>{
    const row=await create();await remove(row);
    await rejects(()=>save(25,row),/deleted/);await rejects(()=>state(row,true),/deleted/);
  });
  await test('delete retries do not duplicate audit entries or change balances',async()=>{
    const row=await create();await remove(row);await actor();const count=await scalar('select count(*) from public.audit_log');
    await actor(admin);await remove(row);await actor();assert.equal(await scalar('select count(*) from public.audit_log'),count);
  });
  await test('stale delete snapshots cannot remove a newer edit',async()=>{
    const row=await create();await save(25,row);
    await rejects(()=>remove(row),/changed/);assert.equal((await latest()).is_active,true);
    assert.equal((await latest()).base_points,25);
  });
  await test('forged and missing snapshots are rejected without deactivating',async()=>{
    const row=await create();await rejects(()=>remove({...row,base_points:99}),/changed/);
    await rejects(()=>rpc('admin_delete_reward_rule',{p_rule_id:row.rule_id,p_expected:null}),/Refresh/);
    assert.equal((await latest()).is_active,true);
  });
  await test('deleting a logical rule also deactivates a published older revision',async()=>{
    let row=await create();await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({...data(20),max_points:20,effective_from:'2020-01-01T00:00:00Z'})});
    row=await latest();assert.equal(row.is_active,false);await remove(row);await actor();
    assert.equal(await scalar("select count(*)::integer from public.reward_rule where rule_key='delete-usb' and is_active"),0);
  });
  await test('physical deletion, restoration and rate rewriting remain blocked',async()=>{
    const row=await create();await remove(row);await actor();
    await rejects(()=>q('delete from public.reward_rule where rule_id=$1',[row.rule_id]),/history is retained/);
    await rejects(()=>q('update public.reward_rule set deleted_at=null where rule_id=$1',[row.rule_id]),/cannot be changed/);
    await rejects(()=>q('update public.reward_rule set base_points=99 where rule_id=$1',[row.rule_id]),/cannot be changed/);
  });
  await test('a new independent rule for the same item can be published after deletion',async()=>{
    const row=await create();await remove(row);const next=await create({key:'replacement-usb',points:30});
    assert.equal(next.is_active,true);assert.equal((await list()).length,1);
  });
  await test('non-admin and inactive accounts cannot delete rules',async()=>{
    for(const [id,role] of [[customer,'authenticated'],[collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>remove({rule_id:randomUUID()}),/Administrator required|permission denied/);
    }
    await actor();await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin);await rejects(()=>remove({rule_id:randomUUID()}),/Administrator required/);
  });
  await test('deletion preserves actual demo disposal records, rule links and wallet earnings',async()=>{
    const row=await create();await actor();await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");
    await actor(admin);await rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:true});
    await actor(customer);const step=(action,args={})=>rpc('smart_bin_demo_step',{p_action:action,...args});
    const qr=await step('create',{p_bin_code:bin}),args={p_session_id:qr.state.session.qr_session_id};
    await step('scan',{...args,p_qr_payload:qr.qr_payload});const deposited=await step('deposit',args);
    const result=await step('result',{...args,p_disposal_id:deposited.state.records[0].disposal_id,p_item_type:'usb_cable',p_result:'accepted',p_rule_id:row.rule_id});
    assert.equal(result.state.wallet.total_points,10);await actor();
    const transactions=await q('select * from public.reward_transaction');const records=await q('select * from public.disposal_record');
    await actor(admin);await remove(row);await actor(customer);
    assert.equal((await rpc('get_reward_wallet',{})).total_points,10);await actor();
    assert.deepEqual(await q('select * from public.reward_transaction'),transactions);
    assert.deepEqual(await q('select * from public.disposal_record'),records);
  });
  await test('delete deployment verification enforces read-only without mutating data',async()=>{
    const sql=await readFile(new URL('tool/qa/reward_rule_delete_verify.sql',root),'utf8');
    await db.exec(sql.replace(/^begin;$/m,'').replace(/^rollback;$/m,''));
    assert.equal(await scalar("select current_setting('transaction_read_only')"),'on');
  });
  await test('delete role checks use read-only reads and denied mutation paths only',async()=>{
    const sql=await readFile(new URL('tool/qa/reward_rule_delete_roles.sql',root),'utf8');
    await db.exec(sql.replace(/^begin;$/m,'').replace(/^rollback;$/m,''));
    const checks=await scalar("select current_setting('ecocycle.rule.checks')::jsonb");
    assert.ok(Object.values(checks).every(value=>value===true));
  });
}
