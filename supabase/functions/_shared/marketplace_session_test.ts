import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  reconcileStripeSession,
  type StripeCheckoutSession,
  verifyStripeSession,
} from "./marketplace_session.ts";

const checkoutId = "ec0c0000-0000-4000-8000-000000000111";
const sessionId = "cs_test_checkout";

function session(
  overrides: Partial<StripeCheckoutSession> = {},
): StripeCheckoutSession {
  return {
    id: sessionId,
    status: "complete",
    payment_status: "paid",
    amount_total: 249900,
    currency: "myr",
    client_reference_id: checkoutId,
    metadata: { checkout_id: checkoutId },
    payment_intent: "pi_test_paid",
    ...overrides,
  };
}

Deno.test("paid session is completed using Stripe amount and transaction", async () => {
  const calls: Array<{ name: string; params: Record<string, unknown> }> = [];
  const db = {
    rpc: (name: string, params: Record<string, unknown>) => {
      calls.push({ name, params });
      return Promise.resolve({ error: null });
    },
  } as unknown as SupabaseClient;
  const result = await reconcileStripeSession(db, checkoutId, session());
  if (
    result !== "paid" || calls.length !== 1 ||
    calls[0].name !== "marketplace_complete_checkout" ||
    calls[0].params.p_amount_cents !== 249900 ||
    calls[0].params.p_transaction_ref !== "pi_test_paid"
  ) {
    throw new Error(
      "Paid session was not reconciled with verified Stripe values.",
    );
  }
});

Deno.test("an unpaid completed session stays processing, not cancelled", async () => {
  const db = {
    rpc: () => {
      throw new Error("No database mutation expected.");
    },
  } as unknown as SupabaseClient;
  const result = await reconcileStripeSession(
    db,
    checkoutId,
    session({ payment_status: "unpaid" }),
  );
  if (result !== "processing") {
    throw new Error("Unpaid session was misclassified.");
  }
});

Deno.test("expired session does not hide a concurrent paid order", async () => {
  const db = {
    rpc: () => Promise.resolve({ error: null }),
    from: () => ({
      select: () => ({
        eq: () => ({
          single: () =>
            Promise.resolve({ data: { checkout_status: "paid" }, error: null }),
        }),
      }),
    }),
  } as unknown as SupabaseClient;
  const result = await reconcileStripeSession(
    db,
    checkoutId,
    session({ status: "expired", payment_status: "unpaid" }),
  );
  if (result !== "paid") throw new Error("Concurrent paid order was lost.");
});

Deno.test("a session for a different checkout is rejected", () => {
  let rejected = false;
  try {
    verifyStripeSession(
      checkoutId,
      sessionId,
      session({ metadata: { checkout_id: "another-checkout" } }),
    );
  } catch {
    rejected = true;
  }
  if (!rejected) throw new Error("Mismatched Stripe metadata was accepted.");
});
