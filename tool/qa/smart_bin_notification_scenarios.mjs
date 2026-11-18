import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function notificationScenarios({db,q,scalar,rpc,actor,rejects,test,root,admin,customer,collector,bin}) {
  await db.exec(await readFile(new URL('supabase/reward_offer_admin_actions_20261118.sql',root),'utf8'));
  await db.exec(await readFile(new URL('supabase/notification_email_20261102.sql',root),'utf8'));
  const count=await scalar('select count(*)::integer from public.notification');
  const wallets=await q('select * from public.reward_account order by reward_account_id');
  const devices=await q('select * from smart_bin_private.device order by device_id');
  const migration=await readFile(new URL('supabase/smart_bin_notifications_20261118.sql',root),'utf8');
  await db.exec(migration);
  assert.equal(await scalar('select count(*)::integer from public.notification'),count);
  assert.deepEqual(await q('select * from public.reward_account order by reward_account_id'),wallets);
  assert.deepEqual(await q('select * from smart_bin_private.device order by device_id'),devices);
  const cid=await scalar('select customer_id from public.customer where user_id=$1',[customer]);
  const aid=await scalar('select reward_account_id from public.reward_account where customer_id=$1',[cid]);
  const rows=async(event)=>{await actor();return q('select * from public.notification where event_key=$1 order by created_at,notification_id',[event]);};
  async function emit(event='sb_bin_full',user=admin,key='fixture') {
    await actor();return scalar('select smart_bin_notification_private.emit($1,$2,$3,$4,$5,$6,$7,$8)',[user,event,'Fixture title','Fixture body','smart_bin',null,bin,key]);
  }
  const monitor=async()=>{await actor();await scalar('select smart_bin_notification_private.monitor()');};
  const offerData=(extra={})=>({offer_key:randomUUID(),title:'QA voucher',points_cost:10,discount_cents:500,minimum_spend_cents:700,validity_days:30,stock_limit:1,terms:'Original terms',...extra});
  async function voucher(extra={}) {
    await actor();await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'legacy_opening_balance',100,'adjust',$2,'Fixture only',0)",[aid,randomUUID()]);
    await actor(admin);const id=await rpc('admin_save_reward_offer',{p_offer:JSON.stringify(offerData(extra))});
    await rpc('admin_publish_reward_offer',{p_offer_id:id,p_active:true});
    await actor(customer);const redemption=await rpc('redeem_reward_offer',{p_offer_id:id,p_key:randomUUID()});
    return redemption;
  }
  async function pending() {
    await actor();await q("update private.app_setting set enabled=true where setting_key='demo_arrival'");
    await actor(admin);await rpc('admin_set_smart_bin_demo_access',{p_email:`${customer}@example.invalid`,p_enabled:true});
    const rule=await rpc('admin_save_reward_rule',{p_rule:JSON.stringify({rule_key:randomUUID(),source_type:'smart_bin_disposal',item_category:'usb_cable',base_points:10})});
    const expected=(await rpc('admin_list_reward_rules',{})).find(r=>r.rule_id===rule);
    const published=await rpc('admin_change_reward_rule_state',{p_rule_id:rule,p_active:true,p_expected:JSON.stringify(expected)});
    await actor(customer);
    const qr=await rpc('smart_bin_demo_step',{p_action:'create',p_bin_code:bin});
    const session=qr.state.session.qr_session_id;
    await rpc('smart_bin_demo_step',{p_action:'scan',p_session_id:session,p_qr_payload:qr.qr_payload});
    const result=await rpc('smart_bin_demo_step',{p_action:'deposit',p_session_id:session});
    return {p_session_id:session,p_disposal_id:result.state.records[0].disposal_id,p_rule_id:published,p_item_type:'usb_cable'};
  }
  await test('notification installation retains original attributes, data and 21 controllable event settings',async()=>{
    assert.equal(await scalar("select count(*)::integer from public.notification_setting where left(event_key,3) in ('sb_','rw_')"),21);
    assert.equal(await scalar("select count(*)::integer from information_schema.columns where table_schema='public' and table_name='notification'"),14);
    for(const role of ['anon','authenticated','service_role']) {
      assert.equal(await scalar("select has_schema_privilege($1,'smart_bin_notification_private','USAGE')",[role]),false,role);
      if(role!=='service_role') assert.equal(await scalar("select has_table_privilege($1,'public.notification','INSERT,UPDATE,DELETE')",[role]),false,role);
    }
  });
  await test('events deduplicate per recipient and settings take effect without overwriting other settings',async()=>{
    await emit();await emit();assert.equal((await rows('sb_bin_full')).length,1);
    await q("update public.notification_setting set enabled=false where event_key='sb_bin_full'");
    await emit('sb_bin_full',admin,'second');assert.equal((await rows('sb_bin_full')).length,1);
  });
  await test('recipient role and active status are enforced',async()=>{
    await emit('sb_bin_full',customer);await emit('sb_bin_full',collector);assert.equal((await rows('sb_bin_full')).length,0);
    await q("update public.profiles set status='inactive' where id=$1",[admin]);await emit();assert.equal((await rows('sb_bin_full')).length,0);
  });
  await test('fill band transitions alert once, direct jumps emit full only, recovery can start another episode',async()=>{
    await q('update public.smart_bin set fill_level=75 where bin_code=$1',[bin]);await monitor();await monitor();
    assert.equal((await rows('sb_bin_almost_full')).length,1);
    await q('update public.smart_bin set fill_level=78 where bin_code=$1',[bin]);assert.equal((await rows('sb_bin_almost_full')).length,1);
    await q('update public.smart_bin set fill_level=95 where bin_code=$1',[bin]);assert.equal((await rows('sb_bin_full')).length,1);
    await q('update public.smart_bin set fill_level=0 where bin_code=$1',[bin]);assert.equal((await rows('sb_bin_space')).length,1);
    await q('update public.smart_bin set fill_level=95 where bin_code=$1',[bin]);assert.equal((await rows('sb_bin_full')).length,2);
  });
  await test('never-connected bins do not generate disconnect alerts; first contact and reconnect are tracked',async()=>{
    await monitor();assert.equal((await rows('sb_bin_disconnected')).length,0);
    await q("insert into smart_bin_private.device(bin_code,label,secret_hash,last_seen_at) values($1,'Fixture',decode(repeat('00',32),'hex'),now())",[bin]);
    assert.equal((await rows('sb_bin_connected')).length,1);
    await q("update smart_bin_private.device set last_seen_at=now()-interval '2 minutes' where bin_code=$1",[bin]);
    await monitor();assert.equal((await rows('sb_bin_disconnected')).length,1);await monitor();assert.equal((await rows('sb_bin_disconnected')).length,1);
    await q('update smart_bin_private.device set last_seen_at=now() where bin_code=$1',[bin]);assert.equal((await rows('sb_bin_connected')).length,2);
  });
  await test('archived bins are excluded from connection and capacity alerts',async()=>{
    await q("update public.smart_bin set archived_at=now(),status='unavailable',fill_level=95 where bin_code=$1",[bin]);
    await monitor();
    assert.equal((await rows('sb_bin_full')).length,0);assert.equal((await rows('sb_bin_disconnected')).length,0);
  });
  await test('real demo acceptance produces exactly one outcome and one factual credit notification on retries',async()=>{
    const args=await pending();await actor(customer);
    await rpc('smart_bin_demo_step',{p_action:'result',p_result:'accepted',...args});
    await rpc('smart_bin_demo_step',{p_action:'result',p_result:'accepted',...args});
    const accepted=await rows('sb_disposal_accepted'),earned=await rows('rw_points_earned');
    assert.equal(accepted.length,1);assert.equal(earned.length,1);assert.match(earned[0].title,/Demo: 10 points/);
    assert.equal(accepted[0].related_id,args.p_disposal_id);assert.equal(accepted[0].related_code,bin);
    assert.equal(earned[0].recipient_id,customer);
    assert.equal(await scalar("select count(*)::integer from public.notification_email_delivery d join public.notification n using(notification_id) where left(n.event_key,3) in ('sb_','rw_')"),0);
  });
  await test('rejection sends an outcome without an earned-points claim',async()=>{
    const args=await pending();await actor(customer);await rpc('smart_bin_demo_step',{p_action:'result',p_result:'rejected',...args,p_rule_id:null});
    assert.equal((await rows('sb_disposal_rejected')).length,1);assert.equal((await rows('rw_points_earned')).length,0);
  });
  await test('voucher redemption and stock exhaustion create distinct customer/admin alerts without email',async()=>{
    const id=await voucher();assert.equal((await rows('rw_voucher_redeemed')).length,1);
    assert.equal((await rows('rw_voucher_stock')).length,1);
    assert.equal((await rows('rw_voucher_redeemed'))[0].related_id,id);
  });
  await test('expiring and expired reminders are each sent once and ignore used vouchers',async()=>{
    const id=await voucher();await actor();await q("update public.reward_redemption set expires_at=now()+interval '2 days' where redemption_id=$1",[id]);
    await monitor();await monitor();assert.equal((await rows('rw_voucher_expiring')).length,1);
    await q("update smart_bin_notification_private.runtime set started_at=now()-interval '10 days'");
    await q("update public.reward_redemption set issued_at=now()-interval '5 days',expires_at=now()-interval '1 day' where redemption_id=$1",[id]);
    await monitor();await monitor();assert.equal((await rows('rw_voucher_expired')).length,1);
    await q("update public.reward_redemption set redemption_status='used',used_at=now() where redemption_id=$1",[id]);
    assert.equal((await rows('rw_voucher_used')).length,1);
    await q("update public.reward_redemption set redemption_status='issued',used_at=null where redemption_id=$1",[id]);
    assert.equal((await rows('rw_voucher_restored')).length,1);
  });
  await test('customers can sync only their reminders and cannot use private emit or monitor',async()=>{
    for(const user of [customer,admin]) {await actor(user);await rpc('sync_smart_bin_notifications',{});}
    for(const [user,role] of [[collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(user,role);await rejects(()=>rpc('sync_smart_bin_notifications',{}),/required|permission denied/);
    }
    await actor(customer);await rejects(()=>scalar('select smart_bin_notification_private.monitor()'),/permission denied/);
  });
  await test('notification ownership and mark-read enforce recipient boundaries',async()=>{
    await emit();await actor(customer);assert.equal(await scalar("select count(*)::integer from public.notification where event_key='sb_bin_full'"),0);
    await rpc('mark_notifications_read',{});await actor();assert.equal((await rows('sb_bin_full'))[0].read_at,null);
  });
  await test('stalled deposits and missing credits alert admins once, excluding historical rows before installation',async()=>{
    const args=await pending();await actor();
    await q("update public.disposal_record set disposed_at=now()-interval '6 minutes' where disposal_id=$1",[args.p_disposal_id]);
    await monitor();assert.equal((await rows('sb_pending_disposal')).length,0);
    await q("update smart_bin_notification_private.runtime set started_at=now()-interval '1 day'");
    await monitor();await monitor();assert.equal((await rows('sb_pending_disposal')).length,1);
    await q("update public.disposal_record set disposal_status='accepted',item_type='usb_cable',verified_at=now()-interval '6 minutes' where disposal_id=$1",[args.p_disposal_id]);
    await monitor();await monitor();assert.equal((await rows('sb_reward_missing')).length,1);
  });
  await test('reviewed results and missing-deposit timeouts send factual notifications without awarding points',async()=>{
    const args=await pending();await actor();
    await q("update public.disposal_record set disposal_status='reviewed' where disposal_id=$1",[args.p_disposal_id]);
    assert.equal((await rows('sb_disposal_reviewed')).length,1);
    await q("update public.qr_code_session set failure_reason='no_disposal_event' where qr_session_id=$1",[args.p_session_id]);
    assert.equal((await rows('sb_deposit_missing')).length,1);
    assert.equal((await rows('rw_points_earned')).length,0);
  });
  await test('real reward corrections and tier changes notify without legacy import spam',async()=>{
    await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'legacy_opening_balance',100,'adjust',$2,'Fixture',0)",[aid,randomUUID()]);
    assert.equal((await rows('rw_points_corrected')).length,0);
    await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'admin_adjustment',10,'adjust',$2,'Fixture',0)",[aid,randomUUID()]);
    assert.equal((await rows('rw_points_corrected')).length,1);
    await q("update public.reward_account set tier_level='silver' where reward_account_id=$1",[aid]);
    assert.equal((await rows('rw_tier_changed')).length,1);assert.match((await rows('rw_tier_changed'))[0].body,/Silver/);
  });
  await test('disabling an outcome does not disable the real wallet credit or its separate notification',async()=>{
    const args=await pending();await actor();await q("update public.notification_setting set enabled=false where event_key='sb_disposal_accepted'");
    await actor(customer);await rpc('smart_bin_demo_step',{p_action:'result',p_result:'accepted',...args});
    assert.equal((await rows('sb_disposal_accepted')).length,0);assert.equal((await rows('rw_points_earned')).length,1);
  });
  await test('notification failures do not roll back a genuine disposal and reward',async()=>{
    const args=await pending();await actor();
    await db.exec("create function public.qa_fail_sb_notice() returns trigger language plpgsql as $$ begin if left(new.event_key,3) in ('sb_','rw_') then raise exception 'Fixture notification failure'; end if; return new; end $$; create trigger qa_fail_sb_notice before insert on public.notification for each row execute function public.qa_fail_sb_notice();");
    await actor(customer);await rpc('smart_bin_demo_step',{p_action:'result',p_result:'accepted',...args});
    await actor();assert.equal(await scalar('select disposal_status from public.disposal_record where disposal_id=$1',[args.p_disposal_id]),'accepted');
    assert.equal(await scalar('select total_points from public.reward_account where reward_account_id=$1',[aid]),10);
  });
  await test('new in-app events do not disturb email queuing for existing collection events',async()=>{
    await actor();await scalar("select private.notify($1,'booking_confirmed','Pickup confirmed','Fixture delivery',null,null,'legacy-email-fixture')",[customer]);
    assert.equal(await scalar("select count(*)::integer from public.notification_email_delivery d join public.notification n using(notification_id) where n.dedupe_key='legacy-email-fixture'"),1);
  });
  await test('background schedule uses one private monitor job and rejects replacing an unexpected existing job',async()=>{
    await db.exec("create schema cron; create table cron.job(jobname text,schedule text,command text); create function cron.schedule(text,text,text) returns bigint language sql as $$ insert into cron.job values($1,$2,$3) returning 1::bigint $$;");
    const schedule=migration.match(/do \$\$ begin\s+if to_regprocedure\('cron.schedule[\s\S]*?end \$\$;/)[0];
    await db.exec(schedule);const job=(await q('select * from cron.job'))[0];
    assert.equal(job.jobname,'ecocycle-smart-bin-notifications');assert.equal(job.schedule,'* * * * *');
    assert.equal(job.command,'select smart_bin_notification_private.monitor()');
    await rejects(()=>db.exec(schedule),/already exists/);
  });
  await test('deployment verification is backend read-only and exposes metadata without emitting alerts',async()=>{
    const before=await scalar('select count(*)::integer from public.notification');
    const result=await db.exec(await readFile(new URL('tool/qa/smart_bin_notifications_verify.sql',root),'utf8'));
    const row=result.flatMap(r=>r.rows??[]).find(r=>r.smart_bin_notification_verification)?.smart_bin_notification_verification;
    assert.equal(row.read_only,'on');assert.equal(row.new_settings.length,21);assert.equal(row.new_functions.length,14);
    assert.equal(row.notification_columns.length,14);
    assert.equal(await scalar('select count(*)::integer from public.notification'),before);
  });
}
