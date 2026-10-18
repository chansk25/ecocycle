import { createClient } from "npm:@supabase/supabase-js@2";
import { publishableKey, secretKey } from "../_shared/api_keys.ts";
import {
  getStripeSession,
  reconcileStripeSession,
  verifyStripeSession,
} from "../_shared/marketplace_session.ts";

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
    return json({ error: "Checkout is not configured." }, 503);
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
  const body = await request.json();
  if (typeof body.checkout_id !== "string") {
    return json({ error: "Invalid checkout." }, 400);
  }
  const db = createClient(url, serviceKey, { auth: { persistSession: false } });
  const { data: customer } = await db.from("customer").select("customer_id")
    .eq("user_id", userData.user.id).maybeSingle();
  if (!customer) return json({ error: "Customer account required." }, 403);
  const { data: checkout } = await db.from("marketplace_checkout")
    .select("checkout_id,checkout_status,stripe_session_id")
    .eq("checkout_id", body.checkout_id)
    .eq("customer_id", customer.customer_id).maybeSingle();
  if (!checkout) return json({ error: "Checkout not found." }, 404);
  if (checkout.checkout_status === "paid") return json({ state: "paid" });
  if (checkout.checkout_status === "expired") return json({ state: "expired" });
  const sessionId = checkout.stripe_session_id as string | null;
  if (!sessionId) {
    return json(
      { error: "Payment setup is still in progress. Retry shortly." },
      409,
    );
  }
  try {
    let session = await getStripeSession(stripeKey, sessionId);
    verifyStripeSession(checkout.checkout_id, sessionId, session);
    let state = await reconcileStripeSession(db, checkout.checkout_id, session);
    if (state === "paid" || state === "expired") return json({ state });
    if (state === "processing") {
      return json({
        error:
          "Payment is processing. It cannot be cancelled now; check payment status shortly.",
      }, 409);
    }
    const response = await fetch(
      `https://api.stripe.com/v1/checkout/sessions/${
        encodeURIComponent(sessionId)
      }/expire`,
      {
        method: "POST",
        headers: { Authorization: `Bearer ${stripeKey}` },
      },
    );
    session = response.ok
      ? await response.json()
      : await getStripeSession(stripeKey, sessionId);
    verifyStripeSession(checkout.checkout_id, sessionId, session);
    state = await reconcileStripeSession(db, checkout.checkout_id, session);
    if (state === "paid" || state === "expired") return json({ state });
    return json({
      error: "Payment may be processing. Check payment status shortly.",
    }, 409);
  } catch (error) {
    console.error(
      "Could not reconcile checkout cancellation",
      checkout.checkout_id,
      error,
    );
    return json({
      error: "Could not verify payment. Do not pay again; retry shortly.",
    }, 502);
  }
});
