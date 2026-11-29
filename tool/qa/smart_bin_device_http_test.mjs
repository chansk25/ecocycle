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
test('clearance badge, claim and result use a fixed device-bound contract',async()=>{
  const actionID=randomUUID();
  for(const [body,name,expected] of [
    [{action:'boot_home',boot_id:'ABCDEFGHIJKLMNOP'},'smart_bin_door_boot_home',{p_boot_id:'ABCDEFGHIJKLMNOP'}],
    [{action:'clearance_scan',uid:'0123FACE',request_id:actionID},'smart_bin_clearance_scan',{p_uid:'0123FACE',p_request_id:actionID}],
    [{action:'clearance_claim'},'smart_bin_clearance_claim',{}],
    [{action:'clearance_claim',request_id:actionID},'smart_bin_clearance_claim',{p_request_id:actionID}],
    [{action:'clearance_result',task_id:session,command_id:actionID,success:false},
      'smart_bin_clearance_result',{p_task_id:session,p_command_id:actionID,p_success:false}],
  ]) {
    const response=await handleSmartBinDevice(request(body),async(actual,args)=>{
      assert.equal(actual,name);assert.deepEqual(args,{p_device_id:device,p_device_secret:'b'.repeat(64),...expected});
      return {data:{ok:true},error:null};
    });
    assert.equal(response.status,200);
  }
  for (const body of [
    {action:'boot_home',boot_id:'not-a-boot-id'},
    {action:'boot_home',boot_id:'ABCDEFGHIJKLMNOP',bin_code:'other'},
    {action:'clearance_scan',uid:'01 23 FA CE',request_id:actionID},
    {action:'clearance_scan',uid:'0123FACE',request_id:actionID,bin_code:'other'},
    {action:'clearance_claim',task_id:session},
    {action:'clearance_claim',request_id:'spoof'},
    {action:'clearance_result',task_id:session,command_id:actionID,success:'true'},
  ]) assert.equal((await handleSmartBinDevice(request(body),never)).status,400);
});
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
    ...[2,35.25,400].map(distance=>[
      {action:'telemetry',sequence:2,fill_level:45,sampled_at:sampled,distance_cm:distance},
      'smart_bin_device_telemetry',{p_sequence:2,p_fill_level:45,p_sampled_at:sampled,p_distance_cm:distance}]),
    [{action:'abort_session',qr_session_id:session,request_id:id},'abort_smart_bin_session',{p_qr_session_id:session,p_request_id:id}],
  ]) assert.equal((await handleSmartBinDevice(request(body),async(actual,args)=>{
    assert.equal(actual,name);assert.deepEqual(args,{p_device_id:device,p_device_secret:'b'.repeat(64),...extra});
    return {data:{ok:true},error:null};
  })).status,200);
  for(const body of [
    {action:'telemetry',sequence:-1,fill_level:5,sampled_at:sampled},
    {action:'telemetry',sequence:1,fill_level:101,sampled_at:sampled},
    {action:'telemetry',sequence:1,fill_level:5,sampled_at:'invalid'},
    ...[1.99,400.01,null,'20'].map(distance=>({action:'telemetry',sequence:1,fill_level:5,sampled_at:sampled,distance_cm:distance})),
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
test('intake recovery claims use only the authenticated device identity',async()=>{
  const call={action:'intake_recovery_claim'};
  const response=await handleSmartBinDevice(request(call),async(name,params)=>{
    assert.equal(name,'smart_bin_intake_recovery_claim');
    assert.deepEqual(params,{p_device_id:device,p_device_secret:'b'.repeat(64)});
    return {data:{ok:true,command:null},error:null};
  });
  assert.equal(response.status,200);
  assert.equal((await handleSmartBinDevice(request({...call,qr_session_id:session}),never)).status,400);
});

test('station operations dispatch only a session-bound claim or result with an optional bounded JPEG',async()=>{
  const command=randomUUID();
  const image=Buffer.concat([Buffer.from([255,216,255]),Buffer.alloc(2048,19),Buffer.from([255,217])]).toString('base64');
  const prefix={p_device_id:device,p_device_secret:'b'.repeat(64),p_qr_session_id:session};
  const recognition={model_version:'bin_item_v2',label:'phone_charger',confidence:0.99};
  const empty={model_version:'bin_item_v2',label:'empty_tray',confidence:0};
  const unverified={...empty,label:'unverified_item'};
  const capture={action:'station_result',qr_session_id:session,command_id:command,success:true,photo_base64:image};
  for(const [body,name,args] of [
    [{action:'verify_intake',qr_payload:payload,request_id:command},'verify_smart_bin_intake_qr',
      {...prefix,p_token:token,p_request_id:command}],
    [{action:'station_claim',qr_session_id:session},'smart_bin_station_claim',prefix],
    [{...capture,recognition},'smart_bin_station_result',
      {...prefix,p_command_id:command,p_success:true,p_photo_base64:image,p_recognition:recognition}],
    [{...capture,recognition:empty},'smart_bin_station_result',
      {...prefix,p_command_id:command,p_success:true,p_photo_base64:image,p_recognition:empty}],
    [{...capture,recognition:unverified},'smart_bin_station_result',
      {...prefix,p_command_id:command,p_success:true,p_photo_base64:image,p_recognition:unverified}],
    [{action:'station_result',qr_session_id:session,command_id:command,success:true,photo_base64:image},
      'smart_bin_station_result',{...prefix,p_command_id:command,p_success:true,p_photo_base64:image}],
  ]) {
    const response=await handleSmartBinDevice(request(body),async(actual,params)=>{
      assert.equal(actual,name);assert.deepEqual(params,args);return {data:{ok:true},error:null};
    });
    assert.equal(response.status,200);
  }
  for(const body of [
    {action:'station_claim',qr_session_id:session,kind:'open_tray'},
    {...capture,recognition:{...recognition,accepted:true}},
    {...capture,recognition:{...recognition,model_version:'old'}},
    {...capture,recognition:{...recognition,label:'approved'}},
    {...capture,recognition:{...empty,confidence:.8}},
    {...capture,recognition:{...unverified,confidence:.8}},
    {...capture,recognition:{...recognition,confidence:1.01}},
    {...capture,recognition,photo_base64:undefined},
    {action:'station_result',qr_session_id:session,command_id:command,success:false,photo_base64:image},
    {action:'station_result',qr_session_id:session,command_id:command,success:true,photo_base64:'ZmFrZQ=='},
  ]) assert.equal((await handleSmartBinDevice(request(body),never)).status,400);
});
test('mouse drop evidence is tied to the tray and capture; only uncertain evidence can omit the JPEG', async () => {
  const tray = randomUUID(), capture = randomUUID();
  const image = Buffer.concat([Buffer.from([255,216,255]),Buffer.alloc(2048,23),Buffer.from([255,217])]).toString('base64');
  const packet = {action:'mouse_drop_result',qr_session_id:session,command_id:tray,capture_id:capture};
  for (const [outcome,photo] of [['empty',image],['occupied',image],['uncertain',image],['uncertain',null],['uncertain',undefined]]) {
    const res = await handleSmartBinDevice(request({...packet,outcome,photo_base64:photo}),async (name,args) => {
      assert.equal(name,'smart_bin_mouse_drop_result');
      assert.deepEqual(args,{p_device_id:device,p_device_secret:'b'.repeat(64),p_qr_session_id:session,
        p_command_id:tray,p_capture_id:capture,p_outcome:outcome,p_photo_base64:photo ?? null});
      return {data:{ok:true},error:null};
    });
    assert.equal(res.status,200);
  }
  const empty = {...packet,outcome:'empty',photo_base64:image};
  for (const cycle_confirmed of [false,true]) {
    const res = await handleSmartBinDevice(request({...packet,cycle_confirmed,outcome:'uncertain'}),async(name,args)=>{
      assert.equal(name,'smart_bin_mouse_drop_result');
      assert.equal(args.p_cycle_confirmed,cycle_confirmed);
      assert.equal(args.p_photo_base64,null);
      return {data:{ok:true},error:null};
    });
    assert.equal(res.status,200);
  }
  for (const change of [{outcome:'accepted'},{outcome:'occupied',photo_base64:null},{photo_base64:undefined},
    {photo_base64:'eA=='},{capture_id:'x'},{command_id:undefined},{qr_session_id:'x'},{points:100},
    {customer_id:randomUUID()},{disposal_status:'accepted'},{cycle_confirmed:'true'},{cycle_confirmed:null}]) {
    assert.equal((await handleSmartBinDevice(request({...empty,...change}),never)).status,400);
  }
  assert.equal((await handleSmartBinDevice(request({...empty,photo_base64:'/9j/'+'A'.repeat(351000)}),never)).status,413);
});
test('pending rephoto endpoints allow only scoped camera commands and a JPEG', async () => {
  const command=randomUUID(), fixture=Buffer.concat([Buffer.from([255,216,255]),Buffer.alloc(1400),Buffer.from([255,217])]).toString('base64');
  const auth={p_device_id:device,p_device_secret:'b'.repeat(64),p_qr_session_id:session};
  const claim={action:'mouse_rephoto_claim',qr_session_id:session};
  const result={...claim,action:'mouse_rephoto_result',command_id:command};
  for(const [body,rpc,expected] of [
    [claim,'smart_bin_mouse_rephoto_claim',auth],
    [{...result,photo_base64:fixture},'smart_bin_mouse_rephoto_result',{...auth,p_command_id:command,p_photo_base64:fixture}],
    [result,'smart_bin_mouse_rephoto_result',{...auth,p_command_id:command,p_photo_base64:null}],
  ]) {
    const response=await handleSmartBinDevice(request(body),async(name,args)=>{
      assert.equal(name,rpc);assert.deepEqual(args,expected);return {data:{ok:true},error:null};
    });
    assert.equal(response.status,200);
  }
  for(const body of [{...claim,command_id:command},{...result,points:100},{...result,actuate:true},
    {...result,command_id:'wrong'},{...result,photo_base64:'abc'}]) {
    assert.equal((await handleSmartBinDevice(request(body),never)).status,400);
  }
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
