// Local presentation tool. The companion saves no GPS/business records; the
// full EcoCycle app retains its normal authentication and business services.
import { createServer } from 'node:http';
import { readFile, stat, mkdtemp, access } from 'node:fs/promises';
import { spawn } from 'node:child_process';
import { tmpdir } from 'node:os';
import { join, resolve, sep, extname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomBytes } from 'node:crypto';
import { performance } from 'node:perf_hooks';
import { Cdp } from './cdp.mjs';
import { Journey, roadTrack, coordinate, distance } from './route.mjs';
import { handoffRequest, navigationUrl } from './handoff.mjs';
import { AppBridge, localAppUrl } from './app_bridge.mjs';

const here = fileURLToPath(new URL('.', import.meta.url));
const option = (key, fallback) => {
  const i = process.argv.indexOf('--' + key);
  return i < 0 ? fallback : process.argv[i + 1];
};
const webRoot = resolve(option('web-root', 'F:/StudioProjects1/EcoCycle_Local_Artifacts/browser-gps-2026-11-24/web'));
if (process.argv.includes('--sample')) await access(join(webRoot, 'index.html'));
const token = randomBytes(24).toString('hex');
const port = Number(option('port', '49675'));
if (!Number.isInteger(port) || port < 1024 || port > 65535) throw new Error('Choose a local port from 1024 to 65535.');
const origin = `http://127.0.0.1:${port}`;
const start = [2.46862, 102.90533], end = [2.497374, 102.8868];
let cdp, sessionId, browserProcess, journey, timer, closing = false, lastTick = performance.now();
let busy = false, tickQueued = false, error = '', observed = null, writes = 0, lastWritten = null, frameVersion = 0;
let destination = end, routeVersion = 0;
let selectedBin = null, fullAppUrl = null, appBridge;
const diagnostics = { locationErrors: 0, lastLocationError: null, appLoads: 0, roadRequests: 0, roadFailures: 0 };
let actionQueue = Promise.resolve();
const serial = action => {
  const next = actionQueue.then(action);
  actionQueue = next.catch(() => {});
  return next;
};
function state() {
  return {
    connected: !!sessionId && !closing,
    ready: !!journey, busy, error, playing: journey?.playing ?? false,
    finished: journey?.finished ?? false, progress: journey ? journey.metres / journey.track.total : 0,
    remaining: journey ? journey.track.total - journey.metres : 0,
    total: journey?.track.total ?? 0, speedKmh: journey?.speedKmh ?? 30,
    multiplier: journey?.multiplier ?? 1, point: lastWritten, writes, observed,
    endpointOffset: journey ? distance(journey.track.points.at(-1), destination) : 0,
    diagnostics, frameVersion, selectedBin, fullAppUrl, session: routeVersion, appUrl: navigationUrl(destination, selectedBin),
  };
}
function advance() {
  const now = performance.now();
  // A stalled debugger pauses time rather than teleporting after laptop sleep.
  journey?.advance(Math.min(2, Math.max(0, (now - lastTick) / 1000)));
  lastTick = now;
}
async function publish() {
  if (!journey || !sessionId) return;
  const [latitude, longitude] = journey.point;
  await cdp.send('Emulation.setGeolocationOverride', {
    latitude, longitude, accuracy: 8,
  }, sessionId);
  lastWritten = [latitude, longitude]; writes++;
}
async function loadRoute(a, b, {reloadPreview = true} = {}) {
  coordinate(a); coordinate(b);
  const version = ++routeVersion;
  if (journey) journey.playing = false;
  busy = true; error = '';
  try {
    // Stored bins may be inside a campus away from the nearest driving road.
    // Replay ends at the real road endpoint; the UI retains its distance to bin.
    const track = await roadTrack(a, b, fetch, {allowDistantDestination: selectedBin !== null});
    if (version !== routeVersion || closing) return;
    const previous = journey;
    journey = new Journey(track); destination = b;
    if (previous) journey.configure(previous.speedKmh, previous.multiplier);
    else if (fullAppUrl) journey.configure(30,10);
    lastTick = performance.now(); observed = null;
    await publish();
    // Only load the app after location override and permission are ready.
    if (reloadPreview) frameVersion++;
  } catch (failure) {
    error = failure.message;
    throw failure;
  } finally { busy = false; }
}
async function applyAction(data) {
  advance();
        switch (data.action) {
          case 'demo-link':
            if (!process.argv.includes('--link-demo')) throw new Error('Use the dedicated demo-link service.');
            // Reuse the selected-bin handoff and the normal browser GPS adapter.
            await applyAction({action:'handoff',request:data.request});
            return;
          case 'prepare':
          case 'handoff': {
            const request = handoffRequest(data.request);
            const previousBin = selectedBin;
            selectedBin = request.bin;
            try { await loadRoute(request.start, request.end, {reloadPreview: !fullAppUrl}); }
            catch (failure) { selectedBin = previousBin; throw failure; }
            await cdp.send('Page.bringToFront', {}, sessionId);
            break;
          }
          case 'open-app': {
            const url=localAppUrl(data.url);
            if(journey)journey.playing=false;
            journey=null;selectedBin=null;lastWritten=null;routeVersion++;
            fullAppUrl=url.href;
            await cdp.send('Emulation.clearGeolocationOverride',{},sessionId);
            await appBridge.open(fullAppUrl);break;
          }
          case 'finish':
            if(journey)journey.playing=false;
            journey=null;selectedBin=null;lastWritten=null;observed=null;routeVersion++;error='';
            await cdp.send('Emulation.clearGeolocationOverride',{},sessionId);break;
          case 'route': await loadRoute(data.start, data.end); break;
          case 'play':
            if (!journey || journey.finished) throw new Error('Load a route, or restart the completed journey.');
            journey.playing = true; lastTick = performance.now(); await publish(); break;
          case 'pause': if (journey) journey.playing = false; await publish(); break;
          case 'restart':
            if (!journey) throw new Error('Load a road route first.');
            journey.restart(); await publish(); if(!fullAppUrl) frameVersion++; break;
          case 'speed':
            if (!journey) throw new Error('Load a road route first.');
            journey.configure(data.speedKmh, data.multiplier); break;
          case 'stop': setTimeout(stop, 150); break;
          default: throw new Error('Unknown action.');
        }

  await appBridge?.push();
}

