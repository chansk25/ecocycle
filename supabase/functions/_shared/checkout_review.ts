import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import {
  getStripeSession,
  reconcileStripeSession,
  type StripeCheckoutSession,
  verifyStripeSession,
} from "./marketplace_session.ts";

export async function stripeContext(key: string): Promise<string> {
  const account = await fetch("https://api.stripe.com/v1/account", {
    headers: { Authorization: "Bearer " + key },
  });
  if (!account.ok) throw new Error("Could not verify the Stripe account.");
  const { id } = await account.json();
  if (
    typeof id !== "string" || !id.startsWith("acct_") ||
    !/^(sk|rk)_(live|test)_/.test(key)
  ) throw new Error("Unknown Stripe environment.");
  return id + (key.includes("_live_") ? "/live" : "/test");
}

// Search all pages of the original submission window. An incomplete scan cannot authorize release.
async function findSession(
  key: string,
  checkout: string,
  start: number,
  end: number,
) {
  const query = new URLSearchParams({
    "created[gte]": String(start),
    "created[lte]": String(end),
    limit: "100",
  });
  for (let page = 0; page < 30; page++) {
    const res = await fetch(
      "https://api.stripe.com/v1/checkout/sessions?" + query,
      { headers: { Authorization: "Bearer " + key } },
    );
    if (!res.ok) throw new Error("Stripe session lookup failed.");
    const result = await res.json();
    if (!Array.isArray(result.data) || typeof result.has_more !== "boolean") {
      throw new Error("Incomplete Stripe response.");
    }
    for (const item of result.data) {
      if (
        item.client_reference_id === checkout ||
        item.metadata?.checkout_id === checkout
      ) {
        verifyStripeSession(checkout, item.id, item);
        return item.id as string;
      }
    }
    if (!result.has_more) return null;
    const cursor = result.data.at(-1)?.id;
    if (!cursor || query.get("starting_after") === cursor) break;
    query.set("starting_after", cursor);
  }
  throw new Error(
    "Search limit reached. Verify the original Stripe session ID.",
  );
}

export async function reviewCheckout(
  db: SupabaseClient,
  key: string,
  id: string,
  supplied?: string,
) {
  const { data: row, error } = await db.rpc("marketplace_review_submission", {
    p_checkout_id: id,
  });
  if (error) throw error;
  if (["expired", "paid", "preparing"].includes(row.state)) {
    return row.state as string;
  }
  let sessionId: string | null = row.session_id ?? supplied ?? null;
  if (supplied && row.session_id && supplied !== row.session_id) {
    throw new Error("Session mismatch.");
  }
  const now = Math.floor(Date.now() / 1000);
  const start = Math.floor(
    Date.parse(row.submitted_at ?? row.created_at) / 1000,
  );
  const form = row.form ? new URLSearchParams(row.form) : null;
  const expiry = form ? Number(form.get("expires_at")) : start + 3600;
  if (
    !Number.isFinite(start) || !Number.isSafeInteger(expiry) || expiry <= start
  ) {
    throw new Error("Invalid submission window.");
  }
  if (form && row.stripe_context !== await stripeContext(key)) {
    throw new Error("Use the Stripe account that received this checkout.");
  }
  if (!sessionId) {
    sessionId = await findSession(
      key,
      id,
      start - 120,
      Math.min(now, expiry + 120),
    );
  }
  if (!sessionId && form && now > expiry + 300) {
    // This very form can no longer create a session. Its account and mode were pinned before dispatch.
    const { data, error } = await db.rpc(
      "marketplace_release_unmatched_submission",
      {
        p_checkout_id: id,
        p_context: row.stripe_context,
        p_submitted_at: row.submitted_at,
      },
    );
    if (error) throw error;
    return data as string;
  }
  if (!sessionId && form && now < expiry - 30 * 60 && now - start < 23 * 3600) {
    const response = await fetch(
      "https://api.stripe.com/v1/checkout/sessions",
      {
        method: "POST",
        headers: {
          Authorization: "Bearer " + key,
          "Content-Type": "application/x-www-form-urlencoded",
          "Idempotency-Key": "ecocycle-checkout-" + id,
        },
        body: form,
      },
    );
    if (response.ok) sessionId = (await response.json()).id;
  }
  if (!sessionId) return "needs_evidence";
  const session: StripeCheckoutSession = await getStripeSession(key, sessionId);
  verifyStripeSession(id, sessionId, session);
  if (session.currency !== "myr" || session.amount_total !== row.cents) {
    throw new Error("Stripe amount or currency differs.");
  }
  const state = await reconcileStripeSession(db, id, session);
  if ((state === "open" || state === "processing") && !row.session_id) {
    const { error } = await db.rpc("marketplace_attach_stripe_session", {
      p_checkout_id: id,
      p_session_id: sessionId,
    });
    if (error) {
      const { data, error: readError } = await db.from("marketplace_checkout")
        .select("checkout_status,stripe_session_id").eq("checkout_id", id)
        .single();
      if (readError || data?.stripe_session_id !== sessionId) throw error;
      if (["paid", "expired"].includes(data.checkout_status)) {
        return data.checkout_status as string;
      }
    }
  }
  return state;
}
