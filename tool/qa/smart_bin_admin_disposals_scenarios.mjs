import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function disposalScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin}) {
  // Real existing reward schema in a disposable database. Never run on hosted data.
  // Retire the earlier conversion suite's synthetic history/balance fixtures
  // before installing the actual reward ledger for this independent test slice.
  await db.exec('truncate public.disposal_record,public.qr_code_session cascade');
  await q('update public.profiles set reward_points=0');
  for (const name of ['feedback_security_20261102.sql','shared_reward_phase3_20261105.sql']) {
    await db.exec(await readFile(new URL(`supabase/${name}`,root),'utf8'));
  }
  const migration=await readFile(new URL('supabase/smart_bin_admin_disposals_20261117.sql',root),'utf8');
  const functions=()=>scalar(`select md5(string_agg(p.oid::regprocedure::text||p.prosrc||coalesce(p.proacl::text,''),'|' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private','reward_private','smart_bin_private') and p.proname<>'admin_list_smart_bin_disposals'`);
  const beforeFunctions=await functions();
  const snapshot=()=>scalar(`select md5(jsonb_build_object(
    'bins',(select jsonb_agg(to_jsonb(t) order by bin_code) from public.smart_bin t),
    'disposals',(select jsonb_agg(to_jsonb(t) order by disposal_id) from public.disposal_record t),
    'sessions',(select jsonb_agg(to_jsonb(t) order by qr_session_id) from public.qr_code_session t),
    'wallets',(select jsonb_agg(to_jsonb(t) order by reward_account_id) from public.reward_account t),
    'ledger',(select jsonb_agg(to_jsonb(t) order by reward_transaction_id) from public.reward_transaction t),
    'profiles',(select jsonb_agg(to_jsonb(t) order by id) from public.profiles t)
  )::text)`);
  const beforeData=await snapshot();
  await db.exec(migration);
  assert.equal(await functions(),beforeFunctions);
  assert.equal(await snapshot(),beforeData);
  const list=(args={})=>rpc('admin_list_smart_bin_disposals',args);
  const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
  async function record({item='unclassified',status='pending',days=1,customerId=cid,code=bin}={}) {
    const device=randomUUID(),session=randomUUID(),id=randomUUID();
    await q("insert into smart_bin_private.device(device_id,bin_code,label,secret_hash,revoked_at) values($1,$2,'Local disposal test',decode(repeat('00',32),'hex'),now())",[device,code]);
    await q("insert into public.qr_code_session(qr_session_id,customer_id,bin_code,session_status,created_at,expired_at) values($1,$2,$3,'expired',now()-interval '3 minutes',now()-interval '1 minute')",[session,customerId,code]);
    await q(`insert into public.disposal_record(disposal_id,customer_id,bin_code,qr_session_id,item_type,disposal_status,disposed_at,recorded_by_device_id,device_event_id,verified_at)
      values($1,$2,$3,$4,$5,$6::varchar,now()-$7::integer*interval '1 day',$8,$9,case when $6::varchar='accepted' then now()-$7::integer*interval '1 day' else null end)`,
      [id,customerId,code,session,item,status,days,device,randomUUID()]);
    return id;
  }
  async function earn(id) {
    await actor(admin);
    const rule=await rpc('admin_create_reward_rule',{p_rule:JSON.stringify({rule_key:'disposal-browse-test',source_type:'smart_bin_disposal',item_category:'usb_cable',
      base_points:25,weight_points_per_kg:0,campaign_bonus_points:0,max_points:100,effective_from:'2020-01-01T00:00:00Z'})});
    await rpc('admin_set_reward_rule_active',{p_rule_id:rule,p_active:true});
    await actor();
    return scalar("select reward_private.post_verified_earn($1,'smart_bin_disposal',$2,'usb_cable',now()-interval '1 day',null,$3)",[cid,id,randomUUID()]);
  }
  await test('disposal directory preserves every record field and adds only names and ledger totals',async()=>{
    const id=await record();await actor(admin);
    const rows=await list();assert.equal(rows.length,1);
    for (const field of ['disposal_id','customer_id','bin_code','qr_session_id','item_type','disposal_status','disposed_at','recorded_by_device_id','device_event_id','verified_at']) assert.ok(field in rows[0],field);
    assert.equal(rows[0].disposal_id,id);assert.equal(rows[0].location_name,'Hall');
    assert.equal(rows[0].awarded_points,0);assert.equal(rows[0].reversed_points,0);
    assert.ok(!('sort_rank' in rows[0]));assert.ok(!('secret_hash' in rows[0]));
  });
  await test('disposal search matches customer, location, bin, human item text and record identifiers',async()=>{
    await q("update public.profiles set display_name='Alex Tan' where id=$1",[customer]);
    const id=await record({item:'usb_cable'});await actor(admin);
    for (const text of ['aLEX','Hall',bin,'USB cable',id.slice(0,8),cid.toUpperCase()]) {
      const rows=await list({p_search:` ${text} `});assert.equal(rows.length,1,text);
    }
    assert.equal((await list({p_search:'_'})).length,1); // Literal underscore in usb_cable.
    for (const text of ['%', '%_', '"),true--', "';delete from public.disposal_record;--"]) assert.equal((await list({p_search:text})).length,0);
  });
  await test('status and date filters combine with search before pagination',async()=>{
    await record({item:'usb_cable',status:'accepted',days:1});await record({item:'usb_cable',status:'accepted',days:15});
    await record({item:'usb_cable',status:'rejected',days:2});await record({item:'usb_cable',status:'accepted',days:35});
    await actor(admin);
    assert.equal((await list({p_search:'usb',p_status:'accepted',p_period:'7days'})).length,1);
    assert.equal((await list({p_status:'accepted',p_period:'30days'})).length,2);
    assert.equal((await list({p_status:'accepted'})).length,3);
  });
  for (const sort of ['recorded_desc','recorded_asc','item_asc','item_desc','points_desc','points_asc']) {
    await test(`disposal ${sort} sorts all matching records with stable pages`,async()=>{
      const ids=[];
      for(let i=0;i<32;i++) ids.push(await record({item:i%2?'usb_cable':'battery',days:i%5+1}));
      await earn(ids[3]);
      const originals=await q('select * from public.disposal_record');
      const value=r=>sort.startsWith('recorded')?+new Date(r.disposed_at):sort.startsWith('item')?r.item_type:r.disposal_id===ids[3]?25:0;
      originals.sort((a,b)=>{const x=value(a),y=value(b);return (x<y?-1:x>y?1:0)*(sort.endsWith('desc')?-1:1)||a.disposal_id.localeCompare(b.disposal_id);});
      await actor(admin);const first=await list({p_sort:sort}),second=await list({p_sort:sort,p_offset:25});
      assert.equal(first.length,26);assert.equal(second.length,7);
      assert.deepEqual(first.slice(0,25).concat(second).map(r=>r.disposal_id),originals.map(r=>r.disposal_id));
    });
  }
  await test('reward totals use actual earnings and reversals, without changing balances',async()=>{
    const id=await record({item:'usb_cable',status:'accepted'}),entry=await earn(id);
    const initial=await snapshot();await actor(admin);
    let row=(await list())[0];assert.equal(row.awarded_points,25);assert.equal(row.reversed_points,0);
    await actor();assert.equal(await snapshot(),initial);
    await scalar('select reward_private.reverse_movement($1,$2,$3)',[entry,randomUUID(),'Local reversal fixture']);
    const reversed=await snapshot();await actor(admin);row=(await list())[0];
    assert.equal(row.awarded_points,25);assert.equal(row.reversed_points,25);
    await actor();assert.equal(await snapshot(),reversed);
  });
  await test('retired bins keep their disposal history in administrator results',async()=>{
    await record();await q("update public.smart_bin set archived_at=now(),status='unavailable' where bin_code=$1",[bin]);
    await actor(admin);assert.equal((await list()).length,1);
  });
  await test('disposal directory rejects non-admins, missing identities and inactive admins',async()=>{
    for(const [id,role] of [[customer,'authenticated'],[collector,'authenticated'],[null,'authenticated'],[randomUUID(),'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>list(),/administrator|permission denied/);
    }
    await actor();await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin);await rejects(()=>list(),/administrator/);
  });
  await test('invalid and injected disposal filters never become SQL expressions',async()=>{
    await actor(admin);
    for(const args of [{p_sort:'points desc;drop table public.smart_bin'}, {p_period:'week'}, {p_status:'active'}, {p_offset:1}, {p_offset:-25},
      {p_search:null}, {p_search:'x'.repeat(81)}, {p_sort:null}, {p_status:null}, {p_period:null}, {p_offset:null}]) await rejects(()=>list(args),/valid disposal/);
  });
  await test('disposal browsing is stable/read-only and exposes no direct reward-table grants',async()=>{
    await q('set transaction read only');
    assert.equal(await scalar("select provolatile from pg_proc where oid='public.admin_list_smart_bin_disposals(text,text,integer,text,text)'::regprocedure"),'s');
    await actor(admin);
    await rejects(()=>q('select * from public.reward_transaction'),/permission denied/);
    assert.ok(Array.isArray(await list()));
  });
  await test('disposal deployment role checks run in an enforced read-only transaction',async()=>{
    const checks=await readFile(new URL('tool/qa/smart_bin_admin_disposals_roles.sql',root),'utf8');
    await db.exec(checks.replace(/^begin;$/m,'').replace(/^rollback;$/m,''));
    assert.equal(await scalar("select current_setting('transaction_read_only')"),'on');
    assert.equal(await scalar("select current_setting('ecocycle.disposals.result')::jsonb->>'sorts_checked'"),'6');
    const result=await scalar("select current_setting('ecocycle.disposals.checks')::jsonb");
    assert.ok(Object.values(result).every(v=>v===true));
  });
  assert.equal(await functions(),beforeFunctions);
  await db.exec(await readFile(new URL('supabase/smart_bin_customer_disposal_points_20261125.sql',root),'utf8'));
  await test('customer points disclose only owned rows and distinguish credits, zero and reversals',async()=>{
    const id=await record({item:'usb_cable',status:'accepted'}),entry=await earn(id);
    const zero=await record({item:'phone_charger',status:'accepted'});
    const otherUser=randomUUID();
    await q('insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())',[otherUser,otherUser+'@example.test']);
    const otherCid=await scalar('select customer_id from public.customer where user_id=$1',[otherUser]);
    const other=await record({customerId:otherCid});
    const points=()=>q('select * from public.my_smart_bin_disposal_points($1::uuid[]) order by disposal_id',[[id,zero,other,id]]);
    await actor(customer);
    let rows=await points();
    assert.deepEqual(rows.map(r=>r.disposal_id).sort(),[id,zero].sort());
    assert.equal(Number(rows.find(r=>r.disposal_id===id).awarded_points),25);
    assert.equal(Number(rows.find(r=>r.disposal_id===zero).awarded_points),0);
    await actor();await scalar('select reward_private.reverse_movement($1,$2,$3)',[entry,randomUUID(),'Local reversal fixture']);
    const after=await snapshot();await actor(customer);rows=await points();
    assert.equal(Number(rows.find(r=>r.disposal_id===id).reversed_points),25);
    await actor();assert.equal(await snapshot(),after);
    await actor(collector);await rejects(points,/active customer/);
    await actor(null,'anon');await rejects(points,/permission denied/);
  });
}
