import test from 'node:test';
import assert from 'node:assert/strict';
import { handoffRequest,navigationUrl } from './handoff.mjs';

const request=()=>({version:1,start:[2.46862,102.90533],bin:{id:'selected-bin-7',binCode:'SB-REAL-007',locationName:'Campus & market / café',address:'Entrance #2',latitude:2.497374,longitude:102.8868}});
test('the selected bin replaces sample identity and its route is encoded safely',()=>{
  const input=request(), parsed=handoffRequest(input), url=new URL(navigationUrl(parsed.end,parsed.bin),'http://127.0.0.1:49675');
  for(const key of ['id','binCode','locationName','address'])assert.equal(url.searchParams.get(key),input.bin[key]);
  assert.equal(url.searchParams.get('lat'),String(input.bin.latitude));assert.equal(url.searchParams.get('gps'),'browser');
  input.bin.id='later-change';assert.equal(parsed.bin.id,'selected-bin-7');
});
test('invalid handoffs cannot change a selected destination',()=>{
  for(const bad of [null,{}, {...request(),version:2},{...request(),start:[91,0]}, {...request(),bin:{...request().bin,longitude:NaN}}, {...request(),bin:{...request().bin,id:''}}])assert.throws(()=>handoffRequest(bad));
});
