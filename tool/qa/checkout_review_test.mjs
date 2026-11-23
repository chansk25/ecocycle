import assert from 'node:assert/strict';
import {test} from 'node:test';
import {reviewCheckout} from '../../supabase/functions/_shared/checkout_review.ts';

const checkout='checkout-fixture';
const key='sk_test_fixture';
const session={id:'cs_test_original',status:'complete',payment_status:'paid',amount_total:119400,currency:'myr',
  client_reference_id:checkout,metadata:{checkout_id:checkout},payment_intent:'pi_test_original'};
const now=Math.floor(Date.now()/1000);
function attempt(age,expiresIn){
  return {state:'creating',created_at:new Date((now-age)*1000).toISOString(),submitted_at:new Date((now-age)*1000).toISOString(),
    stripe_context:'acct_fixture/test',cents:119400,form:'expires_at='+(now+expiresIn)+'&currency=myr'};
}
function fixture(t,row,reply,release='expired'){
  const calls=[];
  const db={async rpc(name,args){calls.push({name,args});return {data:name==='marketplace_review_submission'?row:release};}};
  t.mock.method(globalThis,'fetch',async(input,options)=>{
    const url=new URL(input);
    if(url.pathname==='/v1/account')return Response.json({id:'acct_fixture'});
    return reply(url,options);
  });
  return {calls,check:(supplied)=>reviewCheckout(db,key,checkout,supplied)};
}
test('lost reply: find paid session on next Stripe page and reconcile the verified net amount',async t=>{
  const f=fixture(t,attempt(200,1800),(url)=>Response.json(url.pathname.endsWith(session.id)?session:
    url.searchParams.has('starting_after')?{has_more:false,data:[session]}:{has_more:true,data:[{id:'cs_previous'}]}));
  assert.equal(await f.check(),'paid');
  assert.equal(f.calls[1].args.p_amount_cents,119400);
  assert.equal(f.calls[1].args.p_transaction_ref,session.payment_intent);
});
test('supplied session with a different checkout, amount or currency cannot be applied',async t=>{
  let actual=session;
  const f=fixture(t,attempt(200,1800),()=>Response.json(actual));
  for(const changed of [{client_reference_id:'other'},{amount_total:119900},{currency:'usd'}]){
    actual={...session,...changed};
    await assert.rejects(()=>f.check(session.id));
  }
  assert.ok(f.calls.every(call=>call.name==='marketplace_review_submission'));
});
test('legacy no-match and incomplete Stripe listings retain stock',async t=>{
  let complete=true;
  const f=fixture(t,{...attempt(5000,-3000),form:null},()=>complete?Response.json({data:[],has_more:false}):Response.json({error:'offline'},{status:503}));
  assert.equal(await f.check(),'needs_evidence');complete=false;await assert.rejects(()=>f.check(),/lookup failed/);
  assert.ok(f.calls.every(call=>call.name==='marketplace_review_submission'));
});
test('different Stripe account cannot release an old checkout',async t=>{
  const f=fixture(t,{...attempt(5000,-3000),stripe_context:'acct_other/test'},()=>assert.fail('Unexpected lookup'));
  await assert.rejects(()=>f.check(),/account/);assert.equal(f.calls.length,1);
});
for(const latest of ['expired','paid','processing']){
  test('expired original submission uses locked recheck; latest state '+latest,async t=>{
    const row=attempt(5000,-3000);
    const f=fixture(t,row,()=>Response.json({data:[],has_more:false}),latest);
    assert.equal(await f.check(),latest);assert.equal(f.calls[1].name,'marketplace_release_unmatched_submission');
    assert.equal(f.calls[1].args.p_submitted_at,row.submitted_at);
  });
}
test('replay uses the same form and key and reattaches only the verified session',async t=>{
  const row=attempt(130,1900);
  const f=fixture(t,row,(url,options)=>{
    if(options.method==='POST'){
      assert.equal(options.headers['Idempotency-Key'],'ecocycle-checkout-'+checkout);
      assert.equal(options.body.toString(),row.form);return Response.json({id:session.id});
    }
    return Response.json(url.pathname.endsWith(session.id)?{...session,status:'open',payment_status:'unpaid'}:{data:[],has_more:false});
  });
  assert.equal(await f.check(),'open');
  assert.equal(f.calls[1].name,'marketplace_attach_stripe_session');
});
