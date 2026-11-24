// Windows URL handler: start/reuse only our dedicated loopback demo service.
import { spawn } from 'node:child_process';
import { access, open } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { parseDemoLink } from './demo_link.mjs';

export const demoOrigin = 'http://127.0.0.1:49685';
const webRoot = 'F:/StudioProjects1/EcoCycle_Local_Artifacts/browser-gps-2026-11-24/web';
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
async function health(origin) {
  try {
    const data = await (await fetch(origin+'/health', {signal:AbortSignal.timeout(1000)})).json();
    if (data.service !== 'ecocycle-browser-gps' || data.protocol !== 3 || data.launcher !== 'demo-link-v1') {
      throw new Error('The demo port is used by another program. Close that program and try again.');
    }
    return data.connected;
  } catch (error) {
    if (error.cause?.code === 'ECONNREFUSED' || error.name === 'TimeoutError') return false;
    throw error;
  }
}

export async function launchDemoLink(value, {headless = false, origin = demoOrigin} = {}) {
  if (origin !== demoOrigin && !headless) throw new Error('The launcher uses only its dedicated local address.');
  const request = parseDemoLink(value);
  if (!await health(origin)) {
    await access(join(webRoot, 'index.html')).catch(() => {
      throw new Error('Run tool/qa/install_mock_gps_link.ps1 once to prepare the demo website.');
    });
    const log = await open(join(tmpdir(), 'ecocycle-mock-gps-launch.log'), 'a');
    const child = spawn(process.execPath, [fileURLToPath(new URL('./server.mjs', import.meta.url)),
      '--link-demo', '--port', new URL(origin).port, '--web-root', webRoot,
      ...(headless ? ['--headless'] : [])], {
      windowsHide:true, detached:true, stdio:['ignore',log.fd,log.fd],
    });
    const started = new Promise((resolve,reject) => {child.once('spawn',resolve);child.once('error',reject)});
    try {await started;child.unref()} finally {await log.close()}
    const deadline = Date.now()+25000;
    while (!await health(origin)) {
      if (Date.now()>deadline) throw new Error('Mock GPS could not start. See the local launch log in your Temp folder.');
      await pause(200);
    }
  }
  const response = await fetch(origin+'/', {signal:AbortSignal.timeout(3000)});
  const html = await response.text();
  const match = html.match(/const config = (\{[^\n]+\});/);
  let token;
  try {token=JSON.parse(match?.[1]).token} catch {throw new Error('Could not connect to the demo website.')}
  if (!/^[a-f0-9]{48}$/.test(token)) throw new Error('Invalid demo session.');
  const result = await fetch(origin+'/api/action', {
    method:'POST', signal:AbortSignal.timeout(30000),
    headers:{'Content-Type':'application/json','X-GPS-Token':token},
    body:JSON.stringify({action:'demo-link',request}),
  });
  const state = await result.json();
  if (!result.ok) throw new Error(state.error || 'Could not open the selected bin demo.');
  return {state,token};
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    if (process.argv.length !== 3) throw new Error('Open the Mock GPS demo link from EcoCycle.');
    await launchDemoLink(process.argv[2]);
  } catch (error) {
    console.error(error.message);
    const log = await open(join(tmpdir(),'ecocycle-mock-gps-launch.log'),'a');
    await log.write(`${new Date().toISOString()} ${error.message}\n`);await log.close();
    process.exitCode=1;
  }
}
