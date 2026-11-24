// Real Chromium integration: CDP override -> navigator.geolocation.watchPosition.
// No replacement of navigator.geolocation, fake JS callbacks or app position injection.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { once } from 'node:events';

const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
async function until(action, predicate, milliseconds = 30000) {
  const deadline = Date.now() + milliseconds;
  let latest;
  while (Date.now() < deadline) {
    try { latest = await action(); if (predicate(latest)) return latest; } catch {}
    await pause(300);
  }
  throw new Error('Timed out waiting for browser location state: ' + JSON.stringify(latest));
}
test('isolated browser receives moving, paused, restarted and arrived location through its API', {timeout:120000}, async t => {
  const base = 'http://127.0.0.1:49676';
  const processHandle = spawn(process.execPath, [fileURLToPath(new URL('./server.mjs', import.meta.url)), '--headless', '--sample', '--port', '49676'], {windowsHide:true,stdio:['ignore','pipe','pipe']});
  let output = '';
  processHandle.stdout.on('data', chunk => { output += chunk; });
  processHandle.stderr.on('data', chunk => { output += chunk; });
  let token;
  const api = async (path, body) => {
    const response = await fetch(base + '/api/' + path, {headers:{'X-GPS-Token':token,...(body?{'Content-Type':'application/json'}:{})},...(body?{method:'POST',body:JSON.stringify(body)}:{})});
    const data = await response.json(); if(!response.ok) throw new Error(data.error); return data;
  };
  t.after(async () => {
    if (processHandle.exitCode === null) {
      try { await api('action', {action:'stop'}); } catch {}
      await Promise.race([once(processHandle,'exit'), pause(4000)]);
      if(processHandle.exitCode===null)processHandle.kill();
    }
  });
  const html = await until(async () => (await fetch(base)).text(), value => value.includes('const config ='));
  token = JSON.parse(html.match(/const config = (\{[^\n]+\});/)[1]).token;
  assert.equal((await fetch(base + '/api/state')).status, 403, 'control API requires its local token');
  assert.equal((await fetch(base + '/api/state', {headers:{'X-GPS-Token':token,Origin:'https://unrelated.example'}})).status, 403, 'foreign origins cannot operate location controls');
  assert.equal((await fetch(base + '/app/%2e%2e%2f%2e%2e%2fAGENTS.md')).status, 403, 'static file serving cannot escape the preview root');
  const initial = await until(() => api('state'), value => value.ready && value.observed && !value.busy, 45000).catch(e => { throw new Error(e.message + '\n' + output); });
  assert.equal(initial.playing, false);
  assert.ok(Math.abs(initial.observed.point[0] - initial.point[0]) < 1e-7);
  assert.ok(Math.abs(initial.observed.point[1] - initial.point[1]) < 1e-7);
  assert.equal(initial.observed.accuracy, 8);
  const health=await(await fetch(base+'/health')).json();
  assert.equal(health.service,'ecocycle-browser-gps');assert.equal(health.connected,true);
  // Exercise the actual Flutter iframe, including Chromium's unavailable-then-
  // valid pulse on each override. Previously this caused a route request/second.
  await until(() => api('state'), value => value.diagnostics.roadRequests >= 1);
  for (let i = 0; i < 35; i++) {
    await pause(2000);
    const stationary = await api('state');
    assert.equal(stationary.diagnostics.appLoads, 1, 'the embedded app must not reload');
    assert.equal(stationary.diagnostics.roadRequests, 1, 'paused location pulses must not refetch the road route');
    assert.ok(stationary.observed.timestamp > Date.now() - 5000);
  }
  await api('action', {action:'speed',speedKmh:30,multiplier:10});
  await api('action', {action:'play'});
  const moved = await until(() => api('state'), value => value.progress > .025 && value.observed.count > initial.observed.count);
  assert.notDeepEqual(moved.observed.point, initial.observed.point);
  const paused = await api('action', {action:'pause'});
  await pause(1600);
  const still = await api('state');
  assert.equal(still.progress, paused.progress, 'pause holds location while publishing fresh API samples');
  assert.ok(still.observed.timestamp > Date.now() - 5000);
  await assert.rejects(() => api('action', {action:'speed',speedKmh:-1,multiplier:10}), /Choose/);
  await api('action', {action:'restart'});
  const restarted = await until(() => api('state'), value => value.progress === 0 && value.observed.point.every((n,i) => Math.abs(n-initial.point[i]) < 1e-7));
  assert.equal(restarted.playing, false);
  // Use the same selected-bin handoff as the actual EcoCycle button, rather than
  // changing only sample coordinates. This preserves that bin's identity too.
  const selected={id:'selected-bin-007',binCode:'SB-SELECTED-007',locationName:'Selected campus bin',address:'Road entrance',latitude:2.47078,longitude:102.90598};
  await assert.rejects(()=>api('action',{action:'handoff',request:{version:1,start:[91,0],bin:selected}}),/valid latitude/);
  const chosen=await api('action',{action:'handoff',request:{version:1,start:[2.46862,102.90533],bin:selected}});
  assert.deepEqual(chosen.selectedBin,selected);
  const appUrl=new URL(chosen.appUrl,base);
  assert.equal(appUrl.searchParams.get('binCode'),selected.binCode);assert.equal(appUrl.searchParams.get('locationName'),selected.locationName);
  await api('action', {action:'speed',speedKmh:60,multiplier:20});
  await api('action', {action:'play'});
  const arrived = await until(() => api('state'), value => value.finished && value.observed && value.observed.point.every((n,i)=>Math.abs(n-value.point[i])<1e-7));
  assert.equal(arrived.progress, 1); assert.equal(arrived.playing, false);
  assert.equal(arrived.remaining, 0);
  const receipt = await api('action', {action:'stop'});
  assert.ok(receipt.connected);
  await once(processHandle, 'exit');
  assert.equal(processHandle.exitCode, 0, output);
});
