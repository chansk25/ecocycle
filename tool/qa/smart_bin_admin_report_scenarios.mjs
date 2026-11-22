import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function reportScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin}) {
  const sql=await readFile(new URL('supabase/smart_bin_admin_reports_20261119.sql',root),'utf8');
  const tables=['smart_bin','qr_code_session','disposal_record','reward_account','reward_transaction','reward_offer','reward_redemption'];
  const snapshot=async()=>Object.fromEntries(await Promise.all(tables.map(async t=>[t,await q(`select to_jsonb(t) as row from public.${t} t order by to_jsonb(t)::text`)])));
  const before=await snapshot();
  const functions=await q("select oid,prosrc from pg_proc where pronamespace='public'::regnamespace order by oid");
  await db.exec(sql); await db.exec(sql);
  const verified=await q(await readFile(new URL('tool/qa/smart_bin_admin_reports_verify.sql',root),'utf8'));
  assert.equal(verified.length,2);
  for(const row of verified) for(const [key,value] of Object.entries(row)) {
    if(key!=='function_name') assert.equal(value,true,key);
  }
  assert.deepEqual(await snapshot(),before);
  for(const f of functions) assert.equal(await scalar('select prosrc from pg_proc where oid=$1',[f.oid]),f.prosrc);
  const from='2026-11-18',to=from;
  const summary=(a=from,b=to)=>rpc('admin_smart_bin_report_summary',{p_from:a,p_to:b});
  const rows=(kind,after=null,a=from,b=to)=>rpc('admin_smart_bin_report_rows',{p_kind:kind,p_from:a,p_to:b,p_after:after});
  const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
  async function disposal({stamp='2026-11-18T02:00:00Z',demo=true,status='accepted',item='usb_cable'}={}) {
    await actor();
    let device=null;
    if(!demo) device=await scalar("insert into smart_bin_private.device(bin_code,label,secret_hash) values($1,'Report fixture',decode(repeat('00',32),'hex')) returning device_id",[bin]);
    const sid=randomUUID();
    await q("insert into public.qr_code_session(qr_session_id,customer_id,bin_code,session_status,created_at,expired_at,is_demo) values($1,$2,$3,'failed',$4::timestamptz,$4::timestamptz+interval '2 minutes',$5)",[sid,cid,bin,stamp,demo]);
    return scalar(`insert into public.disposal_record(customer_id,bin_code,qr_session_id,item_type,disposal_status,disposed_at,is_demo,recorded_by_device_id,device_event_id,verified_at)
      values($1,$2,$3,$4,$5::varchar,$6::timestamptz,$7,$8,$9,case when $5::varchar='accepted' then $6::timestamptz else null end) returning disposal_id`,[cid,bin,sid,item,status,stamp,demo,device,demo?null:randomUUID()]);
  }
  await test('report install and rerun preserve all business data and existing functions',async()=>assert.deepEqual(await snapshot(),before));
  await test('new report functions deny anonymous, customer, collector and inactive administrators',async()=>{
    for(const id of [null,customer,collector]) {
      await actor(id); await rejects(()=>summary(),/permission denied|administrator/i);
      await rejects(()=>rows('disposals'),/permission denied|administrator/i);
    }
    await actor(); await q("update public.profiles set status='inactive' where id=$1",[admin]);
    await actor(admin); await rejects(()=>summary(),/administrator/i); await rejects(()=>rows('smart_bins'),/administrator/i);
  });
  await test('report period and kinds reject invalid values and overlong cursors',async()=>{
    await actor(admin);
    for(const [a,b] of [[null,to],['2026-11-19',to],['2024-01-01',to]])
      await rejects(()=>summary(a,b),/Choose a/);
    await rejects(()=>rows('unknown'),/valid report/);
    await rejects(()=>rows('disposals','x'.repeat(201)),/valid report/);
    await rejects(()=>rows('disposals',null,null,to),/Choose a/);
  });
  await test('empty reporting period returns zeros and empty exports, inventory remains current',async()=>{
    await actor(admin); const result=await summary('2001-01-01','2001-01-01');
    assert.equal(result.disposals.total,0); assert.equal(result.rewards.earned,0);assert.deepEqual(result.items,[]);
    assert.ok(result.bins.total>0);
    for(const kind of ['disposals','qr_activity','reward_transactions','vouchers']) assert.deepEqual(await rows(kind,null,'2001-01-01','2001-01-01'),[]);
  });
  await test('Malaysia inclusive-day boundaries, all outcomes and real/demo split agree with item totals',async()=>{
    await disposal({stamp:'2026-11-17T15:59:59Z'});
    await disposal({stamp:'2026-11-17T16:00:00Z',demo:false});
    await disposal({stamp:'2026-11-18T15:59:59Z',status:'rejected',item:'phone_charger'});
    await disposal({status:'pending'});await disposal({status:'reviewed'});
    await disposal({stamp:'2026-11-18T16:00:00Z'});
    await actor(admin);const result=await summary(),list=await rows('disposals');
    assert.deepEqual(result.disposals,{total:4,accepted:1,rejected:1,pending:1,reviewed:1,real:1,demo:3});
    assert.equal(list.length,4);assert.equal(result.items.reduce((s,r)=>s+r.total,0),4);
    assert.equal(list.filter(r=>r.source==='Demo').length,3);
  });
  await test('QR expiry is derived without mutating stored status or exposing tokens',async()=>{
    await actor();await q("insert into public.qr_code_session(customer_id,bin_code,created_at,expired_at,is_demo) values($1,$2,'2026-11-18T01:00Z','2026-11-18T01:02Z',true)",[cid,bin]);
    await actor(admin);const result=await summary(),list=await rows('qr_activity');
    assert.equal(result.qr_activity.expired,1);assert.equal(list[0].status,'expired');
    assert.ok(!JSON.stringify(list).includes('qr_hash'));assert.ok(!JSON.stringify(list).includes('payload'));
    await actor();assert.equal(await scalar("select session_status from public.qr_code_session where customer_id=$1 and session_status='active'",[cid]),'active');
  });
  await test('inventory includes archived bins but does not count them as connected or normal',async()=>{
    await actor(); await q("update public.smart_bin set archived_at=now(),status='unavailable' where bin_code=$1",[bin]);
    await actor(admin);const result=await summary(),list=await rows('smart_bins');
    assert.equal(result.bins.archived,1);assert.equal(result.bins.connected,0);
    assert.equal(list.find(r=>r.bin_code===bin).status,'archived');
    assert.equal(list.find(r=>r.bin_code===bin).connection,'Disconnected');
  });
  await test('CSV cursor pages beyond 500 without omissions or duplicates',async()=>{
    await actor();await q(`insert into public.qr_code_session(customer_id,bin_code,session_status,created_at,expired_at,is_demo)
      select $1,$2,'failed','2026-11-18T03:00Z','2026-11-18T03:02Z',true from generate_series(1,1003)`,[cid,bin]);
    await actor(admin);const first=await rows('qr_activity');assert.equal(first.length,501);
    const second=await rows('qr_activity',first[499]._cursor);assert.equal(second.length,501);
    const third=await rows('qr_activity',second[499]._cursor);assert.equal(third.length,3);
    assert.equal(new Set([...first.slice(0,500),...second.slice(0,500),...third].map(r=>r.qr_session_id)).size,1003);
  });
  await test('report RPC grants and search paths expose no private functions or service-role access',async()=>{
    await actor();const f=await q("select proconfig from pg_proc where proname in ('admin_smart_bin_report_summary','admin_smart_bin_report_rows')");
    assert.equal(f.length,2);for(const row of f) assert.ok(row.proconfig.some(x=>x==='search_path=""'));
    assert.equal(await scalar("select has_function_privilege('service_role','public.admin_smart_bin_report_summary(date,date)','execute')"),false);
  });
  await test('demo award and its reversal are counted from the ledger, not inferred from acceptance',async()=>{
    await actor();await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");
    await actor(admin);await rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:true});
    const rule=await rpc('admin_save_reward_rule',{p_rule:JSON.stringify({rule_key:randomUUID(),source_type:'smart_bin_disposal',item_category:'usb_cable',base_points:10})});
    const expected=(await rpc('admin_list_reward_rules',{})).find(r=>r.rule_id===rule);
    const active=await rpc('admin_change_reward_rule_state',{p_rule_id:rule,p_active:true,p_expected:JSON.stringify(expected)});
    await actor(customer);const qr=await rpc('smart_bin_demo_step',{p_action:'create',p_bin_code:bin});
    const session=qr.state.session.qr_session_id;
    await rpc('smart_bin_demo_step',{p_action:'scan',p_session_id:session,p_qr_payload:qr.qr_payload});
    const deposit=await rpc('smart_bin_demo_step',{p_action:'deposit',p_session_id:session});
    const id=deposit.state.records[0].disposal_id;
    await rpc('smart_bin_demo_step',{p_action:'result',p_session_id:session,p_disposal_id:id,p_rule_id:active,p_item_type:'usb_cable',p_result:'accepted'});
    await actor();const transaction=await scalar("select reward_transaction_id from public.reward_transaction where source_id=$1 and transaction_type='earn'",[id]);
    await scalar('select reward_private.reverse_movement($1,$2,$3)',[transaction,randomUUID(),'Report test reversal']);
    const today=await scalar("select to_char(now() at time zone 'Asia/Kuala_Lumpur','YYYY-MM-DD')");
    await actor(admin);const report=await summary(today,today),list=await rows('disposals',null,today,today);
    assert.equal(report.rewards.earned,10);assert.equal(report.rewards.smart_bin_earned,10);assert.equal(report.rewards.reversed,10);
    assert.equal(report.rewards.wallet_balance,0);assert.equal(list[0].awarded_points,10);assert.equal(list[0].net_points,0);
    const ledger=await rows('reward_transactions',null,today,today);assert.equal(ledger.length,2);
    assert.ok(ledger.every(r=>r.disposal_source==='Demo'));
    assert.ok(ledger.every(r=>!('idempotency_key' in r)&&!('calculation_breakdown' in r)));
  });
  await test('voucher export preserves issued terms after editing and deleting the offer',async()=>{
    await actor();const aid=await scalar('select reward_account_id from public.reward_account where customer_id=$1',[cid]);
    await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'legacy_opening_balance',100,'adjust',$2,'Fixture only',0)",[aid,randomUUID()]);
    const offer={offer_key:randomUUID(),title:'Original voucher',points_cost:10,discount_cents:500,minimum_spend_cents:700,validity_days:30,stock_limit:10,terms:'Original terms'};
    await actor(admin);const id=await rpc('admin_save_reward_offer',{p_offer:JSON.stringify(offer)});
    await rpc('admin_publish_reward_offer',{p_offer_id:id,p_active:true});
    await actor(customer);await rpc('redeem_reward_offer',{p_offer_id:id,p_key:randomUUID()});
    await actor(admin);const original=(await rpc('get_reward_catalogue',{})).find(r=>r.offer_id===id);
    await rpc('admin_save_reward_offer',{p_offer:JSON.stringify({...offer,title:'Updated voucher',points_cost:20}),p_offer_id:id,p_expected:JSON.stringify(original)});
    const latest=(await rpc('get_reward_catalogue',{})).find(r=>r.offer_key===offer.offer_key);
    await rpc('admin_delete_reward_offer',{p_offer_id:latest.offer_id,p_expected:JSON.stringify(latest)});
    const today=await scalar("select to_char(now() at time zone 'Asia/Kuala_Lumpur','YYYY-MM-DD')");
    const list=await rows('vouchers',null,today,today),report=await summary(today,today);
    assert.equal(list.length,1);assert.equal(list[0].title,'Original voucher');assert.equal(list[0].points_cost,10);
    assert.equal(Number(list[0].discount_rm),5);assert.equal(report.rewards.vouchers_issued,1);assert.equal(report.rewards.redeemed,10);
    assert.equal(report.rewards.earned,0);assert.equal(report.rewards.wallet_balance,90);
    await actor();const movement=await scalar("select reward_transaction_id from public.reward_transaction where transaction_type='redeem' and reward_account_id=$1",[aid]);
    await scalar('select reward_private.reverse_movement($1,$2,$3)',[movement,randomUUID(),'Report test refund']);
    await actor(admin);const refunded=await summary(today,today);
    assert.equal(refunded.rewards.refunded,10);assert.equal(refunded.rewards.reversed,0);
    assert.equal(refunded.rewards.redeemed,10);assert.equal(refunded.rewards.wallet_balance,100);
  });
}