async function stop(exitCode = 0) {
  if (closing) return;
  closing = true; routeVersion++;
  clearInterval(timer);
  if (journey) journey.playing = false;
  // Closing the isolated browser drops overrides and all test-only permissions.
  try { await cdp?.send('Browser.close'); } catch { /* already closed */ }
  browserProcess?.kill();
  server.close();
  setTimeout(() => process.exit(exitCode), 250).unref();
}
function json(res, code, body) {
  res.writeHead(code, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
  res.end(JSON.stringify(body));
}
const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript',
  '.css': 'text/css', '.json': 'application/json', '.wasm': 'application/wasm',
  '.png': 'image/png', '.jpg': 'image/jpeg', '.svg': 'image/svg+xml',
  '.woff2': 'font/woff2', '.ttf': 'font/ttf', '.otf': 'font/otf' };
const server = createServer(async (req, res) => {
  try {
    if (req.headers.host !== `127.0.0.1:${port}`) return json(res, 403, { error: 'Use the printed loopback address.' });
    const url = new URL(req.url, origin);
    if (url.pathname === '/health' && req.method === 'GET') {
      res.setHeader('Access-Control-Allow-Origin', '*');
      return json(res, 200, {service:'ecocycle-browser-gps',protocol:3,launcher:process.argv.includes('--link-demo')?'demo-link-v1':null,connected:!!sessionId&&!closing});
    }
    if (url.pathname.startsWith('/api/')) {
      if (req.headers['x-gps-token'] !== token || (req.headers.origin && req.headers.origin !== origin)) {
        return json(res, 403, { error: 'Open this tool from its own local page.' });
      }
      if (url.pathname === '/api/state' && req.method === 'GET') return json(res, 200, state());
      if (req.method !== 'POST' || !String(req.headers['content-type']).startsWith('application/json')) {
        return json(res, 405, { error: 'JSON POST required.' });
      }
      let body = '';
      for await (const chunk of req) {
        body += chunk;
        if (body.length > 8192) return json(res, 413, { error: 'Request too large.' });
      }
      const data = JSON.parse(body || '{}');
      if (url.pathname === '/api/location-error') {
        diagnostics.locationErrors++;
        diagnostics.lastLocationError = { code: data.code, message: String(data.message ?? '').slice(0, 200) };
        return json(res, 200, { ok: true });
      }
      if (url.pathname === '/api/observed') {
        // Display actual watchPosition output from the test browser, not the
        // value sent to CDP. Never used to drive EcoCycle's marker.
        coordinate(data.point);
        if (!Number.isFinite(data.accuracy) || data.accuracy < 0 || !Number.isFinite(data.timestamp)) {
          return json(res, 400, { error: 'Invalid browser observation.' });
        }
        observed = { point: data.point, accuracy: data.accuracy, timestamp: data.timestamp,
          received: Date.now(), count: (observed?.count ?? 0) + 1 };
        return json(res, 200, { ok: true });
      }
      if (url.pathname !== '/api/action') return json(res, 404, { error: 'Unknown action.' });
      if (!sessionId || closing) return json(res, 409, { error: 'The isolated test browser is not connected.' });
      await serial(() => applyAction(data));
      return json(res, 200, state());
    }
    if (req.method !== 'GET') return json(res, 405, { error: 'GET required.' });
    if (url.pathname === '/' || url.pathname === '/launch') {
      const html = (await readFile(join(here, process.argv.includes('--sample') || process.argv.includes('--link-demo') ? 'controller.html' : 'full_app_controller.html'), 'utf8'))
        .replace('__GPS_CONFIG__', JSON.stringify({ token, controlled: url.searchParams.get('session') === token, handoff: url.pathname === '/launch' }));
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store',
        'Content-Security-Policy': "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; frame-src 'self'; connect-src 'self'; img-src 'self' data:" });
      return res.end(html);
    }
    if (!url.pathname.startsWith('/app/')) return json(res, 404, { error: 'Not found.' });
    const relative = decodeURIComponent(url.pathname.slice(5));
    const path = resolve(webRoot, relative || 'index.html');
    if (!path.startsWith(webRoot + sep)) return json(res, 403, { error: 'Invalid path.' });
    if (!(await stat(path)).isFile()) return json(res, 404, { error: 'Not found.' });
    res.writeHead(200, { 'Content-Type': types[extname(path)] ?? 'application/octet-stream', 'Cache-Control': 'no-cache' });
    res.end(await readFile(path));
  } catch (failure) {
    json(res, failure.code === 'ENOENT' ? 404 : 400, { error: failure.message });
  }
});
await new Promise((resolve, reject) => { server.once('error', reject); server.listen(port, '127.0.0.1', resolve); });
const candidates = [option('browser', ''),
  `${process.env['ProgramFiles(x86)']}/Microsoft/Edge/Application/msedge.exe`,
  `${process.env.ProgramFiles}/Google/Chrome/Application/chrome.exe`,
  `${process.env.LOCALAPPDATA}/Google/Chrome/Application/chrome.exe`].filter(Boolean);
