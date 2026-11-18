import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function offerAdminScenarios({db,q,scalar,actor,rejects,test,root,ids,aa,voucherCheckout}) {
  const before=await q('select to_jsonb(o) as row from public.reward_offer o order by offer_id');
  const ledger=await q('select * from public.reward_transaction order by reward_transaction_id');
  const wallet=await q('select * from public.reward_account order by reward_account_id');
  await db.exec(await readFile(new URL('supabase/reward_offer_admin_actions_20261118.sql',root),'utf8'));
  assert.deepEqual(await q("select to_jsonb(o)-'deleted_at' as row from public.reward_offer o order by offer_id"),before);
  assert.deepEqual(await q('select * from public.reward_transaction order by reward_transaction_id'),ledger);
  assert.deepEqual(await q('select * from public.reward_account order by reward_account_id'),wallet);
  const data=(extra={})=>({offer_key:'qa-voucher',title:'QA voucher',points_cost:500,discount_cents:500,minimum_spend_cents:700,validity_days:30,stock_limit:10,terms:'Original terms',...extra});
  const rpc=(name,args={})=>scalar(`select public.${name}(${Object.keys(args).map((k,i)=>`${k}=>$${i+1}`).join(',')})`,Object.values(args));
  const row=async id=>{await actor();const value=await scalar('select to_jsonb(o) from public.reward_offer o where offer_id=$1',[id]);await actor(ids.admin);return value;};
  const list=()=>rpc('get_reward_catalogue');
  const save=(o,extra={})=>rpc('admin_save_reward_offer',{p_offer:JSON.stringify(data(extra)),p_offer_id:o.offer_id,p_expected:JSON.stringify(o)});
  const state=(o,active)=>rpc('admin_change_reward_offer_state',{p_offer_id:o.offer_id,p_active:active,p_expected:JSON.stringify(o)});
  const remove=o=>rpc('admin_delete_reward_offer',{p_offer_id:o.offer_id,p_expected:JSON.stringify(o)});
  async function create(active=false) {
    await actor(ids.admin); const id=await rpc('admin_save_reward_offer',{p_offer:JSON.stringify(data())});
    if(active) await state(await row(id),true);
    return row(id);
  }
  async function redeem(o) {
    await actor();
    await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'legacy_opening_balance',2000,'adjust',$2,'Fixture only',0)",[aa,randomUUID()]);
    await actor(ids.a); const id=await rpc('redeem_reward_offer',{p_offer_id:o.offer_id,p_key:randomUUID()});
    await actor(ids.admin); return id;
  }
  await test('voucher migration adds only one nullable attribute and retains all 17 approved fields',async()=>{
    assert.equal(await scalar("select count(*)::integer from information_schema.columns where table_schema='public' and table_name='reward_offer'"),18);
    for(const role of ['anon','authenticated','service_role']) assert.equal(await scalar("select has_table_privilege($1,'public.reward_offer','UPDATE,DELETE')",[role]),false);
  });
  await test('new voucher is inactive and publication requires an active admin',async()=>{
    const o=await create();assert.equal(o.is_active,false);assert.equal(o.created_by,ids.admin);
    await state(o,true);assert.equal((await list()).length,1);
    await actor(ids.a);assert.equal((await list()).length,1);
  });
  await test('edit retains old terms, stock and entitlement while future redemptions use new cost',async()=>{
    let o=await create(true);const redemption=await redeem(o);o=await row(o.offer_id);
    const id=await save(o,{title:'Edited voucher',points_cost:600,terms:'New terms'});
    const next=await row(id);assert.equal(next.version,2);assert.equal(next.is_active,true);assert.equal(next.redeemed_count,1);
    assert.equal((await row(o.offer_id)).terms,'Original terms');assert.equal((await row(o.offer_id)).is_active,false);
    assert.equal((await list()).length,1);assert.equal((await list())[0].offer_id,id);
    await actor(ids.a);const owned=await rpc('get_my_reward_vouchers');
    assert.equal(owned[0].redemption_id,redemption);assert.equal(owned[0].offer.points_cost,500);assert.equal(owned[0].offer.terms,'Original terms');
    const beforeSecond=(await rpc('get_reward_wallet')).total_points;
    await rpc('redeem_reward_offer',{p_offer_id:id,p_key:randomUUID()});
    assert.equal((await rpc('get_reward_wallet')).total_points,beforeSecond-600);
    await actor(ids.admin);assert.equal((await row(id)).redeemed_count,2);
    await rejects(()=>state(o,true),/changed/);
  });
  await test('unchanged edit is a no-op and inactive edits remain inactive',async()=>{
    const o=await create();assert.equal(await save(o),o.offer_id);
    const id=await save(o,{points_cost:600});assert.equal((await row(id)).is_active,false);
    assert.equal((await list()).length,1);
  });
  await test('delete stops new redemptions and preserves owned vouchers, ledger and balance',async()=>{
    let o=await create(true);const redemption=await redeem(o);o=await row(o.offer_id);
    await actor();const ledger=await q('select * from public.reward_transaction order by reward_transaction_id');
    const balances=await q('select * from public.reward_account order by reward_account_id');
    await actor(ids.admin);await remove(o);assert.equal((await list()).length,0);
    await actor(ids.a);assert.equal((await list()).length,0);const owned=await rpc('get_my_reward_vouchers');
    assert.equal(owned[0].redemption_id,redemption);assert.equal(owned[0].display_status,'issued');assert.equal(owned[0].offer.terms,'Original terms');
    await rejects(()=>rpc('redeem_reward_offer',{p_offer_id:o.offer_id,p_key:randomUUID()}),/unavailable/);
    await actor();assert.deepEqual(await q('select * from public.reward_transaction order by reward_transaction_id'),ledger);
    assert.deepEqual(await q('select * from public.reward_account order by reward_account_id'),balances);
  });
  await test('delete latest revision never exposes old revisions or permits legacy resurrection',async()=>{
    let o=await create(true);const old=o;const id=await save(o,{points_cost:600});o=await row(id);await remove(o);
    assert.equal((await list()).length,0);
    await rejects(()=>rpc('admin_publish_reward_offer',{p_offer_id:old.offer_id,p_active:true}),/changed|deleted/);
    await rejects(()=>rpc('admin_create_reward_offer',{p_offer:JSON.stringify(data())}),/already exists/);
    await rejects(()=>rpc('admin_save_reward_offer',{p_offer:JSON.stringify(data())}),/already exists/);
  });
  await test('stale or forged snapshots cannot edit, delete or publish a changed offer',async()=>{
    const o=await create();await save(o,{points_cost:600});
    await rejects(()=>save(o,{points_cost:700}),/changed/);await rejects(()=>remove(o),/changed/);await rejects(()=>state(o,true),/changed/);
    const current=(await list())[0];await rejects(()=>remove({...current,points_cost:1}),/changed/);
    await rejects(()=>rpc('admin_delete_reward_offer',{p_offer_id:current.offer_id,p_expected:null}),/Refresh/);
    await rejects(()=>remove({...current,forged:true}),/changed/);
  });
  await test('stock count carries across edits and cannot be reduced below already redeemed',async()=>{
    let o=await create(true);await redeem(o);o=await row(o.offer_id);
    await rejects(()=>save(o,{stock_limit:0}),/Stock limit/);
    const id=await save(o,{stock_limit:1,points_cost:600});await actor(ids.a);
    await rejects(()=>rpc('redeem_reward_offer',{p_offer_id:id,p_key:randomUUID()}),/unavailable/);
  });
  await test('invalid fields, zero points, fractional values, low minimums and identity changes reject atomically',async()=>{
    const o=await create(true);
    for(const extra of [{points_cost:0},{points_cost:1.5},{discount_cents:-1},{minimum_spend_cents:600},{validity_days:366},{title:''},{terms:''},{is_active:true},{offer_key:'changed'},{points_cost:'500'}]) {
      await rejects(()=>save(o,extra),/constraint|fields|whole|cannot|details/);
      assert.equal((await list())[0].offer_id,o.offer_id);
    }
    assert.equal((await row(o.offer_id)).is_active,true);
  });
  await test('deactivation keeps entitlements and rejects null publication state',async()=>{
    const o=await create(true);await rejects(()=>state(o,null),/Choose/);await state(o,false);
    assert.equal((await list())[0].is_active,false);await actor(ids.a);assert.equal((await list()).length,0);
  });
  await test('all mutation APIs deny customers, collectors, missing, inactive and service accounts',async()=>{
    const o=await create();
    for(const [id,role] of [[ids.a,'authenticated'],[ids.collector,'authenticated'],[null,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);
      await rejects(()=>save(o),/Administrator|permission denied/);await rejects(()=>remove(o),/Administrator|permission denied/);
      await rejects(()=>state(o,true),/Administrator|permission denied/);
    }
    await actor();await q("update public.profiles set status='inactive' where id=$1",[ids.admin]);
    await actor(ids.admin);await rejects(()=>remove(o),/Administrator/);
  });
  await test('physical deletion and rewriting historical or deleted versions remain blocked',async()=>{
    const o=await create();await remove(o);await actor();
    await rejects(()=>q('delete from public.reward_offer where offer_id=$1',[o.offer_id]),/retained/);
    await rejects(()=>q('update public.reward_offer set deleted_at=null where offer_id=$1',[o.offer_id]),/cannot be changed/);
    await rejects(()=>q("update public.reward_offer set title='Rewrite' where offer_id=$1",[o.offer_id]),/cannot be changed/);
  });
  await test('new APIs use empty search paths and private snapshot helper is not app-callable',async()=>{
    for(const sig of ['public.admin_save_reward_offer(jsonb,uuid,jsonb)','public.admin_change_reward_offer_state(uuid,boolean,jsonb)','public.admin_delete_reward_offer(uuid,jsonb)']) {
      const r=(await q('select prosecdef,proconfig from pg_proc where oid=$1::regprocedure',[sig]))[0];
      assert.equal(r.prosecdef,true);assert.ok(r.proconfig.includes('search_path=""'));
      for(const role of ['anon','service_role']) assert.equal(await scalar('select has_function_privilege($1,$2,\'EXECUTE\')',[role,sig]),false);
    }
    assert.equal(await scalar("select has_function_privilege('authenticated','reward_private.checked_admin_offer(uuid,jsonb)','EXECUTE')"),false);
  });
  await test('latest and deletion filters run before catalogue pagination',async()=>{
    const original=await create();await save(original,{points_cost:600});
    for(let i=0;i<24;i++) await rpc('admin_save_reward_offer',{p_offer:JSON.stringify(data({offer_key:`page-${i}`}))});
    const first=await list();assert.equal(first.length,21);
    const second=await rpc('get_reward_catalogue',{p_after:first[19].offer_id});
    const visible=[...first.slice(0,20),...second];
    assert.equal(visible.length,25);assert.equal(new Set(visible.map(o=>o.offer_key)).size,25);
    const target=visible.find(o=>o.offer_key==='qa-voucher');await remove(target);
    assert.equal((await list()).some(o=>o.offer_key==='qa-voucher'),false);
  });
  await test('owned voucher uses original discount through payment and refund after edit and delete',async()=>{
    const {checkout,entitlement}=await voucherCheckout();await actor();
    const offerId=await scalar('select offer_id from public.reward_redemption where redemption_id=$1',[entitlement]);
    const o=await row(offerId);
    const id=await save(o,{offer_key:o.offer_key,discount_cents:1000,minimum_spend_cents:1200,terms:'New terms'});
    await remove(await row(id));
    await actor(null,'service_role');
    await rpc('marketplace_apply_reward_voucher',{p_checkout_id:checkout,p_customer_user_id:ids.a,p_redemption_id:entitlement,p_expected_total_cents:79500});
    await scalar('select public.marketplace_attach_stripe_session($1,$2)',[checkout,`cs_${checkout}`]);
    const order=await scalar('select public.marketplace_complete_checkout($1,$2,$3,$4,$5)',[checkout,`cs_${checkout}`,79500,'myr',`pi_${checkout}`]);
    await actor();assert.equal(await scalar('select discount_cents from public.orders where order_id=$1',[order]),500);
    await actor(ids.admin);const ret=await scalar('select public.admin_cancel_marketplace_order($1,$2)',[order,'Fixture refund after catalogue deletion']);
    await actor(null,'service_role');await scalar('select public.marketplace_prepare_refund($1,$2,$3)',[ret,ids.admin,`pi_${checkout}`]);
    await scalar('select public.marketplace_apply_refund($1,$2,$3,$4,$5,$6)',[ret,`re_${ret}`,`pi_${checkout}`,79500,'myr','succeeded']);
    await actor(ids.a);const owned=await rpc('get_my_reward_vouchers');
    assert.equal(owned[0].display_status,'issued');assert.equal(owned[0].offer.discount_cents,500);
  });
}
