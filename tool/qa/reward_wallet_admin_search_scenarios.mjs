import {readFile} from 'node:fs/promises';
import {randomUUID} from 'node:crypto';
import assert from 'node:assert/strict';

export async function walletSearchScenarios({db,q,scalar,actor,rejects,test,root,ids}) {
  const before=await q('select * from public.reward_account order by reward_account_id');
  const ledger=await q('select * from public.reward_transaction order by reward_transaction_id');
  const oldFunction=await scalar("select pg_get_functiondef('public.admin_reward_accounts(uuid,integer)'::regprocedure)");
  await db.exec(await readFile(new URL('supabase/reward_wallet_admin_search_20261118.sql',root),'utf8'));
  await test('wallet search installation retains all balances, ledger rows and the original RPC',async()=>{
    assert.deepEqual(await q('select * from public.reward_account order by reward_account_id'),before);
    assert.deepEqual(await q('select * from public.reward_transaction order by reward_transaction_id'),ledger);
    assert.equal(await scalar("select pg_get_functiondef('public.admin_reward_accounts(uuid,integer)'::regprocedure)"),oldFunction);
  });
  const search=(term=null,after=null,limit=5)=>scalar('select public.admin_search_reward_accounts($1,$2,$3)',[term,after,limit]);
  async function customers(count=13) {
    for(let i=0;i<count;i++) {
      const id=randomUUID();
      await q("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())",[id,`walletpage${i}@qa.invalid`]);
      await q("update public.profiles set display_name=$2 where id=$1",[id,`Wallet page customer ${i}`]);
    }
  }
  await test('wallet search denies anonymous, customer, collector and inactive administrators',async()=>{
    await actor(null,'anon'); await rejects(()=>search(),/permission denied/);
    for(const who of [ids.a,ids.collector]) {await actor(who);await rejects(()=>search(),/Administrator required/);}
    await actor();await q("update public.profiles set role='admin',status='inactive' where id=$1",[ids.inactive]);
    await actor(ids.inactive);await rejects(()=>search(),/Administrator required/);
    await actor();await q("update public.profiles set role='admin',status='inactive',deleted_at=now() where id=$1",[ids.deleted]);
    await actor(ids.deleted);await rejects(()=>search(),/Administrator required/);
  });
  await test('wallet search filters the full list by case-insensitive name and email',async()=>{
    await customers();await actor(ids.admin);
    const byName=await search('  WALLET PAGE CUSTOMER 12  ');
    assert.equal(byName.length,1);assert.equal(byName[0].display_name,'Wallet page customer 12');
    const byEmail=await search('WALLETPAGE11@QA.INVALID');
    assert.equal(byEmail.length,1);assert.equal(byEmail[0].display_name,'Wallet page customer 11');
    for(const field of ['reward_account_id','customer_id','total_points','tier_level','updated_at']) assert.ok(field in byEmail[0]);
    assert.ok(!('email' in byEmail[0]));assert.ok(!('password_hash' in byEmail[0]));
  });
  await test('wallet search pages five visible rows with one lookahead, without skips or duplicates',async()=>{
    await customers();await actor(ids.admin);
    const first=await search('wallet page customer');assert.equal(first.length,6);
    const second=await search('wallet page customer',first[4].reward_account_id);assert.equal(second.length,6);
    const third=await search('wallet page customer',second[4].reward_account_id);assert.equal(third.length,3);
    const all=[...first.slice(0,5),...second.slice(0,5),...third].map(r=>r.reward_account_id);
    assert.equal(new Set(all).size,13);assert.deepEqual(all,[...all].sort());
    assert.deepEqual(await search('wallet page customer'),first);
    assert.deepEqual(await search('wallet page customer',first[4].reward_account_id),second);
  });
  await test('wallet search treats wildcards and SQL-like strings as literal text',async()=>{
    await customers(1);await q("update public.profiles set display_name='Literal %_ sample' where email='walletpage0@qa.invalid'");
    await actor(ids.admin);
    assert.equal((await search('%_')).length,1);
    assert.deepEqual(await search("' OR 1=1 --"),[]);
    assert.deepEqual(await search('no such customer'),[]);
    assert.deepEqual(await search(null),await search('   '));
  });
  await test('wallet search rejects invalid limits and oversized input without changing rewards',async()=>{
    await actor(ids.admin);
    for(const limit of [null,0,-1,51]) await rejects(()=>search('',null,limit),/Invalid wallet/);
    await rejects(()=>search('x'.repeat(201)),/Invalid wallet/);
    await actor();
    assert.deepEqual(await q('select * from public.reward_account order by reward_account_id'),before);
    assert.deepEqual(await q('select * from public.reward_transaction order by reward_transaction_id'),ledger);
  });
}
