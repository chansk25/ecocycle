import { createClient } from 'npm:@supabase/supabase-js@2';
import { publishableKey, secretKey } from '../_shared/api_keys.ts';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function json(value: unknown, status = 200, extra: Record<string, string> = {}) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { ...cors, ...extra, 'Content-Type': 'application/json' },
  });
}

function readableAddress(data: Record<string, unknown>): string | null {
  const parts = data.address as Record<string, unknown> | undefined;
  const value = (key: string) =>
    typeof parts?.[key] === 'string' ? (parts[key] as string).trim() : '';
  const street = [value('house_number'), value('road') || value('pedestrian') ||
    value('residential')].filter(Boolean).join(' ');
  const segments = [street, value('suburb') || value('neighbourhood'),
    value('city') || value('town') || value('village') || value('municipality'),
    value('postcode'), value('state'), value('country')].filter(Boolean);
  const candidate = segments.join(', ') ||
    (typeof data.display_name === 'string' ? data.display_name : '');
  return candidate.trim() ? candidate.trim().slice(0, 255) : null;
}

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return new Response(null, { headers: cors });
  if (request.method !== 'POST') return json({ error: 'POST required.' }, 405);
  const url = Deno.env.get('SUPABASE_URL');
  const publicKey = publishableKey();
  const serverKey = secretKey();
  if (!url || !publicKey || !serverKey) return json({ error: 'Not configured.' }, 503);
  const token = request.headers.get('Authorization')?.replace(/^Bearer\s+/i, '');
  if (!token) return json({ error: 'Sign in required.' }, 401);
  const auth = createClient(url, publicKey);
  const { data: userData, error: userError } = await auth.auth.getUser(token);
  if (userError || !userData.user) return json({ error: 'Sign in again.' }, 401);

  let body: Record<string, unknown>;
  try {
    body = await request.json();
  } catch {
    return json({ error: 'Invalid coordinates.' }, 400);
  }
  const lat = body.lat;
  const lon = body.lon;
  if (typeof lat !== 'number' || !Number.isFinite(lat) || lat < -90 || lat > 90 ||
      typeof lon !== 'number' || !Number.isFinite(lon) || lon < -180 || lon > 180) {
    return json({ error: 'Invalid coordinates.' }, 400);
  }
  const latKey = Math.round(lat * 100000);
  const lonKey = Math.round(lon * 100000);
  const db = createClient(url, serverKey, { auth: { persistSession: false } });
  const { data: cached, error: cacheError } = await db.from('reverse_geocode_cache')
    .select('address,updated_at').eq('lat_key', latKey).eq('lon_key', lonKey)
    .maybeSingle();
  if (cacheError) return json({ error: 'Address lookup unavailable.' }, 503);
  if (cached && Date.now() - new Date(cached.updated_at).getTime() < 30 * 86400000) {
    return json({ address: cached.address });
  }
  const { data: claimed, error: throttleError } =
    await db.rpc('claim_reverse_geocode_slot');
  if (throttleError) return json({ error: 'Address lookup unavailable.' }, 503);
  if (!claimed) {
    return json({ error: 'Please retry shortly.' }, 429, { 'Retry-After': '2' });
  }
  try {
    const base = Deno.env.get('GEOCODING_BASE_URL') ??
      'https://nominatim.openstreetmap.org';
    const endpoint = new URL('/reverse', base);
    if (endpoint.protocol !== 'https:') throw new Error('HTTPS geocoder required.');
    endpoint.search = new URLSearchParams({
      format: 'jsonv2', addressdetails: '1', layer: 'address', zoom: '18',
      lat: String(lat), lon: String(lon),
    }).toString();
    const response = await fetch(endpoint, {
      headers: {
        Accept: 'application/json',
        'Accept-Language': 'en,ms;q=0.8',
        'User-Agent': 'EcoCycle-FYP2/1.0 (contact: admin@ecocycle.com)',
      },
      signal: AbortSignal.timeout(8000),
    });
    if (response.status === 429) {
      return json({ error: 'Please retry shortly.' }, 429, { 'Retry-After': '2' });
    }
    if (!response.ok && response.status !== 404) throw new Error('Geocoder unavailable.');
    const result = response.status === 404 ? {} : await response.json();
    const address = readableAddress(result);
    const { error: saveError } = await db.from('reverse_geocode_cache').upsert({
      lat_key: latKey, lon_key: lonKey, address, updated_at: new Date().toISOString(),
    }, { onConflict: 'lat_key,lon_key' });
    if (saveError) console.error('Reverse geocode cache write failed', saveError);
    return json({ address });
  } catch (error) {
    console.error('Reverse geocode failed', error);
    return json({ error: 'Address lookup unavailable.' }, 503);
  }
});
