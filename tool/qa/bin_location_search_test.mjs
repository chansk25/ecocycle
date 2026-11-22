import {test} from 'node:test';
import assert from 'node:assert/strict';
import {activeBinLocationAdmin,geoapifyLocationSearch,handleBinLocationSearch,locationQuery,LocationSearchError} from '../../supabase/functions/_shared/bin_location_search.ts';

const row={lat:2.46862,lon:102.90533,name:'Campus',formatted:'Campus, Segamat, Johor'};
const projected={latitude:row.lat,longitude:row.lon,label:row.name,address:row.formatted};
const fetcher=data=>async()=>Response.json(data);
const request=(body={query:'Segamat'},token='Bearer test')=>new Request('https://example.invalid/search',{method:'POST',headers:token?{Authorization:token}:{},body:JSON.stringify(body)});
function deps(extra={}) {
  return {authorize:async()=> 'admin',claimSlot:async()=>true,search:async()=>[projected],...extra};
}

test('provider query is encoded, limited and biased to Malaysia without exposing the key in matches',async()=>{
  const matches=await geoapifyLocationSearch('TAR UMT & Segamat','unit-test-key',async(url)=>{
    assert.equal(url.origin,'https://api.geoapify.com');assert.equal(url.pathname,'/v1/geocode/search');
    assert.equal(url.searchParams.get('text'),'TAR UMT & Segamat');assert.equal(url.searchParams.get('limit'),'5');
    assert.equal(url.searchParams.get('bias'),'countrycode:my');assert.equal(url.searchParams.get('apiKey'),'unit-test-key');
    return Response.json({results:[row]});
  });
  assert.deepEqual(matches,[{latitude:row.lat,longitude:row.lon,label:row.name,address:row.formatted}]);
  assert.ok(!JSON.stringify(matches).includes('unit-test-key'));
});
test('normalization and query validation prevent blank, tiny and oversized searches',()=>{
  assert.equal(locationQuery('  Jalan   Maju\nSegamat  '),'Jalan Maju Segamat');
  for(const q of [null,[],{},'','ab','x'.repeat(201)]) assert.throws(()=>locationQuery(q),LocationSearchError);
});
test('only active non-deleted admins pass the profile guard',()=>{
  assert.equal(activeBinLocationAdmin({role:'admin',status:'active',deleted_at:null}),true);
  for(const p of [null,{}, {role:'customer',status:'active',deleted_at:null},{role:'collector',status:'active',deleted_at:null},
    {role:'admin',status:'inactive',deleted_at:null},{role:'admin',status:'active',deleted_at:'2026-11-20'}]) assert.equal(activeBinLocationAdmin(p),false);
});
test('provider handles empty results, fallbacks, duplicates and maximum five matches',async()=>{
  assert.deepEqual(await geoapifyLocationSearch('Segamat','key',fetcher({results:[]})),[]);
  const matches=await geoapifyLocationSearch('Segamat','key',fetcher({results:Array(9).fill({...row,name:null,address_line1:'University'})}));
  assert.equal(matches.length,1);assert.equal(matches[0].label,'University');
});
test('invalid provider coordinates and missing addresses never become map pins',async()=>{
  for(const data of [{}, {results:[{...row,lat:91}]},{results:[{...row,lon:NaN}]},{results:[{...row,formatted:''}]},{results:[{...row,lat:'2.5'}]}]) {
    await assert.rejects(()=>geoapifyLocationSearch('Segamat','key',fetcher(data)),LocationSearchError);
  }
});
test('network errors, key configuration and upstream failures expose no URL or credential',async()=>{
  for(const f of [async()=>{throw Error('https://provider.invalid?apiKey=hidden')},async()=>new Response('hidden',{status:403})]) {
    await assert.rejects(()=>geoapifyLocationSearch('Segamat','hidden',f),e=>e instanceof LocationSearchError && !e.message.includes('hidden') && !e.message.includes('https'));
  }
  await assert.rejects(()=>geoapifyLocationSearch('Segamat','',fetcher({results:[]})),LocationSearchError);
});
test('preflight and unsupported methods never authenticate or query the provider',async()=>{
  const d=deps({authorize:async()=>{throw Error('should not be called')}});
  assert.equal((await handleBinLocationSearch(new Request('https://example.invalid',{method:'OPTIONS'}),d)).status,200);
  assert.equal((await handleBinLocationSearch(new Request('https://example.invalid'),d)).status,405);
});
test('missing or invalid tokens and other roles never claim provider quota',async()=>{
  const d=deps({claimSlot:async()=>{throw Error('must not claim')}});
  assert.equal((await handleBinLocationSearch(request({},null),d)).status,401);
  assert.equal((await handleBinLocationSearch(request({},'not-bearer'),d)).status,401);
  assert.equal((await handleBinLocationSearch(request(),deps({...d,authorize:async()=> 'invalid'}))).status,401);
  assert.equal((await handleBinLocationSearch(request(),deps({...d,authorize:async()=> 'other'}))).status,403);
});
test('valid admin receives only the projected matches',async()=>{
  const response=await handleBinLocationSearch(request(),deps());assert.equal(response.status,200);
  assert.deepEqual(await response.json(),{results:[projected]});assert.equal(response.headers.get('Access-Control-Allow-Origin'),'*');
});
test('bad bodies and query length never call the search provider',async()=>{
  const d=deps({search:async()=>{throw Error('must not search')}});
  for(const body of [null,{}, {query:'ab'},{query:'x'.repeat(2100)}]) assert.equal((await handleBinLocationSearch(request(body),d)).status,400);
  const r=new Request('https://example.invalid',{method:'POST',headers:{Authorization:'Bearer test'},body:'{broken'});
  assert.equal((await handleBinLocationSearch(r,d)).status,400);
});
test('shared rate limiter and upstream throttling give a retryable response',async()=>{
  const response=await handleBinLocationSearch(request(),deps({claimSlot:async()=>false,search:async()=>{throw Error('must not search')}}));
  assert.equal(response.status,429);assert.equal(response.headers.get('Retry-After'),'2');
  const limited=await handleBinLocationSearch(request(),deps({search:async()=>{throw new LocationSearchError('upstream_http',429)}}));
  assert.equal(limited.status,429);
});
test('unexpected authorization and provider errors fail closed without leaking details',async()=>{
  for(const d of [deps({authorize:async()=>{throw Error('secret database error')}}),deps({search:async()=>{throw Error('apiKey=hidden')}})]) {
    const response=await handleBinLocationSearch(request(),d);assert.equal(response.status,503);
    assert.ok(!JSON.stringify(await response.json()).includes('hidden'));
  }
});
