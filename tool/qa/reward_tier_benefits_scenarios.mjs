import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function tierBenefitScenarios({db,q,scalar,actor,rejects,test,root,ids,voucherCheckout}) {
  await actor();
  const business=()=>q("select jsonb_build_object('wallets',(select jsonb_agg(to_jsonb(a) order by reward_account_id) from public.reward_account a),'ledger',(select jsonb_agg(to_jsonb(t) order by reward_transaction_id) from public.reward_transaction t),'offers',(select jsonb_agg(to_jsonb(o) order by offer_id) from public.reward_offer o),'vouchers',(select jsonb_agg(to_jsonb(r) order by redemption_id) from public.reward_redemption r)) as data");
  const saved=await business();
  await db.exec(await readFile(new URL('supabase/reward_tier_benefits_20261121.sql',root),'utf8'));
  assert.deepEqual(await business(),saved);
  const checks=(await q(await readFile(new URL('tool/qa/reward_tier_benefits_verify.sql',root),'utf8')))[0];
  assert.ok(Object.values(checks).every(v=>v===true),JSON.stringify(checks));
  const rpc=(name,args={})=>scalar(`select public.${name}(${Object.keys(args).map((k,i)=>`${k}=>$${i+1}`).join(',')})`,Object.values(args));
  const inspect=async(sql,args=[])=>{const role=await scalar('select current_user');await db.exec('reset role');try{return await q(sql,args);}finally{if(role!=='postgres')await db.exec(`set role ${role}`);}};
  const one=async(sql,args=[])=>Object.values((await inspect(sql,args))[0])[0];
  const policy=()=>rpc('admin_get_reward_tier_benefits');
  const update=async(silver,gold,revision=1)=>rpc('admin_save_reward_tier_benefits',{p_silver_percent:silver,p_gold_percent:gold,p_expected_revision:revision});
  async function customer(earned=0,available=null) {
    await actor();const user=randomUUID();
    await q('insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())',[user,`${user}@example.invalid`]);
    const account=await scalar('select reward_account_id from public.reward_account join public.customer using(customer_id) where user_id=$1',[user]);
    if(earned>0) {
      const rule=await scalar("insert into public.reward_rule(rule_key,version,source_type,item_category,base_points,max_points,effective_from,created_by) values($1,1,'home_collection','tier_benefit_fixture',1,1,now(),$2) returning rule_id",[randomUUID(),ids.admin]);
      // Isolated trusted ledger fixture representing qualifying earnings. No app
      // earning adapter, live customer or production points are created here.
      await q("insert into public.reward_transaction(reward_account_id,source_type,source_id,points,transaction_type,idempotency_key,rule_id,balance_after) values($1,'home_collection',$2,$3,'earn',$4,$5,0)",[account,randomUUID(),earned,randomUUID(),rule]);
    }
    const difference=(available??earned)-earned;
    if(difference!==0) await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,actor_user_id,balance_after) values($1,'admin_adjustment',$2,'adjust',$3,'Local fixture only',$4,0)",[account,difference,randomUUID(),ids.admin]);
    await actor(user);return {user,account};
  }
  async function offer(cost=300,stock=10) {
    await actor(ids.admin);
    const id=await rpc('admin_save_reward_offer',{p_offer:JSON.stringify({offer_key:randomUUID(),title:'Benefit test voucher',points_cost:cost,discount_cents:500,minimum_spend_cents:700,validity_days:30,stock_limit:stock,terms:'Original voucher terms'})});
    await rpc('admin_publish_reward_offer',{p_offer_id:id,p_active:true});return id;
  }
  const quote=async id=>(await rpc('get_reward_catalogue')).find(o=>o.offer_id===id).benefit_quote;
  const redeem=(id,price,key=randomUUID())=>rpc('redeem_reward_offer_with_benefit',{p_offer_id:id,p_key:key,p_expected_points:price.points_cost,p_expected_revision:price.policy_revision,p_expected_tier:price.tier_level});

  await test('tier benefit policy has six private attributes and defaults 5/10',async()=>{
    await actor(ids.admin);const p=await policy();assert.equal(Object.keys(p).length,6);assert.equal(p.silver_percent,5);assert.equal(p.gold_percent,10);assert.equal(p.revision,1);assert.equal(p.policy_id,true);assert.equal(p.updated_by,null);
    await actor();assert.equal(await scalar("select relrowsecurity from pg_class where oid='reward_private.tier_benefit_policy'::regclass"),true);
  });
  for(const [earned,tier,cost] of [[0,'basic',300],[499,'basic',300],[500,'silver',285],[1999,'silver',285],[2000,'gold',270]]) {
    await test(`qualifying earnings ${earned} use ${tier} voucher cost ${cost}`,async()=>{
      const id=await offer();await customer(earned,3000);const p=await quote(id);
      assert.equal(p.tier_level,tier);assert.equal(p.points_cost,cost);assert.equal(p.base_points_cost,300);
      const wallet=await rpc('get_reward_wallet');const entitlement=await redeem(id,p);
      assert.equal((await rpc('get_reward_wallet')).total_points,wallet.total_points-cost);
      assert.equal((await rpc('get_reward_wallet')).tier_level,tier);
      const stored=await one('select calculation_breakdown from public.reward_transaction where source_id=$1',[entitlement]);
      assert.deepEqual(stored.benefit,p);
    });
  }
  await test('Silver can redeem at discounted affordability without lowering the level',async()=>{
    const id=await offer();await customer(500,285);await redeem(id,await quote(id));const wallet=await rpc('get_reward_wallet');
    assert.equal(wallet.total_points,0);assert.equal(wallet.tier_level,'silver');assert.equal(wallet.lifetime_earned_points,500);
  });
  await test('Gold cost rounds up and a voucher always requires at least one point',async()=>{
    const id=await offer(301);await customer(2000);assert.equal((await quote(id)).points_cost,271);
    const small=await offer(1);const user=await customer(2000);assert.equal((await quote(small)).points_cost,1);await redeem(small,await quote(small));
    assert.equal(await one('select total_points from public.reward_account where reward_account_id=$1',[user.account]),1999);
  });
  await test('large integer prices do not overflow while calculating tier savings',async()=>{
    const id=await offer(2147483647);await customer(2000);assert.equal((await quote(id)).points_cost,1932735283);
  });
  await test('administrator sees original base prices and no customer pricing projection',async()=>{
    const id=await offer();await actor(ids.admin);const result=(await rpc('get_reward_catalogue')).find(o=>o.offer_id===id);
    assert.equal(result.points_cost,300);assert.equal(Object.keys(result).length,18);assert.equal(result.benefit_quote,undefined);
  });
  await test('customers read only rates, not settings audit identities',async()=>{
    await customer();const rates=await rpc('get_reward_tier_benefits');assert.deepEqual(Object.keys(rates).sort(),['gold_percent','revision','silver_percent']);
  });
  await test('admin policy edits are audited and preserve all existing voucher and balance data',async()=>{
    await actor();const snapshot=await business();await actor(ids.admin);const p=await update(10,20);
    assert.equal(p.revision,2);assert.equal(p.updated_by,ids.admin);await actor();assert.deepEqual(await business(),snapshot);
    assert.equal(await scalar("select count(*)::int from public.audit_log where action='reward.tier_benefits_updated'"),1);
  });
  await test('invalid policy rates cannot be saved',async()=>{
    await actor(ids.admin);
    for(const [s,g] of [[-1,10],[5,51],[20,10],[51,51],[null,10],[5,null]]) await rejects(()=>update(s,g),/whole percentages/);
    assert.equal((await policy()).revision,1);
  });
  await test('stale admin revisions cannot overwrite another change and no-op edits do not create audits',async()=>{
    await actor(ids.admin);await update(5,10);assert.equal((await policy()).revision,1);
    await update(10,20);await rejects(()=>update(15,25),/Level benefits changed/);
    assert.equal((await policy()).silver_percent,10);
  });
  await test('a stale point-cost quote does not charge the customer',async()=>{
    const id=await offer();const user=await customer(500);const old=await quote(id);
    await actor(ids.admin);await update(10,20);await actor(user.user);
    await rejects(()=>redeem(id,old),/Voucher point cost changed/);assert.equal((await rpc('get_reward_wallet')).total_points,500);
    const fresh=await quote(id);assert.equal(fresh.points_cost,270);await redeem(id,fresh);assert.equal((await rpc('get_reward_wallet')).total_points,230);
  });
  await test('a client cannot claim Gold pricing for a Basic account',async()=>{
    const id=await offer();await customer(0,1000);const p=await quote(id);
    await rejects(()=>redeem(id,{...p,points_cost:270,tier_level:'gold'}),/Voucher point cost changed/);
    assert.equal((await rpc('get_reward_wallet')).total_points,1000);
  });
  await test('reducing a benefit cannot charge a higher price without renewed confirmation',async()=>{
    const id=await offer();const user=await customer(500),old=await quote(id);
    await actor(ids.admin);await update(0,0);await actor(user.user);
    await rejects(()=>redeem(id,old),/Voucher point cost changed/);assert.equal((await rpc('get_reward_wallet')).total_points,500);
    const fresh=await quote(id);assert.equal(fresh.points_cost,300);await redeem(id,fresh);assert.equal((await rpc('get_reward_wallet')).total_points,200);
  });
  await test('reversing qualifying earnings updates the benefit tier without relying on available points',async()=>{
    const id=await offer();const user=await customer(2000);assert.equal((await quote(id)).points_cost,270);
    await actor();const movement=await scalar("select reward_transaction_id from public.reward_transaction where reward_account_id=$1 and transaction_type='earn'",[user.account]);
    await scalar('select reward_private.reverse_movement($1,$2,$3)',[movement,randomUUID(),'Local fixture reversal']);
    await actor(user.user);assert.equal((await quote(id)).tier_level,'basic');assert.equal((await quote(id)).points_cost,300);
  });
  await test('zero rates disable savings and maximum rates still use positive whole costs',async()=>{
    const id=await offer(1);const user=await customer(2000);
    await actor(ids.admin);await update(0,0);await actor(user.user);assert.equal((await quote(id)).discount_percent,0);
    await actor(ids.admin);await update(50,50,2);await actor(user.user);assert.equal((await quote(id)).points_cost,1);
  });
  await test('insufficient points and exhausted stock cannot partially issue or debit',async()=>{
    const id=await offer(300,1);const first=await customer(2000,269);
    await rejects(async()=>redeem(id,await quote(id)),/Not enough reward points/);
    assert.equal((await rpc('get_reward_wallet')).total_points,269);
    await actor();await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'admin_adjustment',1,'adjust',$2,'Fixture only',0)",[first.account,randomUUID()]);
    await actor(first.user);await redeem(id,await quote(id));
    await customer(2000);await rejects(()=>redeem(id,{base_points_cost:300,points_cost:270,tier_level:'gold',policy_revision:1}),/Voucher is unavailable/);
    assert.equal((await rpc('get_reward_wallet')).total_points,2000);
  });
  await test('redemption retries preserve original tier savings after policy and offer changes',async()=>{
    const id=await offer();const user=await customer(500),p=await quote(id),key=randomUUID(),entitlement=await redeem(id,p,key);
    await actor(ids.admin);await update(10,20);await rpc('admin_publish_reward_offer',{p_offer_id:id,p_active:false});
    await actor(user.user);assert.equal(await redeem(id,p,key),entitlement);assert.equal((await rpc('get_reward_wallet')).total_points,215);
    const breakdown=await one('select calculation_breakdown from public.reward_transaction where source_id=$1',[entitlement]);assert.equal(breakdown.benefit.policy_revision,1);assert.equal(breakdown.benefit.points_cost,285);
    assert.equal(await one('select redeemed_count from public.reward_offer where offer_id=$1',[id]),1);
  });
  await test('legacy and new redemption endpoints share one idempotent movement',async()=>{
    const id=await offer();await customer(500);const p=await quote(id),key=randomUUID();
    const entitlement=await rpc('redeem_reward_offer',{p_offer_id:id,p_key:key});assert.equal(await redeem(id,p,key),entitlement);
    assert.equal((await rpc('get_reward_wallet')).total_points,215);
  });
  await test('another customer cannot reuse a completed redemption key',async()=>{
    const id=await offer();await customer(500);const key=randomUUID();await redeem(id,await quote(id),key);
    await customer(500);await rejects(async()=>redeem(id,await quote(id),key),/Conflicting redemption retry/);
    assert.equal((await rpc('get_reward_wallet')).total_points,500);
  });
  await test('customer vouchers keep original cash terms after benefit edits',async()=>{
    const id=await offer();const user=await customer(2000);await redeem(id,await quote(id));
    const before=await rpc('get_my_reward_vouchers');await actor(ids.admin);await update(10,20);await actor(user.user);
    assert.deepEqual(await rpc('get_my_reward_vouchers'),before);assert.equal(before[0].offer.discount_cents,500);assert.equal(before[0].offer.minimum_spend_cents,700);
  });
  await test('private policy and helpers cannot be accessed directly by API roles',async()=>{
    for(const [id,role] of [[ids.a,'authenticated'],[ids.admin,'authenticated'],[null,'anon'],[null,'service_role']]) {
      await actor(id,role);await rejects(()=>q('select * from reward_private.tier_benefit_policy'),/permission denied/);
      await rejects(()=>q('select reward_private.voucher_benefit_quote(null,300)'),/permission denied/);
    }
  });
  await test('customers and non-admin staff cannot edit benefits',async()=>{
    for(const id of [ids.a,ids.collector,ids.inactive,ids.deleted]) {await actor(id);await rejects(()=>update(10,20),/Administrator required/);}
  });
  await test('inactive administrators cannot change benefits and collectors cannot read customer rates',async()=>{
    await actor(ids.collector);await rejects(()=>rpc('get_reward_tier_benefits'),/Active customer or administrator/);
    await actor();await q("update public.profiles set status='inactive' where id=$1",[ids.admin]);await actor(ids.admin);
    await rejects(()=>update(10,20),/Administrator required/);
  });
  await test('anonymous and service-role requests cannot use benefit APIs',async()=>{
    for(const role of ['anon','service_role']) {await actor(null,role);await rejects(()=>rpc('get_reward_tier_benefits'),/permission denied/);await rejects(()=>update(10,20),/permission denied/);}
  });
  await test('Marketplace voucher checkout still uses the original RM discount and cancellation behavior',async()=>{
    const {checkout,entitlement}=await voucherCheckout();
    await scalar('select public.marketplace_apply_reward_voucher($1,$2,$3,$4)',[checkout,ids.a,entitlement,79500]);
    await scalar('select public.marketplace_release_checkout($1)',[checkout]);
    await actor();assert.equal(await scalar('select redemption_status from public.reward_redemption where redemption_id=$1',[entitlement]),'issued');
  });
}
