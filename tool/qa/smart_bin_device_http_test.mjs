import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { handleSmartBinDevice, deviceRpc } from '../../supabase/functions/_shared/smart_bin_device.ts';

const device = randomUUID(), session = randomUUID(), token = 'a'.repeat(64);
const credential = `Bearer ${device}.${'b'.repeat(64)}`;
const payload = `ecocycle:disposal:v1:${session}:${token}`;
const request = (body, options = {}) => new Request('https://example.invalid/smart-bin-device', {
  method: 'POST', headers: { authorization: credential, 'content-type': 'application/json' },
  body: JSON.stringify(body), ...options,
});
const never = async () => { throw new Error('Unexpected RPC'); };
test('authenticated verify dispatches only the fixed SQL contract', async () => {
  const id = randomUUID(); let calls = 0;
  const response = await handleSmartBinDevice(request({action:'verify',qr_payload:payload,request_id:id}), async (name,args) => {
    calls++; assert.equal(name,'verify_smart_bin_qr_session');
    assert.deepEqual(args,{p_device_id:device,p_device_secret:'b'.repeat(64),p_qr_session_id:session,p_token:token,p_request_id:id});
    return {data:{ok:true,actuate:true},error:null};
  });
  assert.equal(response.status,200); assert.equal(calls,1); assert.equal(response.headers.get('cache-control'),'no-store');
});
test('missing, malformed and wrong-separator device credentials fail before RPC', async () => {
  for (const auth of ['',credential.replace('.', 'x'), 'Bearer customer.jwt', `Bearer ${device}.short`]) {
    const response = await handleSmartBinDevice(request({action:'heartbeat'},{headers:{authorization:auth,'content-type':'application/json'}}),never);
    assert.equal(response.status,401);
  }
});
test('customer handover QR, unknown actions and client reward/acceptance fields are refused', async () => {
  for (const body of [
    {action:'verify',qr_payload:`ecocycle:handover:${session}:123456`,request_id:randomUUID()},
    {action:'verify',qr_payload:`ecocycle:demo-disposal:v1:${session}:${token}`,request_id:randomUUID()},
    {action:'provision'}, {action:'heartbeat',points:100},
    {action:'record_disposal',qr_session_id:session,event_id:randomUUID(),disposal_status:'accepted'},
    {action:'verify',qr_payload:payload,request_id:'invalid'},
    null, [],
  ]) assert.equal((await handleSmartBinDevice(request(body),never)).status,400);
});
test('heartbeat and deposit dispatch without classification or points', async () => {
  const event = randomUUID();
  for (const [body,name,extra] of [
    [{action:'heartbeat'},'smart_bin_device_heartbeat',{}],
    [{action:'record_disposal',qr_session_id:session,event_id:event},'record_smart_bin_disposal',{p_qr_session_id:session,p_event_id:event}],
  ]) {
    const res = await handleSmartBinDevice(request(body), async (actual,args) => {
      assert.equal(actual,name); assert.deepEqual(args,{p_device_id:device,p_device_secret:'b'.repeat(64),...extra});
      return {data:{ok:true},error:null};
    }); assert.equal(res.status,200);
  }
});
test('telemetry and recovery dispatch strict device-scoped arguments',async()=>{
  const id=randomUUID(), sampled=new Date().toISOString();
  for(const [body,name,extra] of [
    [{action:'telemetry',sequence:1,fill_level:45,sampled_at:sampled},'smart_bin_device_telemetry',{p_sequence:1,p_fill_level:45,p_sampled_at:sampled}],
    [{action:'abort_session',qr_session_id:session,request_id:id},'abort_smart_bin_session',{p_qr_session_id:session,p_request_id:id}],
  ]) assert.equal((await handleSmartBinDevice(request(body),async(actual,args)=>{
    assert.equal(actual,name);assert.deepEqual(args,{p_device_id:device,p_device_secret:'b'.repeat(64),...extra});
    return {data:{ok:true},error:null};
  })).status,200);
  for(const body of [
    {action:'telemetry',sequence:-1,fill_level:5,sampled_at:sampled},
    {action:'telemetry',sequence:1,fill_level:101,sampled_at:sampled},
    {action:'telemetry',sequence:1,fill_level:5,sampled_at:'invalid'},
    {action:'telemetry',sequence:1,fill_level:5,sampled_at:sampled,status:'normal',bin_id:session},
    {action:'abort_session',qr_session_id:session,request_id:'invalid'},
  ]) assert.equal((await handleSmartBinDevice(request(body),never)).status,400);
});
test('bounded body rejects chunked oversized content and malformed JSON', async () => {
  assert.equal((await handleSmartBinDevice(request({action:'heartbeat',padding:'x'.repeat(1100)}),never)).status,413);
  assert.equal((await handleSmartBinDevice(request({}, {body:'{'}),never)).status,400);
  const stream = new ReadableStream({ start(controller) {
    controller.enqueue(new TextEncoder().encode('x'.repeat(600)));
    controller.enqueue(new TextEncoder().encode('x'.repeat(600))); controller.close();
  }});
  assert.equal((await handleSmartBinDevice(request({}, {body:stream,duplex:'half'}),never)).status,413);
});
test('wrong method or content type cannot invoke backend', async () => {
  assert.equal((await handleSmartBinDevice(new Request('https://example.invalid'),never)).status,405);
  assert.equal((await handleSmartBinDevice(request({},{headers:{authorization:credential,'content-type':'text/plain'}}),never)).status,415);
});
test('database decisions map to safe HTTP errors and database failures stay private', async () => {
  for (const [code,status] of [['unauthorized',401],['rate_limited',429],['expired',409]]) {
    assert.equal((await handleSmartBinDevice(request({action:'heartbeat'}),async()=>({data:{ok:false,code},error:null}))).status,status);
  }
  for (const rpc of [async()=>({data:null,error:'secret database details'}),async()=>{throw Error('secret');},async()=>({data:{},error:null})]) {
    const res=await handleSmartBinDevice(request({action:'heartbeat'}),rpc);
    assert.equal(res.status,503); assert.deepEqual(await res.json(),{ok:false,code:'backend_unavailable'});
  }
});
test('REST adapter uses server credentials, timeout and supplied typed parameters', async () => {
  for (const key of ['sb_secret_fixture','legacy-service-jwt']) {
    const rpc=deviceRpc('https://backend.invalid',key,async(url,init)=>{
      assert.equal(url,'https://backend.invalid/rest/v1/rpc/smart_bin_device_heartbeat');
      assert.equal(init.headers.apikey,key);
      assert.equal(init.headers.Authorization,key.startsWith('sb_secret_')?undefined:`Bearer ${key}`);
      assert.ok(init.signal); assert.equal(JSON.parse(init.body).p_device_id,device);
      assert.equal(init.redirect,'error');
      return new Response(JSON.stringify({ok:true}));
    });
    assert.deepEqual(await rpc('smart_bin_device_heartbeat',{p_device_id:device}),{data:{ok:true},error:null});
  }
});
