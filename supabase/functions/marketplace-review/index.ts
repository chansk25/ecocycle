import { createClient } from "npm:@supabase/supabase-js@2";
import { publishableKey, secretKey } from "../_shared/api_keys.ts";
import { reviewCheckout } from "../_shared/checkout_review.ts";
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
function json(value: unknown, status = 200) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response(null, { headers: cors });
  }
  if (request.method !== "POST") return json({ error: "POST required." }, 405);
  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = publishableKey();
  const serviceKey = secretKey();
  const stripeKey = Deno.env.get("STRIPE_SECRET_KEY");
  if (!url || !anonKey || !serviceKey || !stripeKey) {
    return json({ error: "Payment verification is not configured." }, 503);
  }
  const token = request.headers.get("Authorization")?.replace(
    /^Bearer\s+/i,
    "",
  );
  if (!token) return json({ error: "Sign in to continue." }, 401);
  const auth = createClient(url, anonKey);
  const { data: userData, error: authError } = await auth.auth.getUser(token);
  if (authError || !userData.user) {
    return json({ error: "Sign in again." }, 401);
  }
  const body = await request.json().catch(() => ({}));

  if (
    typeof body.checkout_id !== "string" ||
    !/^[0-9a-f-]{36}$/i.test(body.checkout_id) ||
    (body.session_id != null &&
      (typeof body.session_id !== "string" ||
        !/^cs_(test_|live_)?[a-zA-Z0-9_]{8,240}$/.test(body.session_id)))
  ) return json({ error: "Invalid checkout or session ID." }, 400);
  const db = createClient(url, serviceKey, { auth: { persistSession: false } });
  const { data: profile } = await db.from("profiles").select("role,status")
    .eq("id", userData.user.id).maybeSingle();
  if (profile?.role !== "admin" || profile?.status !== "active") {
    return json({ error: "Active admin account required." }, 403);
  }
  try {
    const state = await reviewCheckout(
      db,
      stripeKey,
      body.checkout_id,
      body.session_id,
    );
    return json({ state });
  } catch {
    return json({
      error:
        "Could not verify this checkout. Check the Stripe session and try again.",
    }, 409);
  }
});
