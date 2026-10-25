import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
const dir = path.dirname(fileURLToPath(import.meta.url));
const resultDir = process.env.ECOCYCLE_QA_RESULTS_DIR || path.join(dir, 'results');
const config = await readFile(path.resolve(dir, '../../lib/src/config/supabase_config.dart'), 'utf8');
const defaults = [...config.matchAll(/defaultValue: '([^']+)'/g)].map(m => m[1]);
const [base, apikey] = defaults;
const results = [];
async function probe(name, route, method = 'GET', body) {
  try {
    const res = await fetch(base + route, { method, headers: { apikey, 'Content-Type': 'application/json' }, body: body && JSON.stringify(body), signal: AbortSignal.timeout(20000) });
    const raw = await res.text();
    let value; try { value = JSON.parse(raw); } catch { value = raw.slice(0, 300); }
    results.push({ name, http: res.status, contentType: res.headers.get('content-type'), response: value });
    console.log(name, res.status, raw.slice(0, 250));
  } catch (e) { results.push({ name, error: e.message }); console.log(name, e.message); }
}
await probe('Auth settings', '/auth/v1/settings');
for (const table of ['profiles','customer','appraisal_price_reference','appraisal_condition_rule','booking_appointment','pickup_task','pickup_handover','buyback_payout','notification','audit_log','return_request','marketplace_product']) {
  await probe(`Anonymous table access:${table}`, `/rest/v1/${table}?select=*&limit=0`);
}
for (const fn of ['marketplace-checkout','marketplace-sync','marketplace-cancel','marketplace-refund','marketplace-webhook','reverse-geocode']) {
  await probe(`Unauthenticated function:${fn}`, `/functions/v1/${fn}`, 'POST', {});
}
await probe('Payment return page', '/functions/v1/marketplace-return');
await probe('Payment return success', '/functions/v1/marketplace-return?state=success');
await probe('Payment return cancel', '/functions/v1/marketplace-return?state=cancel');
await mkdir(resultDir, { recursive: true });
await writeFile(path.join(resultDir, 'cloud.json'), JSON.stringify(results, null, 2));
