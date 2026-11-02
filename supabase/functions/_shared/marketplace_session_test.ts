import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  reconcileStripeSession,
  releaseFailedCheckout,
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

Deno.test("failed checkout cleanup retains stock after unknown Stripe outcomes", async () => {
  const db = {
    rpc: () => {
      throw new Error("Stock must remain held.");
    },
  } as unknown as SupabaseClient;
  const badFetch = (() =>
    Promise.resolve(
      new Response("unavailable", { status: 500 }),
    )) as typeof fetch;
  if (
    await releaseFailedCheckout(
      db,
      "key",
      checkoutId,
      undefined,
      true,
      badFetch,
    )
  ) throw new Error("Unknown creation was released.");
  if (
    await releaseFailedCheckout(
      db,
      "key",
      checkoutId,
      sessionId,
      true,
      badFetch,
    )
  ) throw new Error("Failed expiration was released.");
});
Deno.test("failed checkout cleanup releases only positively expired or never attempted payment", async () => {
  let calls = 0;
  const db = {
    rpc: (name: string) => {
      if (name !== "marketplace_release_checkout") throw new Error(name);
      calls++;
      return Promise.resolve({ error: null });
    },
  } as unknown as SupabaseClient;
  const expired = (() =>
    Promise.resolve(
      new Response(JSON.stringify({ status: "expired" }), { status: 200 }),
    )) as typeof fetch;
  if (
    !await releaseFailedCheckout(
      db,
      "key",
      checkoutId,
      sessionId,
      true,
      expired,
    )
  ) throw new Error("Confirmed expiration not released.");
  if (
    !await releaseFailedCheckout(
      db,
      "key",
      checkoutId,
      undefined,
      false,
      expired,
    )
  ) throw new Error("Unattempted checkout not released.");
  if (calls !== 2) throw new Error("Wrong number of releases.");
});