let executable;
for (const candidate of candidates) { try { await access(candidate); executable = candidate; break; } catch {} }
if (!executable) { server.close(); throw new Error('Install Microsoft Edge or Chrome, or pass --browser with its executable path.'); }
const profile = await mkdtemp(join(tmpdir(), 'ecocycle-browser-gps-'));
browserProcess = spawn(executable, [
  `--user-data-dir=${profile}`, '--remote-debugging-port=0', '--remote-debugging-address=127.0.0.1',
  '--no-first-run', '--no-default-browser-check', '--disable-sync', '--disable-background-mode',
  '--window-size=1440,960', ...(process.argv.includes('--headless') ? ['--headless=new'] : ['--start-maximized']), 'about:blank',
], { windowsHide: process.argv.includes('--headless'), stdio: 'ignore' });
browserProcess.on('error', failure => { console.error(failure.message); void stop(1); });
process.on('SIGINT', () => void stop()); process.on('SIGTERM', () => void stop());
try {
  let endpoint;
  const deadline = Date.now() + 20000;
  while (!endpoint && Date.now() < deadline) {
    try {
      const [debugPort, path] = (await readFile(join(profile, 'DevToolsActivePort'), 'utf8')).trim().split(/\r?\n/);
      endpoint = `ws://127.0.0.1:${debugPort}${path}`;
    } catch { await new Promise(resolve => setTimeout(resolve, 200)); }
  }
  if (!endpoint) throw new Error('The isolated browser did not start. Close its blank window and retry.');
  cdp = await Cdp.connect(endpoint);
  cdp.onClose = () => { if (!closing) void stop(); };
  const { targetInfos } = await cdp.send('Target.getTargets');
  const blank = targetInfos.find(target => target.type === 'page' && target.url === 'about:blank');
  if (!blank) throw new Error('The isolated test window did not expose its blank page.');
  const { targetId } = blank;
  ({ sessionId } = await cdp.send('Target.attachToTarget', { targetId, flatten: true }));
  appBridge = new AppBridge(cdp,sessionId,state,data=>serial(()=>applyAction(data)));
  await appBridge.install();
  const roadRequestIds = new Set();
  cdp.onEvent = event => {
    if (event.sessionId !== sessionId) return;
    appBridge.event(event);
    if (event.method === 'Page.frameNavigated' && (event.params.frame.url.startsWith(origin + '/app/') || (fullAppUrl && !event.params.frame.parentId && event.params.frame.url.startsWith(new URL(fullAppUrl).origin)))) diagnostics.appLoads++;
    if (event.method === 'Network.requestWillBeSent' && event.params.request.url.includes('/route/v1/')) {
      diagnostics.roadRequests++; roadRequestIds.add(event.params.requestId);
    }
    if (event.method === 'Network.loadingFailed' && roadRequestIds.delete(event.params.requestId)) diagnostics.roadFailures++;
    if (event.method === 'Network.loadingFinished') roadRequestIds.delete(event.params.requestId);
  };
  await cdp.send('Browser.grantPermissions', { origin, permissions: ['geolocation'] });
  await cdp.send('Emulation.setGeolocationOverride', { latitude: start[0], longitude: start[1], accuracy: 8 }, sessionId);
  await cdp.send('Page.enable', {}, sessionId);
  await cdp.send('Network.enable', {}, sessionId);
  await cdp.send('Page.navigate', { url: `${origin}/?session=${token}` }, sessionId);
  console.log(`Browser GPS test: ${origin}/\nSeparate test profile; simulated location only. Close the test window or press Ctrl+C to end.`);
  // A presentation uses the bin handed off by EcoCycle, never a fixed sample.
  // The sample switch exists only for the automated browser regression.
  if (process.argv.includes('--sample')) await serial(() => loadRoute(start, end)).catch(() => {});
  else if (option('app-url','')) await serial(()=>applyAction({action:'open-app',url:option('app-url','')}));
  timer = setInterval(() => {
    if (closing || tickQueued) return;
    tickQueued = true;
    void serial(async () => { advance(); await publish(); await appBridge?.push(); }).catch(failure => {
      if (journey) journey.playing = false;
      error = failure.message;
    }).finally(() => { tickQueued = false; });
  }, 1000);
} catch (failure) { console.error(failure.message); await stop(1); process.exitCode = 1; }
