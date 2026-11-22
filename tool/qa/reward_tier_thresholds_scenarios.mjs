import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function tierThresholdScenarios({db,q,scalar,actor,rejects,test,root,ids}) {
  const migration=await readFile(new URL('supabase/reward_tier_thresholds_20261121.sql',root),'utf8');
  const rpc=(name,args={})=>scalar(`select public.${name}(${Object.keys(args).map((k,i)=>`${k}=>$${i+1}`).join(',')})`,Object.values(args));
  async function customer(earned=0,available=earned) {
    await actor();const user=randomUUID();
    await q('insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())',[user,`${user}@example.invalid`]);
    const account=await scalar('select reward_account_id from public.reward_account join public.customer using(customer_id) where user_id=$1',[user]);
    const rule=await scalar("insert into public.reward_rule(rule_key,version,source_type,item_category,base_points,max_points,effective_from,created_by) values($1,1,'home_collection','threshold_fixture',1,1,now(),$2) returning rule_id",[randomUUID(),ids.admin]);
    const post=async points=>scalar("insert into public.reward_transaction(reward_account_id,source_type,source_id,points,transaction_type,idempotency_key,rule_id,balance_after) values($1,'home_collection',$2,$3,'earn',$4,$5,0) returning reward_transaction_id",[account,randomUUID(),points,randomUUID(),rule]);
    const movement=earned>0?await post(earned):null;
    if(available!==earned) await q("insert into public.reward_transaction(reward_account_id,source_type,points,transaction_type,idempotency_key,reason,balance_after) values($1,'admin_adjustment',$2,'adjust',$3,'Local fixture only',0)",[account,available-earned,randomUUID()]);
    return {user,account,movement,post};
  }
  const wallet=()=>rpc('get_reward_wallet');
  async function offer() {
    await actor(ids.admin);
    const id=await rpc('admin_save_reward_offer',{p_offer:JSON.stringify({offer_key:randomUUID(),title:'Threshold fixture',points_cost:300,discount_cents:500,minimum_spend_cents:700,validity_days:30,terms:'Fixture'})});
    await rpc('admin_publish_reward_offer',{p_offer_id:id,p_active:true});return id;
  }
  const quote=async id=>(await rpc('get_reward_catalogue')).find(o=>o.offer_id===id).benefit_quote;
  const redeem=(id,p)=>rpc('redeem_reward_offer_with_benefit',{p_offer_id:id,p_key:randomUUID(),p_expected_points:p.points_cost,p_expected_revision:p.policy_revision,p_expected_tier:p.tier_level});
  const snapshot=async()=>{
    const result={};
    for(const table of ['reward_transaction','reward_offer','reward_redemption','reward_rule']) result[table]=await q(`select to_jsonb(t) as row from public.${table} t order by to_jsonb(t)::text`);
    result.policy=await q('select * from reward_private.tier_benefit_policy');
    result.wallets=await q("select to_jsonb(a)-'tier_level'-'updated_at' as row from public.reward_account a order by reward_account_id");
    return result;
  };
  await test('threshold migration recalculates existing tiers without changing balances or business records',async()=>{
    const silver=await customer(100),gold=await customer(200);
    const before=await snapshot();
    assert.equal(await scalar('select tier_level from public.reward_account where reward_account_id=$1',[gold.account]),'basic');
    // Keep this installation inside the case's rollback transaction.
    await db.exec(migration.replace(/^begin;\r?$/m,'').replace(/^commit;\r?$/m,''));
    assert.equal(await scalar('select tier_level from public.reward_account where reward_account_id=$1',[silver.account]),'silver');
    assert.equal(await scalar('select tier_level from public.reward_account where reward_account_id=$1',[gold.account]),'gold');
    assert.deepEqual(await snapshot(),before);
  });
  // The preceding case rolls back. Install once for all current-policy cases.
  await actor();await db.exec(migration);
  await test('installed threshold definition, permissions and all wallet tiers verify',async()=>{
    const verification=await readFile(new URL('tool/qa/reward_tier_thresholds_verify.sql',root),'utf8');
    const [checks]=await q(verification);
    assert.equal(Object.keys(checks).length,3);
    assert.ok(Object.values(checks).every(value=>value===true));
  });
  for(const [earned,tier,cost] of [[0,'basic',300],[99,'basic',300],[100,'silver',285],[199,'silver',285],[200,'gold',270],[500,'gold',270]]) {
    await test(`new tier boundary ${earned} returns ${tier} and voucher cost ${cost}`,async()=>{
      const id=await offer(),person=await customer(earned,1000);await actor(person.user);
      assert.equal((await wallet()).tier_level,tier);assert.equal((await wallet()).lifetime_earned_points,earned);
      assert.equal((await quote(id)).points_cost,cost);
    });
  }
  await test('large opening or adjustment balances do not qualify for Silver or Gold',async()=>{
    const p=await customer(0,1000);await actor(p.user);
    assert.equal((await wallet()).tier_level,'basic');assert.equal((await wallet()).lifetime_earned_points,0);
  });
  await test('redeeming at Silver with 150 lifetime points preserves Silver after spending',async()=>{
    const id=await offer(),p=await customer(150,285);await actor(p.user);await redeem(id,await quote(id));
    assert.equal((await wallet()).total_points,0);assert.equal((await wallet()).tier_level,'silver');
    assert.equal((await wallet()).lifetime_earned_points,150);
  });
  await test('earning up to 200 invalidates a stale Silver quote before redemption',async()=>{
    const id=await offer(),p=await customer(150,1000);await actor(p.user);const old=await quote(id);
    await actor();await p.post(50);await actor(p.user);
    await rejects(()=>redeem(id,old),/Voucher point cost changed/);
    assert.equal((await wallet()).total_points,1050);assert.equal((await quote(id)).points_cost,270);
  });
  await test('reversals cross the new Gold and Silver boundaries and update benefits',async()=>{
    const id=await offer(),p=await customer(100);const second=await p.post(100);
    await actor(p.user);assert.equal((await quote(id)).tier_level,'gold');
    await actor();await scalar('select reward_private.reverse_movement($1,$2,$3)',[second,randomUUID(),'Fixture reversal']);
    await actor(p.user);assert.equal((await quote(id)).tier_level,'silver');
    await actor();await scalar('select reward_private.reverse_movement($1,$2,$3)',[p.movement,randomUUID(),'Fixture reversal']);
    await actor(p.user);assert.equal((await quote(id)).tier_level,'basic');
  });
  await test('tier refresh remains private to trusted backend functions',async()=>{
    for(const role of ['anon','authenticated','service_role']) {
      await actor(role==='authenticated'?ids.a:null,role);
      await rejects(()=>q('select reward_private.refresh_tier(null)'),/permission denied/);
    }
  });
}
