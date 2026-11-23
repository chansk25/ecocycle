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
    return json({ error: "Payment status is not configured." }, 503);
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

  let body: { checkout_id?: unknown };
  try {
    body = await request.json();
  } catch {
    return json({ error: "Invalid request." }, 400);
  }
  const checkoutId = body.checkout_id;
  if (
    checkoutId != null &&
    (typeof checkoutId !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
        checkoutId,
      ))
  ) {
    return json({ error: "Invalid checkout." }, 400);
  }
  const db = createClient(url, serviceKey, { auth: { persistSession: false } });
  const { data: customer, error: customerError } = await db.from("customer")
    .select("customer_id").eq("user_id", userData.user.id).maybeSingle();
  if (customerError) return json({ error: "Could not load customer." }, 500);
  if (!customer) return json({ error: "Customer account required." }, 403);
  let query = db.from("marketplace_checkout")
    .select("checkout_id,checkout_status,stripe_session_id,created_at")
    .eq("customer_id", customer.customer_id);
  query = checkoutId == null
    ? query.in("checkout_status", ["creating", "open"])
      .order("created_at", { ascending: false }).limit(1)
    : query.eq("checkout_id", checkoutId);
  const { data: checkout, error: checkoutError } = await query.maybeSingle();
  if (checkoutError) return json({ error: "Could not load checkout." }, 500);
  if (!checkout) {
    return checkoutId == null
      ? json({ state: "none" })
      : json({ error: "Checkout not found." }, 404);
  }
  const id = checkout.checkout_id as string;
  if (checkout.checkout_status === "paid") {
    return json({ checkout_id: id, state: "paid" });
  }
  if (checkout.checkout_status === "expired") {
    return json({ checkout_id: id, state: "expired" });
  }
  const sessionId = checkout.stripe_session_id as string | null;
  if (!sessionId) return json({ checkout_id: id, state: "processing",
    needs_review: Date.now() - Date.parse(checkout.created_at) >= 120000 });

  try {
    const session = await getStripeSession(stripeKey, sessionId);
    verifyStripeSession(id, sessionId, session);
    const state = await reconcileStripeSession(db, id, session);
    return json({
      checkout_id: id,
      state,
      url: state === "open" ? session.url : null,
    });
  } catch (error) {
    console.error("Marketplace payment reconciliation failed", id, error);
    return json({
      error:
        "Could not verify payment with Stripe. Do not pay again; retry status shortly.",
    }, 502);
  }
});
