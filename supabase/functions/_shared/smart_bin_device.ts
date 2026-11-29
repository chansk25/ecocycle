// Pure HTTP boundary; SQL authenticates each device and performs atomic changes.
// A station submits a model prediction with its capture. SQL decides the match.
export type RpcResult = { data: unknown; error: unknown };
export type DeviceRpc = (name: string, params: Record<string, unknown>) => Promise<RpcResult>;

const uuid = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const uuidPattern = new RegExp(`^${uuid}$`);
const credentialPattern = new RegExp(`^Bearer (${uuid})[.]([0-9a-f]{64})$`);
const qrPattern = new RegExp(`^ecocycle:disposal:v1:(${uuid}):([0-9a-f]{64})$`);
const maxBodyBytes = 1024;
const maxPhotoBase64 = 4 * Math.ceil((256 * 1024) / 3);

function validRecognition(value: unknown): boolean {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false;
  const r = value as Record<string, unknown>;
  return Object.keys(r).length === 3 && r.model_version === 'bin_item_v2' &&
    (r.label === 'computer_mouse' || r.label === 'phone_charger' || r.label === 'unknown' ||
      ((r.label === 'empty_tray' || r.label === 'unverified_item') && r.confidence === 0)) &&
    typeof r.confidence === 'number' && Number.isFinite(r.confidence) &&
    r.confidence >= 0 && r.confidence <= 1;
}

