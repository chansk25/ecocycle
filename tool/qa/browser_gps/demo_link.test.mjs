import test from 'node:test';
import assert from 'node:assert/strict';
import { parseDemoLink } from './demo_link.mjs';
import { launchDemoLink } from './launch_link.mjs';

const request = {version:1,start:[2.46862,102.90533],bin:{
  id:'link-bin-007',binCode:'SB-LINK-007',locationName:'校园 collection point',
  address:'Entrance & reception',latitude:2.47078,longitude:102.90598,
}};
const link = data => 'ecocycle-mock-gps://demo?data='+Buffer.from(JSON.stringify(data)).toString('base64url');
const pause = ms => new Promise(resolve=>setTimeout(resolve,ms));
async function until(read,check) {
  const end=Date.now()+30000;let state;
  while(Date.now()<end){state=await read();if(check(state))return state;await pause(250)}
  throw new Error('The demo did not reach its expected browser GPS state.');
}

test('the URL handler accepts only bounded bin coordinates, not commands or websites',()=>{
  assert.deepEqual(parseDemoLink(link(request)),request);
  const withExtra={...request,command:'calc.exe',appUrl:'https://unrelated.example'};
  assert.deepEqual(parseDemoLink(link(withExtra)),request,'unrelated attributes are discarded');
  for(const value of [
    'https://example.com', 'ecocycle-mock-gps://shell?data=abc',
    link(request)+'&command=calc.exe',link(request)+'#script',
    'ecocycle-mock-gps://demo?data=--require%20script',
    link({...request,start:[91,0]}),link({...request,bin:{...request.bin,locationName:'x'.repeat(501)}}),
    'ecocycle-mock-gps://demo?data='+ 'a'.repeat(12001),
  ]) assert.throws(()=>parseDemoLink(value));
});

test('one click cold-starts the demo and subsequent clicks reuse the controlled browser',{timeout:90000},async t=>{
  const origin='http://127.0.0.1:49686';let token;
  const api=async(action,extra={})=>{
    const response=await fetch(origin+'/api/'+(action?'action':'state'),{
      headers:{'X-GPS-Token':token,...(action?{'Content-Type':'application/json'}:{})},
      ...(action?{method:'POST',body:JSON.stringify({action,...extra})}:{})});
    const data=await response.json();assert.equal(response.ok,true,data.error);return data;
  };
  t.after(async()=>{if(token){try{await api('stop')}catch{}}});
  const first=await launchDemoLink(link(request),{headless:true,origin});token=first.token;
  assert.deepEqual(first.state.selectedBin,request.bin);
  const initial=await until(()=>api(),s=>s.observed&&s.diagnostics.appLoads===1&&s.diagnostics.roadRequests>=1);
  assert.equal(initial.observed.accuracy,8);
  assert.deepEqual(initial.point,initial.observed.point);
  assert.equal(initial.playing,false);
  await api('speed',{speedKmh:30,multiplier:10});await api('play');
  const moving=await until(()=>api(),s=>s.progress>.02&&s.observed.count>initial.observed.count);
  assert.notDeepEqual(moving.observed.point,initial.observed.point);
  const paused=await api('pause');await pause(1600);
  assert.equal((await api()).progress,paused.progress);
  const next={...request,bin:{...request.bin,id:'link-bin-008',binCode:'SB-LINK-008'}};
  const second=await launchDemoLink(link(next),{headless:true,origin});
  assert.equal(second.token,token,'reuses one controlled test session');
  assert.equal(second.state.selectedBin.id,next.bin.id);
  assert.equal(second.state.playing,false);
  const ready=await until(()=>api(),s=>s.observed&&s.diagnostics.appLoads>=2);
  assert.equal(ready.progress,0);
});
