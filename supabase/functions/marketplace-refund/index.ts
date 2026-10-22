import { createClient } from "npm:@supabase/supabase-js@2";
import { publishableKey, secretKey } from "../_shared/api_keys.ts";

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

async function paymentIntentFor(stripeKey: string, ref: string) {
  if (ref.startsWith("pi_")) return ref;
  if (!ref.startsWith("cs_")) return null;
  const response = await fetch(
    `https://api.stripe.com/v1/checkout/sessions/${encodeURIComponent(ref)}`,
    { headers: { Authorization: `Bearer ${stripeKey}` } },
  );
  if (!response.ok) return null;
  const session = await response.json();
  return typeof session.payment_intent === "string"
    ? session.payment_intent
    : null;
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
    const intent = await paymentIntentFor(
      stripeKey,
      payment.transaction_ref as string,
    );
    if (!intent) {
      return json({
        error:
          "This payment cannot be refunded automatically. Refund it in the Stripe Dashboard and record the reference.",
      }, 409);
    }
    // A refund already made for this request (an earlier attempt, perhaps
    // still pending) is reused rather than sent again.
    const listed = await fetch(
      `https://api.stripe.com/v1/refunds?payment_intent=${
        encodeURIComponent(intent)
      }&limit=20`,
      { headers: { Authorization: `Bearer ${stripeKey}` } },
    );
    const existing = listed.ok
      ? ((await listed.json()).data as Array<Record<string, unknown>>).find(
        (item) =>
          (item.metadata as Record<string, string> | undefined)?.return_id ===
            returnRequest.return_id &&
          ["succeeded", "pending", "requires_action"].includes(
            item.status as string,
          ),
      )
      : undefined;
    let refund = existing;
    if (!refund) {
      const form = new URLSearchParams({
        payment_intent: intent,
        reason: "requested_by_customer",
        "metadata[return_id]": returnRequest.return_id,
        "metadata[order_id]": returnRequest.order_id,
      });
      const response = await fetch("https://api.stripe.com/v1/refunds", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${stripeKey}`,
          "Content-Type": "application/x-www-form-urlencoded",
          // A retried request never refunds twice.
          "Idempotency-Key": `refund-${returnRequest.return_id}`,
        },
        body: form,
      });
      refund = await response.json();
      if (!response.ok) {
        console.error("Stripe refund failed", returnRequest.return_id, refund);
        const message = (refund?.error as Record<string, string> | undefined)
          ?.message;
        return json({
          error: message ?? "Stripe could not refund this payment.",
        }, 502);
      }
    }
    if (refund!.status === "pending" || refund!.status === "requires_action") {
      // Recorded only once Stripe confirms; the admin taps Refund again later.
      return json({ state: "pending", refund_id: refund!.id }, 202);
    }
    if (refund!.status !== "succeeded") {
      return json({
        error: `Stripe refund is ${refund!.status}. Check the Stripe Dashboard.`,
      }, 502);
    }
    const { error } = await db.rpc("marketplace_complete_refund", {
      p_return_id: returnRequest.return_id,
      p_refund_ref: refund!.id,
      p_amount_cents: refund!.amount,
    });
    if (error) {
      console.error("Refund not recorded", returnRequest.return_id, error);
      return json({
        error:
          `Stripe refunded ${refund!.id} but EcoCycle could not record it. Record it manually with this reference.`,
      }, 500);
    }
    return json({ state: "refunded", refund_id: refund!.id });
  } catch (error) {
    console.error("Refund error", returnRequest.return_id, error);
    return json({ error: "Could not reach Stripe. Retry shortly." }, 502);
  }
});
