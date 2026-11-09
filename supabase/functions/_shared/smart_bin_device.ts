// Pure HTTP boundary; SQL authenticates each device and performs atomic changes.
// No customer IDs, points, classification, acceptance, or SQL names from callers.
export type RpcResult = { data: unknown; error: unknown };
export type DeviceRpc = (name: string, params: Record<string, unknown>) => Promise<RpcResult>;

const uuid = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const uuidPattern = new RegExp(`^${uuid}$`);
const credentialPattern = new RegExp(`^Bearer (${uuid})[.]([0-9a-f]{64})$`);
const qrPattern = new RegExp(`^ecocycle:disposal:v1:(${uuid}):([0-9a-f]{64})$`);
const maxBodyBytes = 1024;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

async function boundedJson(request: Request): Promise<Record<string, unknown>> {
  if (!request.body) throw new Error('invalid_body');
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let length = 0;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      length += value.byteLength;
      if (length > maxBodyBytes) throw new Error('body_too_large');
      chunks.push(value);
    }
  } finally {
    await reader.cancel();
    reader.releaseLock();
  }
  const bytes = new Uint8Array(length);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
  const value: unknown = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error('invalid_body');
  return value as Record<string, unknown>;
}

export async function handleSmartBinDevice(request: Request, rpc: DeviceRpc): Promise<Response> {
  if (request.method !== 'POST') return json({ ok: false, code: 'method_not_allowed' }, 405);
  const credential = credentialPattern.exec(request.headers.get('authorization') ?? '');
  if (!credential) return json({ ok: false, code: 'unauthorized' }, 401);
  if (request.headers.get('content-type')?.split(';')[0].trim() !== 'application/json') {
    return json({ ok: false, code: 'json_required' }, 415);
  }
  let body: Record<string, unknown>;
  try { body = await boundedJson(request); }
  catch (error) {
    const large = error instanceof Error && error.message === 'body_too_large';
    return json({ ok: false, code: large ? 'body_too_large' : 'invalid_body' }, large ? 413 : 400);
  }
  const params: Record<string, unknown> = {
    p_device_id: credential[1], p_device_secret: credential[2],
  };
  let name: string;
  let allowed: string[];
  if (body.action === 'heartbeat') {
    name = 'smart_bin_device_heartbeat';
    allowed = ['action'];
  } else if (body.action === 'telemetry') {
    name = 'smart_bin_device_telemetry';
    allowed = ['action', 'sequence', 'fill_level', 'sampled_at'];
    if (!Number.isSafeInteger(body.sequence) || (body.sequence as number) < 0 ||
        typeof body.fill_level !== 'number' || !Number.isFinite(body.fill_level) ||
        body.fill_level < 0 || body.fill_level > 100 || typeof body.sampled_at !== 'string' ||
        !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z$/.test(body.sampled_at) ||
        !Number.isFinite(Date.parse(body.sampled_at))) return json({ ok: false, code: 'invalid_body' }, 400);
    Object.assign(params, { p_sequence: body.sequence, p_fill_level: body.fill_level, p_sampled_at: body.sampled_at });
  } else if (body.action === 'abort_session') {
    name = 'abort_smart_bin_session';
    allowed = ['action', 'qr_session_id', 'request_id'];
    if (typeof body.qr_session_id !== 'string' || !uuidPattern.test(body.qr_session_id) ||
        typeof body.request_id !== 'string' || !uuidPattern.test(body.request_id)) {
      return json({ ok: false, code: 'invalid_body' }, 400);
    }
    Object.assign(params, { p_qr_session_id: body.qr_session_id, p_request_id: body.request_id });
  } else if (body.action === 'verify') {
    name = 'verify_smart_bin_qr_session';
    allowed = ['action', 'qr_payload', 'request_id'];
    const qr = typeof body.qr_payload === 'string' ? qrPattern.exec(body.qr_payload) : null;
    if (!qr || typeof body.request_id !== 'string' || !uuidPattern.test(body.request_id)) {
      return json({ ok: false, code: 'invalid_body' }, 400);
    }
    Object.assign(params, { p_qr_session_id: qr[1], p_token: qr[2], p_request_id: body.request_id });
  } else if (body.action === 'record_disposal') {
    name = 'record_smart_bin_disposal';
    allowed = ['action', 'qr_session_id', 'event_id'];
    if (typeof body.qr_session_id !== 'string' || !uuidPattern.test(body.qr_session_id) ||
        typeof body.event_id !== 'string' || !uuidPattern.test(body.event_id)) {
      return json({ ok: false, code: 'invalid_body' }, 400);
    }
    Object.assign(params, { p_qr_session_id: body.qr_session_id, p_event_id: body.event_id });
  } else return json({ ok: false, code: 'invalid_action' }, 400);
  if (Object.keys(body).some((key) => !allowed.includes(key))) {
    return json({ ok: false, code: 'invalid_body' }, 400);
  }
  try {
    const { data, error } = await rpc(name, params);
    if (error || !data || typeof data !== 'object' || !('ok' in data) || typeof data.ok !== 'boolean') {
      return json({ ok: false, code: 'backend_unavailable' }, 503);
    }
    const result = data as { ok: boolean; code?: string };
    const status = result.ok ? 200 : result.code === 'unauthorized' ? 401
      : result.code === 'rate_limited' ? 429 : 409;
    return json(data, status);
  } catch {
    // Never expose/log request bodies, bearer credentials or database errors.
    return json({ ok: false, code: 'backend_unavailable' }, 503);
  }
}

// Dependency-free PostgREST adapter, also exercised by local HTTP tests.
export function deviceRpc(url: string, key: string, fetcher: typeof fetch = fetch): DeviceRpc {
  return async (name, params) => {
    const response = await fetcher(`${url}/rest/v1/rpc/${name}`, {
      method: 'POST',
      headers: {
        apikey: key,
        // Legacy service-role JWTs need Authorization; new secret keys use apikey.
        ...(key.startsWith('sb_secret_') ? {} : { Authorization: `Bearer ${key}` }),
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(params),
      redirect: 'error',
      signal: AbortSignal.timeout(10_000),
    });
    if (!response.ok) return { data: null, error: true };
    return { data: await response.json(), error: null };
  };
}
