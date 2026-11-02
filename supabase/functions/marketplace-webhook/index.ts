import { createClient } from "npm:@supabase/supabase-js@2";
import { secretKey } from "../_shared/api_keys.ts";
import { applyRefund, getRefund } from "../_shared/marketplace_refund.ts";
import { verifyStripeSession } from "../_shared/marketplace_session.ts";

function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let difference = 0;
  for (let i = 0; i < a.length; i++) {
    difference |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return difference === 0;
}

async function validStripeSignature(
  body: string,
  header: string,
  secret: string,
) {
  const pairs = header.split(",").map((part) => part.trim().split("="));
  const timestamp = pairs.find(([key]) => key === "t")?.[1];
  const signatures = pairs.filter(([key]) => key === "v1").map(([, value]) =>
    value
  );
  if (
    !timestamp || !signatures.length || !/^\d+$/.test(timestamp) ||
    Math.abs(Math.floor(Date.now() / 1000) - Number(timestamp)) > 300
  ) return false;
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const bytes = new Uint8Array(
    await crypto.subtle.sign(
      "HMAC",
      key,
      encoder.encode(`${timestamp}.${body}`),
    ),
  );
  const expected = Array.from(
    bytes,
    (byte) => byte.toString(16).padStart(2, "0"),
  ).join("");
  return signatures.some((signature) => constantTimeEqual(signature, expected));
}

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return new Response("POST required", { status: 405 });
  }
  const url = Deno.env.get("SUPABASE_URL");
  const key = secretKey();
  const secret = Deno.env.get("STRIPE_WEBHOOK_SECRET");
  if (!url || !key || !secret) {
    return new Response("Not configured", { status: 503 });
  }
  const body = await request.text();
  const signature = request.headers.get("Stripe-Signature") ?? "";
  if (!await validStripeSignature(body, signature, secret)) {
    return new Response("Invalid signature", { status: 400 });
  }
  const event = JSON.parse(body);
  const db = createClient(url, key, { auth: { persistSession: false } });
  if (
    ["refund.created", "refund.updated", "refund.failed"].includes(event.type)
  ) {
    try {
      const object = event.data?.object;
      const stripeKey = Deno.env.get("STRIPE_SECRET_KEY");
      if (!stripeKey) {
        throw new Error("Stripe key is required for refund reconciliation.");
      }
      // Retrieve current state: events may be duplicated or arrive out of order.
      const refund = await getRefund(stripeKey, object.id);
      let returnId = refund.metadata?.return_id;
      if (!returnId) {
        const { data, error } = await db.from("return_request").select(
          "return_id",
        )
          .eq("stripe_refund_id", refund.id).maybeSingle();
        if (error) throw error;
        returnId = data?.return_id;
      }
      if (returnId) await applyRefund(db, returnId, refund);
      return new Response("OK", { status: 200 });
    } catch (error) {
      console.error("Refund webhook reconciliation failed", event.id, error);
      return new Response("Retry", { status: 500 });
    }
  }
  const session = event.data?.object;
  const checkoutId = session?.metadata?.checkout_id;
  if (typeof checkoutId !== "string" || typeof session?.id !== "string") {
    return new Response("Ignored", { status: 200 });
  }
  try {
    verifyStripeSession(checkoutId, session.id, session);
    if (
      (event.type === "checkout.session.completed" ||
        event.type === "checkout.session.async_payment_succeeded") &&
      session.payment_status === "paid"
    ) {
      const { error } = await db.rpc("marketplace_complete_checkout", {
        p_checkout_id: checkoutId,
        p_session_id: session.id,
        p_amount_cents: session.amount_total,
        p_currency: session.currency,
        p_transaction_ref: session.payment_intent ?? session.id,
      });
      if (error) throw error;
    } else if (
      event.type === "checkout.session.expired" ||
      event.type === "checkout.session.async_payment_failed"
    ) {
      const { error } = await db.rpc("marketplace_release_checkout", {
        p_checkout_id: checkoutId,
        p_session_id: session.id,
      });
      if (error) throw error;
    }
    return new Response("OK", { status: 200 });
  } catch (error) {
    console.error("Marketplace webhook reconciliation failed", event.id, error);
    return new Response("Retry", { status: 500 });
  }
});
