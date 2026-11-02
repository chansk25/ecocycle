import type { SupabaseClient } from "npm:@supabase/supabase-js@2";

export type StripeRefund = {
  id: string;
  payment_intent: string;
  amount: number;
  currency: string;
  status: string;
  failure_reason?: string;
  metadata?: { return_id?: string; order_id?: string };
};
export type RefundIntent = {
  return_id: string;
  order_id: string;
  stripe_payment_intent: string;
  stripe_refund_id: string | null;
  refund_started_at: string;
  amount_cents: number;
};
type Fetch = typeof fetch;

async function stripeJson(
  key: string,
  path: string,
  init?: RequestInit,
  request: Fetch = fetch,
) {
  const response = await request(`https://api.stripe.com/v1/${path}`, {
    ...init,
    headers: { Authorization: `Bearer ${key}`, ...init?.headers },
  });
  const body = await response.json();
  if (!response.ok) {
    throw new Error(
      body?.error?.message ?? `Stripe request failed (${response.status}).`,
    );
  }
  return body;
}
export async function paymentIntentFor(
  key: string,
  ref: string,
  request: Fetch = fetch,
): Promise<string> {
  if (ref.startsWith("pi_")) return ref;
  if (!ref.startsWith("cs_")) {
    throw new Error("Payment has no Stripe reference.");
  }
  const session = await stripeJson(
    key,
    `checkout/sessions/${encodeURIComponent(ref)}`,
    undefined,
    request,
  );
  if (typeof session.payment_intent !== "string") {
    throw new Error("Stripe payment intent is unavailable.");
  }
  return session.payment_intent;
}
export async function getRefund(
  key: string,
  id: string,
  request: Fetch = fetch,
): Promise<StripeRefund> {
  if (!/^re_[A-Za-z0-9]+$/.test(id)) {
    throw new Error("Enter a Stripe refund ID starting with re_.");
  }
  return await stripeJson(
    key,
    `refunds/${encodeURIComponent(id)}`,
    undefined,
    request,
  );
}
export function verifyRefund(intent: RefundIntent, refund: StripeRefund) {
  if (
    !refund.id?.startsWith("re_") ||
    refund.payment_intent !== intent.stripe_payment_intent ||
    refund.amount !== intent.amount_cents || refund.currency !== "myr" ||
    !["succeeded", "pending", "requires_action", "failed", "canceled"].includes(
      refund.status,
    ) ||
    (refund.metadata?.return_id &&
      refund.metadata.return_id !== intent.return_id) ||
    (refund.metadata?.order_id && refund.metadata.order_id !== intent.order_id)
  ) {
    throw new Error("Stripe refund does not match this order's full payment.");
  }
}

export async function findOrCreateRefund(
  key: string,
  intent: RefundIntent,
  request: Fetch = fetch,
): Promise<StripeRefund> {
  if (intent.stripe_refund_id) {
    return getRefund(key, intent.stripe_refund_id, request);
  }
  // Never turn a failed lookup into permission to create another refund.
  let cursor = "";
  let otherRefund = false;
  do {
    const params = new URLSearchParams({
      payment_intent: intent.stripe_payment_intent,
      limit: "100",
    });
    if (cursor) params.set("starting_after", cursor);
    const page = await stripeJson(key, `refunds?${params}`, undefined, request);
    if (!Array.isArray(page.data)) {
      throw new Error("Invalid Stripe refund list.");
    }
    for (const refund of page.data as StripeRefund[]) {
      if (refund.metadata?.return_id === intent.return_id) return refund;
      if (!["failed", "canceled"].includes(refund.status)) otherRefund = true;
    }
    cursor = page.has_more ? page.data.at(-1)?.id : "";
    if (page.has_more && !cursor) {
      throw new Error("Incomplete Stripe refund list.");
    }
  } while (cursor);
  if (otherRefund) {
    throw new Error(
      "Another Stripe refund exists. Verify its refund ID before proceeding.",
    );
  }
  // Stripe may prune idempotency keys after 24h. Unknown older attempts need
  // explicit reconciliation, never another automatic money movement.
  if (Date.now() - Date.parse(intent.refund_started_at) > 23 * 60 * 60 * 1000) {
    throw new Error(
      "This refund attempt needs reconciliation. Check Stripe and verify its refund ID; no new refund was sent.",
    );
  }
  return await stripeJson(key, "refunds", {
    method: "POST",
    headers: {
      "Content-Type": "application/x-www-form-urlencoded",
      "Idempotency-Key": `refund-${intent.return_id}`,
    },
    body: new URLSearchParams({
      payment_intent: intent.stripe_payment_intent,
      amount: String(intent.amount_cents),
      "metadata[return_id]": intent.return_id,
      "metadata[order_id]": intent.order_id,
    }),
  }, request);
}
export async function applyRefund(
  db: SupabaseClient,
  returnId: string,
  refund: StripeRefund,
) {
  const { error } = await db.rpc("marketplace_apply_refund", {
    p_return_id: returnId,
    p_refund_id: refund.id,
    p_payment_intent: refund.payment_intent,
    p_amount_cents: refund.amount,
    p_currency: refund.currency,
    p_status: refund.status,
    p_error: refund.failure_reason ?? null,
  });
  if (error) throw error;
}
