import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { once } from 'node:events';
import { localAppUrl, AppBridge } from './app_bridge.mjs';

const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
async function until(read,check,timeout=30000){const end=Date.now()+timeout;let last;while(Date.now()<end){try{last=await read();if(check(last))return last}catch{}await pause(150)}throw new Error('Timed out: '+JSON.stringify(last))}

test('the full-app bridge only accepts local app addresses and its top-level app context',async()=>{
  for(const value of ['https://example.com','http://192.168.1.1','http://user:password@localhost:50869','file:///C:/test'])assert.throws(()=>localAppUrl(value));
  assert.equal(localAppUrl('http://localhost:50869/#/subsystem').hash,'#/subsystem');
  let calls=0;const bridge=new AppBridge({},'test',()=>({}),async()=>{calls++});
  bridge.origin='http://localhost:50869';bridge.mainFrame='main';
  bridge.contexts.set(1,{id:1,origin:'https://unrelated.example',auxData:{isDefault:true,frameId:'main'}});
  bridge.contexts.set(2,{id:2,origin:bridge.origin,auxData:{isDefault:true,frameId:'child'}});
  for(const executionContextId of [1,2])await bridge.request({executionContextId,payload:JSON.stringify({id:1,nonce:'test',action:'play',payload:{}})});
  assert.equal(calls,0);
});

test('mock GPS runs inside the original full-app document without a popup or reload',{timeout:90000},async t=>{
  let nextCommand=null;const results=new Map();let reading=null,connected=false,docId=null,nativeApi=false;
  const fixture=`<!doctype html><title>EcoCycle full-app integration fixture</title><h1>EcoCycle app</h1><p id="status">Connecting</p><script>
    const docId=crypto.randomUUID();let last=0,watch;
    const report=data=>fetch('/report',{method:'POST',body:JSON.stringify({docId,...data})});
    setInterval(async()=>{
      const bridge=window.ecoCycleMockGps;if(!bridge?.connected)return;
      document.getElementById('status').textContent='Mock GPS controls inside EcoCycle';
      await report({connected:true,nativeApi:Geolocation.prototype.watchPosition.toString().includes('[native code]')});
      const command=await(await fetch('/commands')).json();if(!command||command.id===last)return;last=command.id;
      if(command.action==='finish'&&watch!==undefined){navigator.geolocation.clearWatch(watch);watch=undefined}
      try{
        const value=JSON.parse(await bridge.request(command.action,JSON.stringify(command.payload)));
        if(command.action==='prepare'&&watch===undefined)watch=navigator.geolocation.watchPosition(p=>{void report({reading:[p.coords.latitude,p.coords.longitude],timestamp:p.timestamp})},()=>{}, {enableHighAccuracy:true,maximumAge:0});
        await report({id:command.id,ok:true,value});
      }catch(e){await report({id:command.id,ok:false,error:e.message})}
    },150);
  </script>`;
  const appServer=createServer(async(req,res)=>{
    res.setHeader('Cache-Control','no-store');
    if(req.url==='/app'){res.setHeader('Content-Type','text/html');res.end(fixture)}
    else if(req.url==='/commands'){res.setHeader('Content-Type','application/json');res.end(JSON.stringify(nextCommand))}
    else if(req.url==='/report'){
      let body='';for await(const chunk of req)body+=chunk;const data=JSON.parse(body);
      if(docId)assert.equal(data.docId,docId,'the full app document must not reload');else docId=data.docId;
      connected ||= data.connected===true;nativeApi ||= data.nativeApi===true;
      if(data.reading)reading={point:data.reading,timestamp:data.timestamp};
      if(data.id)results.set(data.id,data);
      res.end('{}');
    }else{res.statusCode=404;res.end()}
  });
  await new Promise(resolve=>appServer.listen(49679,'127.0.0.1',resolve));t.after(()=>appServer.close());
  const child=spawn(process.execPath,[fileURLToPath(new URL('./server.mjs',import.meta.url)),'--headless','--port','49680','--app-url','http://127.0.0.1:49679/app'],{windowsHide:true,stdio:['ignore','pipe','pipe']});
  let log='';child.stdout.on('data',x=>{log+=x});child.stderr.on('data',x=>{log+=x});
  const base='http://127.0.0.1:49680';let token;
  const api=async(path,body)=>{
    const response=await fetch(base+'/api/'+path,{headers:{'X-GPS-Token':token,...(body?{'Content-Type':'application/json'}:{})},...(body?{method:'POST',body:JSON.stringify(body)}:{})});
    const data=await response.json();if(!response.ok)throw new Error(data.error);return data;
  };
  t.after(async()=>{try{await api('action',{action:'stop'})}catch{}await Promise.race([once(child,'exit'),pause(3000)]);if(child.exitCode===null)child.kill()});
  const html=await until(async()=>(await fetch(base)).text(),s=>s.includes('const config='));
  token=JSON.parse(html.match(/const config=(\{[^\n]+\});/)[1]).token;
  await until(()=>connected,x=>x,20000).catch(e=>{throw new Error(e.message+'\n'+log)});
  assert.equal(nativeApi,true,'the native Geolocation API must remain intact');
  let id=0;
  const command=async(action,payload={})=>{const sequence=++id;nextCommand={id:sequence,action,payload};return until(()=>results.get(sequence),Boolean)};
  const selected={id:'full-app-bin-1',binCode:'SB-IN-APP',locationName:'Campus selected bin',address:'Road entrance',latitude:2.47078,longitude:102.90598};
  const prepared=await command('prepare',{request:{version:1,start:[2.46862,102.90533],bin:selected}});
  assert.equal(prepared.ok,true,JSON.stringify(prepared));assert.equal(prepared.value.selectedBin.id,selected.id);
  await until(()=>reading,Boolean);const originalDoc=docId,initial=reading.point;
  assert.equal((await command('speed',{speedKmh:30,multiplier:10})).ok,true);
  assert.equal((await command('play')).ok,true);
  await until(()=>reading,p=>p&&p.point.some((n,i)=>Math.abs(n-initial[i])>.0001));
  assert.equal((await command('pause')).ok,true);await pause(400);const fixed=reading.point;
  await pause(2200);assert.deepEqual(reading.point,fixed);
  assert.equal((await command('restart')).ok,true);await until(()=>reading,p=>p&&p.point.every((n,i)=>Math.abs(n-initial[i])<1e-7));
  const blocked=await command('stop');assert.equal(blocked.ok,false);assert.match(blocked.error,/Unsupported/);
  const finished=await command('finish');assert.equal(finished.ok,true);assert.equal(finished.value.ready,false);
  const state=await api('state');assert.equal(state.fullAppUrl,'http://127.0.0.1:49679/app');assert.equal(state.diagnostics.appLoads,1);assert.equal(docId,originalDoc);
});
