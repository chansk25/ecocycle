import { createClient } from "npm:@supabase/supabase-js@2";
import { publishableKey, secretKey } from "../_shared/api_keys.ts";
import {
  applyRefund,
  findOrCreateRefund,
  getRefund,
  paymentIntentFor,
  verifyRefund,
} from "../_shared/marketplace_refund.ts";

// Refunds an approved return or cancellation in full through Stripe, then
// records it with marketplace_complete_refund(). Admin only.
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
    return json({ error: "Refunds are not configured." }, 503);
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
  if (typeof body.return_id !== "string") {
    return json({ error: "Invalid request." }, 400);
  }
  const db = createClient(url, serviceKey, { auth: { persistSession: false } });
  const { data: profile } = await db.from("profiles").select("role,status")
    .eq("id", userData.user.id).maybeSingle();
  if (profile?.role !== "admin" || profile?.status !== "active") {
    return json({ error: "Active admin account required." }, 403);
  }
  const { data: returnRequest } = await db.from("return_request")
    .select("return_id,order_id,status").eq("return_id", body.return_id)
    .maybeSingle();
  if (!returnRequest) return json({ error: "Request not found." }, 404);
  if (returnRequest.status === "refunded") return json({ state: "refunded" });
  if (returnRequest.status !== "approved") {
    return json({ error: "Approve the request before refunding." }, 409);
  }
  const { data: payment } = await db.from("payment")
    .select("amount,payment_status,transaction_ref")
    .eq("order_id", returnRequest.order_id).maybeSingle();
  if (!payment || payment.payment_status !== "paid") {
    return json({ error: "No paid payment found for this order." }, 409);
  }
  try {
    const paymentIntent = await paymentIntentFor(
      stripeKey,
      payment.transaction_ref as string,
    );
    const { data: intent, error: prepareError } = await db.rpc(
      "marketplace_prepare_refund",
      {
        p_return_id: returnRequest.return_id,
        p_admin_user_id: userData.user.id,
        p_payment_intent: paymentIntent,
      },
    );
    if (prepareError) return json({ error: prepareError.message }, 409);
    const refund = typeof body.verify_refund_id === "string"
      ? await getRefund(stripeKey, body.verify_refund_id)
      : await findOrCreateRefund(stripeKey, intent);
    verifyRefund(intent, refund);
    await applyRefund(db, returnRequest.return_id, refund);
    if (refund.status === "succeeded") {
      return json({ state: "refunded", refund_id: refund.id });
    }
    if (["pending", "requires_action"].includes(refund.status)) {
      return json({ state: refund.status, refund_id: refund.id }, 202);
    }
    return json({
      error:
        `Stripe refund is ${refund.status}. Check the Stripe Dashboard; inventory remains held.`,
      state: refund.status,
    }, 409);
  } catch (error) {
    const message = error instanceof Error
      ? error.message
      : "Refund reconciliation failed. Retry to check Stripe.";
    const { error: recordError } = await db.rpc("marketplace_refund_error", {
      p_return_id: returnRequest.return_id,
      p_error: message,
    });
    if (recordError) {
      console.error(
        "Refund error state could not be saved",
        returnRequest.return_id,
      );
    }
    console.error("Refund reconciliation failed", returnRequest.return_id);
    return json({ error: message }, 502);
  }
});
