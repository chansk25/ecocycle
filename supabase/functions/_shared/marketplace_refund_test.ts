import assert from "node:assert/strict";
import {
  applyRefund,
  findOrCreateRefund,
  getRefund,
  type RefundIntent,
  type StripeRefund,
  verifyRefund,
} from "./marketplace_refund.ts";
import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
const intent: RefundIntent = {
  return_id: "return1",
  order_id: "order1",
  stripe_payment_intent: "pi_test",
  stripe_refund_id: null,
  refund_started_at: new Date().toISOString(),
  amount_cents: 80000,
};
const refund: StripeRefund = {
  id: "re_test",
  payment_intent: "pi_test",
  amount: 80000,
  currency: "myr",
  status: "succeeded",
  metadata: { return_id: "return1", order_id: "order1" },
};
const response = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status });
const stub = (fn: (url: string, init?: RequestInit) => Promise<Response>) =>
  fn as typeof fetch;
Deno.test("lookup failure never creates a refund", async () => {
  let calls = 0;
  await assert.rejects(
    () =>
      findOrCreateRefund(
        "key",
        intent,
        stub(async (_, init) => {
          calls++;
          assert.equal(init?.method, undefined);
          return response({ error: { message: "lookup failed" } }, 500);
        }),
      ),
    /lookup failed/,
  );
  assert.equal(calls, 1);
});
Deno.test("all pages are searched and a failed refund is reused without sending again", async () => {
  let calls = 0;
  const result = await findOrCreateRefund(
    "key",
    intent,
    stub(async (url, init) => {
      assert.equal(init?.method, undefined);
      calls++;
      if (calls === 1) {
        return response({
          data: [{
            ...refund,
            id: "re_other",
            metadata: { return_id: "other" },
          }],
          has_more: true,
        });
      }
      assert.match(url, /starting_after=re_other/);
      return response({
        data: [{ ...refund, status: "failed" }],
        has_more: false,
      });
    }),
  );
  assert.equal(result.status, "failed");
  assert.equal(calls, 2);
});
Deno.test("new refund specifies full amount and stable idempotency key", async () => {
  let calls = 0;
  const request = stub(async (_, init) => {
    calls++;
    if (calls === 1) return response({ data: [], has_more: false });
    assert.equal(init?.method, "POST");
    assert.equal(
      (init?.headers as Record<string, string>)["Idempotency-Key"],
      "refund-return1",
    );
    assert.equal(
      new URLSearchParams(init?.body as URLSearchParams).get("amount"),
      "80000",
    );
    return response({ ...refund, status: "pending" });
  });
  assert.equal(
    (await findOrCreateRefund("key", intent, request)).status,
    "pending",
  );
});
Deno.test("known refund retrieves current provider state; stale unknown attempt does not create", async () => {
  const request = stub(async (url, init) => {
    assert.match(url, /refunds\/re_test$/);
    assert.equal(init?.method, undefined);
    return response(refund);
  });
  assert.equal(
    (await findOrCreateRefund(
      "key",
      { ...intent, stripe_refund_id: "re_test" },
      request,
    )).id,
    "re_test",
  );
  await assert.rejects(
    () =>
      findOrCreateRefund("key", {
        ...intent,
        refund_started_at: "2020-01-01T00:00:00Z",
      }, stub(async () => response({ data: [], has_more: false }))),
    /reconciliation/,
  );
});
Deno.test("another active refund requires explicit verification", async () => {
  await assert.rejects(
    () =>
      findOrCreateRefund(
        "key",
        intent,
        stub(async () =>
          response({ data: [{ ...refund, metadata: {} }], has_more: false })
        ),
      ),
    /Another Stripe refund/,
  );
});
Deno.test("foreign payment, partial amount, wrong currency and metadata are rejected", () => {
  for (
    const patch of [
      { payment_intent: "pi_other" },
      { amount: 1 },
      { currency: "usd" },
      { metadata: { return_id: "other" } },
      { status: "unknown" },
    ]
  ) {
    assert.throws(
      () => verifyRefund(intent, { ...refund, ...patch }),
      /does not match/,
    );
  }
  verifyRefund(intent, refund);
});
Deno.test("pending status and provider error are persisted; database failure propagates", async () => {
  const db = {
    rpc: (name: string, args: Record<string, unknown>) => {
      assert.equal(name, "marketplace_apply_refund");
      assert.equal(args.p_status, "pending");
      assert.equal(args.p_amount_cents, 80000);
      return Promise.resolve({ error: new Error("database unavailable") });
    },
  } as unknown as SupabaseClient;
  await assert.rejects(
    () => applyRefund(db, "return1", { ...refund, status: "pending" }),
    /database unavailable/,
  );
});
Deno.test("manual reference format is checked before Stripe lookup", async () => {
  await assert.rejects(
    () => getRefund("key", "arbitrary reference"),
    /refund ID/,
  );
});
