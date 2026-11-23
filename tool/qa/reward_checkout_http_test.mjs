import { readFile } from 'node:fs/promises';
import { stripTypeScriptTypes } from 'node:module';
import vm from 'node:vm';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { discountedLineAmounts } from '../../supabase/functions/_shared/reward_discount.ts';

test('fixed discount allocation preserves exact total and positive device lines',()=>{
  assert.deepEqual(discountedLineAmounts([100,10000],500),[1,9599]);
  assert.deepEqual(discountedLineAmounts([80000],500),[79500]);
  assert.throws(()=>discountedLineAmounts([600],500),/minimum/);
  assert.throws(()=>discountedLineAmounts([1000],-1),/Invalid/);
});
const code=stripTypeScriptTypes((await readFile(new URL('../../supabase/functions/marketplace-checkout/index.ts',import.meta.url),'utf8'))
  .replace(/^import[\s\S]*?;\r?\n/gm,''));
async function fixture({applyError=false,networkFailure=false}={}){
  let handler,form;
  const calls=[],cleanup=[];
  const db={rpc:async(name,args)=>{
    calls.push({name,args});
    if(['marketplace_reserve_reviewable_checkout','marketplace_reserve_delivery_checkout'].includes(name))return {data:'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'};
    if(name==='marketplace_apply_reward_voucher'&&applyError)return {error:{message:'Fixture rejection'}};
    return {data:null,error:null};
  },from:()=>({select:()=>({eq:async()=>({data:[{quantity:1,price:800,marketplace_product:{product_name:'Fixture device'}}],error:null})})})};
  vm.runInNewContext(code,{
    Deno:{env:{get:(key)=>({'SUPABASE_URL':'https://fixture.invalid','STRIPE_SECRET_KEY':'fixture-only'}[key])},serve:f=>handler=f},
    createClient:(_url,key)=>key==='fixture-publishable'?{auth:{getUser:async()=>({data:{user:{id:'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'}}})}}:db,
    publishableKey:()=> 'fixture-publishable',secretKey:()=> 'fixture-secret',
    stripeContext:async()=>"acct_fixture/test",releaseFailedCheckout:async(...args)=>cleanup.push(args.slice(2)),discountedLineAmounts,
    Response,URLSearchParams,console:{error:()=>{}},
    fetch:async(_url,options)=>{form=options.body;if(networkFailure)throw Error('Fixture network uncertainty');
      return Response.json({id:'cs_fixture',url:'https://checkout.fixture.invalid'});},
  });
  const request=async({voucher=true,total=voucher?79500:80000,authorization=true,recipient}={})=>handler(new Request('https://fixture.invalid',{
    method:'POST',headers:{'content-type':'application/json',...(authorization?{authorization:'Bearer fixture-token'}:{})},
    body:JSON.stringify({items:[{product_id:'product',quantity:1}],delivery_address:'Fixture address only',expected_total_cents:total,recipient,
      ...(voucher?{reward_redemption_id:'cccccccc-cccc-cccc-cccc-cccccccccccc'}:{})}),
  }));
  return {request,calls,cleanup,get form(){return form;}};
}
test('existing checkout without voucher keeps original price and avoids new RPC',async()=>{
  const f=await fixture();assert.equal((await f.request({voucher:false})).status,200);
  assert.equal(f.form.get('line_items[0][price_data][unit_amount]'),'80000');
  assert.ok(!f.calls.some(c=>c.name==='marketplace_apply_reward_voucher'));
});
test('voucher checkout sends authenticated owner and reviewed total to server and pays discounted amount',async()=>{
  const f=await fixture();assert.equal((await f.request()).status,200);
  const apply=f.calls.find(c=>c.name==='marketplace_apply_reward_voucher');
  assert.equal(apply.args.p_customer_user_id,'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');
  assert.equal(apply.args.p_expected_total_cents,79500);
  assert.equal(f.form.get('line_items[0][price_data][unit_amount]'),'79500');
});
test('rejected voucher releases stock without creating a payment session',async()=>{
  const f=await fixture({applyError:true});assert.equal((await f.request()).status,409);
  assert.equal(f.form,undefined);assert.ok(f.calls.some(c=>c.name==='marketplace_release_checkout'));
});
test('unauthenticated request never reserves stock',async()=>{
  const f=await fixture();assert.equal((await f.request({authorization:false})).status,401);assert.equal(f.calls.length,0);
});
test('payment uncertainty still invokes canonical reconciliation cleanup',async()=>{
  const f=await fixture({networkFailure:true});assert.equal((await f.request()).status,500);
  assert.equal(f.cleanup.length,1);assert.equal(f.cleanup[0].at(-1),true);
});

test('new checkout freezes recipient at reservation before Stripe; malformed contact produces no payment',async()=>{
  const f=await fixture();
  const recipient={name:'Nur Aina',phone:'0123456789',postcode:'85000'};
  assert.equal((await f.request({recipient:{}})).status,400);assert.equal(f.calls.length,0);
  assert.equal((await f.request({recipient})).status,200);
  const {args}=f.calls.find(v=>v.name==='marketplace_reserve_delivery_checkout');
  assert.deepEqual([args.p_name,args.p_phone,args.p_postcode],[recipient.name,recipient.phone,recipient.postcode]);
});