function validStationPhoto(photo: unknown): photo is string {
  return typeof photo === 'string' && photo.length <= maxPhotoBase64 &&
    photo.length % 4 === 0 && photo.startsWith('/9j/') && /^[A-Za-z0-9+/]+={0,2}$/.test(photo);
}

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
      if (length > maxPhotoBase64 + maxBodyBytes) throw new Error('body_too_large');
      chunks.push(value);
    }
  } finally {
    await reader.cancel();
    reader.releaseLock();
  }
  const bytes = new Uint8Array(length);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.length; }
  let value: unknown;
  try {
    value = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes));
  } catch {
    throw new Error(length > maxBodyBytes ? 'body_too_large' : 'invalid_body');
  }
  if (length > maxBodyBytes && (!value || typeof value !== 'object' ||
    !('action' in value) || typeof value.action !== 'string' ||
    !['station_result', 'mouse_drop_result', 'mouse_rephoto_result'].includes(value.action))) {
    throw new Error('body_too_large');
  }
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
    allowed = ['action', 'sequence', 'fill_level', 'sampled_at', 'distance_cm'];
    if (!Number.isSafeInteger(body.sequence) || (body.sequence as number) < 0 ||
        typeof body.fill_level !== 'number' || !Number.isFinite(body.fill_level) ||
        body.fill_level < 0 || body.fill_level > 100 || typeof body.sampled_at !== 'string' ||
        !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z$/.test(body.sampled_at) ||
        !Number.isFinite(Date.parse(body.sampled_at))) return json({ ok: false, code: 'invalid_body' }, 400);
    Object.assign(params, { p_sequence: body.sequence, p_fill_level: body.fill_level, p_sampled_at: body.sampled_at });
    if ('distance_cm' in body) {
      if (typeof body.distance_cm !== 'number' || !Number.isFinite(body.distance_cm) ||
          body.distance_cm < 2 || body.distance_cm > 400) return json({ ok: false, code: 'invalid_body' }, 400);
      params.p_distance_cm = body.distance_cm;
    }
  } else if (body.action === 'boot_home') {
    name = 'smart_bin_door_boot_home';
    allowed = ['action', 'boot_id'];
    if (typeof body.boot_id !== 'string' || !/^[A-P]{16}$/.test(body.boot_id)) {
      return json({ok:false,code:'invalid_body'},400);
    }
    params.p_boot_id = body.boot_id;
  } else if (body.action === 'clearance_scan') {
    name = 'smart_bin_clearance_scan';
    allowed = ['action', 'uid', 'request_id'];
    if (typeof body.uid !== 'string' || !/^(?:[0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$/.test(body.uid) ||
        typeof body.request_id !== 'string' || !uuidPattern.test(body.request_id)) return json({ok:false,code:'invalid_body'},400);
    Object.assign(params, {p_uid: body.uid, p_request_id: body.request_id});
  } else if (body.action === 'clearance_claim') {
    name = 'smart_bin_clearance_claim';
    allowed = ['action', 'request_id'];
    if ('request_id' in body) {
      if (typeof body.request_id !== 'string' || !uuidPattern.test(body.request_id)) return json({ok:false,code:'invalid_body'},400);
      params.p_request_id = body.request_id;
    }
  } else if (body.action === 'clearance_result') {
    name = 'smart_bin_clearance_result';
    allowed = ['action', 'task_id', 'command_id', 'success'];
    if (typeof body.task_id !== 'string' || !uuidPattern.test(body.task_id) ||
        typeof body.command_id !== 'string' || !uuidPattern.test(body.command_id) ||
        typeof body.success !== 'boolean') return json({ok:false,code:'invalid_body'},400);
    Object.assign(params, {p_task_id: body.task_id,p_command_id: body.command_id,p_success: body.success});
  } else if (body.action === 'intake_recovery_claim') {
    name = 'smart_bin_intake_recovery_claim';
    allowed = ['action'];
  } else if (body.action === 'station_claim' || body.action === 'mouse_rephoto_claim') {
    name = body.action === 'station_claim' ? 'smart_bin_station_claim' : 'smart_bin_mouse_rephoto_claim';
    allowed = ['action', 'qr_session_id'];
    if (typeof body.qr_session_id !== 'string' || !uuidPattern.test(body.qr_session_id)) {
      return json({ ok: false, code: 'invalid_body' }, 400);
    }
    params.p_qr_session_id = body.qr_session_id;
  } else if (body.action === 'station_result') {
    name = 'smart_bin_station_result';
    allowed = ['action', 'qr_session_id', 'command_id', 'success', 'photo_base64', 'recognition'];
    const photo = body.photo_base64;
    if (typeof body.qr_session_id !== 'string' || !uuidPattern.test(body.qr_session_id) ||
      typeof body.command_id !== 'string' || !uuidPattern.test(body.command_id) ||
      typeof body.success !== 'boolean' ||
      ('recognition' in body && (!body.success || !photo || !validRecognition(body.recognition))) ||
      (photo !== undefined && (!body.success || !validStationPhoto(photo)))) {
      return json({ ok: false, code: 'invalid_body' }, 400);
    }
    Object.assign(params, { p_qr_session_id: body.qr_session_id, p_command_id: body.command_id,
      p_success: body.success, p_photo_base64: photo ?? null });
    if ('recognition' in body) params.p_recognition = body.recognition;
  } else if (body.action === 'mouse_drop_result') {
    name = 'smart_bin_mouse_drop_result';
    allowed = ['action', 'qr_session_id', 'command_id', 'capture_id', 'outcome', 'photo_base64', 'cycle_confirmed'];
    const { qr_session_id, command_id, capture_id, outcome, photo_base64 } = body;
    if ([qr_session_id, command_id, capture_id].some(id => typeof id !== 'string' || !uuidPattern.test(id)) ||
        (outcome !== 'empty' && outcome !== 'occupied' && outcome !== 'uncertain') ||
        ('cycle_confirmed' in body && typeof body.cycle_confirmed !== 'boolean') ||
        (photo_base64 == null ? outcome !== 'uncertain' : !validStationPhoto(photo_base64))) {
      return json({ ok: false, code: 'invalid_body' }, 400);
    }
    Object.assign(params, {
      p_qr_session_id: qr_session_id, p_command_id: command_id, p_capture_id: capture_id,
      p_outcome: outcome, p_photo_base64: photo_base64 ?? null,
    });
    if ('cycle_confirmed' in body) params.p_cycle_confirmed = body.cycle_confirmed;
  } else if (body.action === 'mouse_rephoto_result') {
    name = 'smart_bin_mouse_rephoto_result';
    allowed = ['action', 'qr_session_id', 'command_id', 'photo_base64'];
    const { qr_session_id, command_id, photo_base64 } = body;
    if (typeof qr_session_id !== 'string' || !uuidPattern.test(qr_session_id) ||
        typeof command_id !== 'string' || !uuidPattern.test(command_id) ||
        (photo_base64 != null && !validStationPhoto(photo_base64))) {
      return json({ ok: false, code: 'invalid_body' }, 400);
    }
    Object.assign(params, { p_qr_session_id: qr_session_id, p_command_id: command_id,
      p_photo_base64: photo_base64 ?? null });
  } else if (body.action === 'abort_session') {
    name = 'abort_smart_bin_session';
    allowed = ['action', 'qr_session_id', 'request_id'];
    if (typeof body.qr_session_id !== 'string' || !uuidPattern.test(body.qr_session_id) ||
        typeof body.request_id !== 'string' || !uuidPattern.test(body.request_id)) {
      return json({ ok: false, code: 'invalid_body' }, 400);
    }
    Object.assign(params, { p_qr_session_id: body.qr_session_id, p_request_id: body.request_id });
  } else if (body.action === 'verify' || body.action === 'verify_intake') {
    name = body.action === 'verify_intake' ? 'verify_smart_bin_intake_qr' : 'verify_smart_bin_qr_session';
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
