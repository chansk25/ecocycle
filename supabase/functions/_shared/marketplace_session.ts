import type { SupabaseClient } from "npm:@supabase/supabase-js@2";

export type StripeCheckoutSession = {
  id: string;
  status: string;
  payment_status: string;
  amount_total: number;
  currency: string;
  client_reference_id?: string | null;
  metadata?: { checkout_id?: string };
  payment_intent?: string | null;
  url?: string | null;
};

export async function getStripeSession(
  stripeKey: string,
  sessionId: string,
): Promise<StripeCheckoutSession> {
  const response = await fetch(
    `https://api.stripe.com/v1/checkout/sessions/${
      encodeURIComponent(sessionId)
    }`,
    { headers: { Authorization: `Bearer ${stripeKey}` } },
  );
  if (!response.ok) {
    throw new Error(`Stripe session lookup failed (${response.status}).`);
  }
  return await response.json() as StripeCheckoutSession;
}

export function verifyStripeSession(
  checkoutId: string,
  sessionId: string,
  session: StripeCheckoutSession,
): void {
  if (
    session.id !== sessionId || session.client_reference_id !== checkoutId ||
    session.metadata?.checkout_id !== checkoutId
  ) {
    throw new Error("Stripe session does not belong to this checkout.");
  }
}

export async function reconcileStripeSession(
  db: SupabaseClient,
  checkoutId: string,
  session: StripeCheckoutSession,
): Promise<"paid" | "expired" | "open" | "processing"> {
  if (session.payment_status === "paid" && session.status === "complete") {
    const { error } = await db.rpc("marketplace_complete_checkout", {
      p_checkout_id: checkoutId,
      p_session_id: session.id,
      p_amount_cents: session.amount_total,
      p_currency: session.currency,
      p_transaction_ref: session.payment_intent ?? session.id,
    });
    if (error) throw error;
    return "paid";
  }
  if (session.status === "expired") {
    const { error } = await db.rpc("marketplace_release_checkout", {
      p_checkout_id: checkoutId,
      p_session_id: session.id,
    });
    if (error) throw error;
    const { data: checkout, error: statusError } = await db
      .from("marketplace_checkout").select("checkout_status")
      .eq("checkout_id", checkoutId).single();
    if (statusError) throw statusError;
    if (checkout.checkout_status === "paid") return "paid";
    if (checkout.checkout_status !== "expired") {
      throw new Error("Checkout could not be released.");
    }
    return "expired";
  }
  return session.status === "open" ? "open" : "processing";
}
