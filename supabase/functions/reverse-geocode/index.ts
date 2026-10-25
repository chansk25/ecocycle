import { createClient } from "npm:@supabase/supabase-js@2";
import { publishableKey, secretKey } from "../_shared/api_keys.ts";
import {
  geoapifyAddress,
  GeocodingError,
  isFreshGeocodeCache,
} from "../_shared/reverse_geocoding.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(
  value: unknown,
  status = 200,
  extra: Record<string, string> = {},
) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { ...cors, ...extra, "Content-Type": "application/json" },
  });
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response(null, { headers: cors });
  }
  if (request.method !== "POST") return json({ error: "POST required." }, 405);
  const url = Deno.env.get("SUPABASE_URL");
  const publicKey = publishableKey();
  const serverKey = secretKey();
  if (!url || !publicKey || !serverKey) {
    return json({ error: "Not configured." }, 503);
  }
  const token = request.headers.get("Authorization")?.replace(
    /^Bearer\s+/i,
    "",
  );
  if (!token) return json({ error: "Sign in required." }, 401);
  const auth = createClient(url, publicKey);
  const { data: userData, error: userError } = await auth.auth.getUser(token);
  if (userError || !userData.user) {
    return json({ error: "Sign in again." }, 401);
  }

  let body: Record<string, unknown>;
  try {
    body = await request.json();
  } catch {
    return json({ error: "Invalid coordinates." }, 400);
  }
  const lat = body?.lat;
  const lon = body?.lon;
  if (
    typeof lat !== "number" || !Number.isFinite(lat) || lat < -90 || lat > 90 ||
    typeof lon !== "number" || !Number.isFinite(lon) || lon < -180 || lon > 180
  ) {
    return json({ error: "Invalid coordinates." }, 400);
  }
  const latKey = Math.round(lat * 100000);
  const lonKey = Math.round(lon * 100000);
  const db = createClient(url, serverKey, { auth: { persistSession: false } });
  const { data: cached, error: cacheError } = await db.from(
    "reverse_geocode_cache",
  )
    .select("address,updated_at").eq("lat_key", latKey).eq("lon_key", lonKey)
    .maybeSingle();
  if (cacheError) return json({ error: "Address lookup unavailable." }, 503);
  if (cached && isFreshGeocodeCache(cached)) {
    return json({ address: cached.address });
  }
  const apiKey = Deno.env.get("GEOAPIFY_API_KEY")?.trim();
  if (!apiKey) {
    return json({
      error: "Address lookup unavailable.",
      code: "not_configured",
    }, 503);
  }
  const { data: claimed, error: throttleError } = await db.rpc(
    "claim_reverse_geocode_slot",
  );
  if (throttleError) return json({ error: "Address lookup unavailable." }, 503);
  if (!claimed) {
    return json({ error: "Please retry shortly." }, 429, {
      "Retry-After": "2",
    });
  }
  try {
    const address = await geoapifyAddress(lat, lon, apiKey);
    const { error: saveError } = await db.from("reverse_geocode_cache").upsert({
      lat_key: latKey,
      lon_key: lonKey,
      address,
      updated_at: new Date().toISOString(),
    }, { onConflict: "lat_key,lon_key" });
    if (saveError) console.error("Reverse geocode cache write failed");
    return json({ address });
  } catch (error) {
    const code = error instanceof GeocodingError
      ? error.code
      : "upstream_failure";
    const status = error instanceof GeocodingError
      ? error.upstreamStatus
      : undefined;
    console.error("Reverse geocode failed", code, status ?? "");
    if (status === 429) {
      return json({ error: "Please retry shortly.", code }, 429, {
        "Retry-After": "2",
      });
    }
    return json({
      error: "Address lookup unavailable.",
      code,
      upstream_status: status,
    }, 503);
  }
});
