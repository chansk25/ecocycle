import { createClient } from "npm:@supabase/supabase-js@2";
import { publishableKey, secretKey } from "../_shared/api_keys.ts";

import { releaseFailedCheckout } from "../_shared/marketplace_session.ts";
import { stripeContext } from "../_shared/checkout_review.ts";
import { discountedLineAmounts } from "../_shared/reward_discount.ts";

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
    return json({ error: "Checkout is not configured." }, 503);
  }
  const bearer = request.headers.get("Authorization")?.replace(
    /^Bearer\s+/i,
    "",
  );
  if (!bearer) return json({ error: "Sign in to continue." }, 401);
  const authClient = createClient(url, anonKey);
  const { data: userData, error: authError } = await authClient.auth.getUser(
    bearer,
  );
  if (authError || !userData.user) {
    return json({ error: "Sign in again." }, 401);
  }

  let checkoutId: string | undefined;
  let stripeSessionId: string | undefined;
  let stripeRequestStarted = false;
  const db = createClient(url, serviceKey, { auth: { persistSession: false } });
  try {
    const body = await request.json();
    const items = body.items;
    const address = body.delivery_address;
    const recipient = body.recipient;
    if (recipient !== undefined && (!recipient || typeof recipient.name !== "string" ||
      typeof recipient.phone !== "string" || typeof recipient.postcode !== "string")) {
      return json({error:"Review the delivery contact details."},400);
    }
    const expectedTotalCents = body.expected_total_cents;
    const voucherId = body.reward_redemption_id;
    if (
      !Array.isArray(items) || items.length < 1 || items.length > 10 ||
      typeof address !== "string" || address.trim().length < 10 ||
      !Number.isInteger(expectedTotalCents) || expectedTotalCents < 1 ||
      (voucherId != null && (typeof voucherId !== 'string' || !/^[0-9a-f-]{36}$/i.test(voucherId)))
    ) {
      return json(
        { error: "Review the cart and delivery address again." },
        400,
      );
    }
    const { data: reserved, error: reserveError } = await db.rpc(
      recipient === undefined ? "marketplace_reserve_reviewable_checkout" : "marketplace_reserve_delivery_checkout",
      {
        p_customer_user_id: userData.user.id,
        p_items: items,
        ...(recipient === undefined ? {} : {p_name: recipient.name,p_phone:recipient.phone,p_postcode:recipient.postcode}),
        p_delivery_address: address,
      },
    );
    if (reserveError || typeof reserved !== "string") {
      return json(
        { error: reserveError?.message ?? "Stock is unavailable." },
        409,
      );
    }
    checkoutId = reserved;
    const { data: lines, error: linesError } = await db
      .from("marketplace_checkout_item")
      .select("quantity,price,marketplace_product(product_name)")
      .eq("checkout_id", checkoutId);
    if (linesError || !lines?.length) {
      throw new Error("Reserved items could not be read.");
    }
    const currentTotalCents = lines.reduce(
      (sum, line) =>
        sum + Math.round(Number(line.price) * 100) * Number(line.quantity),
      0,
    );
    let voucherDiscount = 0;
    if (voucherId != null) {
      const { error } = await db.rpc('marketplace_apply_reward_voucher', {
        p_checkout_id: checkoutId, p_customer_user_id: userData.user.id,
        p_redemption_id: voucherId, p_expected_total_cents: expectedTotalCents,
      });
      if (error) {
        const { error: releaseError } = await db.rpc('marketplace_release_checkout', {p_checkout_id: checkoutId});
        if (releaseError) throw releaseError;
        return json({error: 'This voucher could not be applied. Refresh your vouchers and review the order.'},409);
      }
      voucherDiscount = currentTotalCents - expectedTotalCents;
    }
    if (currentTotalCents - voucherDiscount !== expectedTotalCents) {
      const { error: releaseError } = await db.rpc(
        "marketplace_release_checkout",
        {
          p_checkout_id: checkoutId,
        },
      );
      if (releaseError) throw releaseError;
      return json({
        error:
          "A product price changed. Refresh the cart and review the total again.",
      }, 409);
    }

    const form = new URLSearchParams();
    form.set("mode", "payment");
    // Stripe shows eligible methods enabled in the account for this MYR session.
    form.set("client_reference_id", checkoutId);
    form.set("metadata[checkout_id]", checkoutId);
    form.set("expires_at", String(Math.floor(Date.now() / 1000) + 34 * 60));
    form.set(
      "success_url",
      `${url}/functions/v1/marketplace-return?state=success`,
    );
    form.set(
      "cancel_url",
      `${url}/functions/v1/marketplace-return?state=cancel`,
    );
    if (userData.user.email) form.set("customer_email", userData.user.email);
    const amounts = voucherId == null ? null : discountedLineAmounts(
      lines.map(line=>Math.round(Number(line.price)*100)), voucherDiscount);
    for (const [index, line] of lines.entries()) {
      const related = line.marketplace_product;
      const product = Array.isArray(related) ? related[0] : related;
      const amount = amounts?.[index] ?? Math.round(Number(line.price) * 100);
      if (
        typeof product?.product_name !== "string" ||
        !Number.isInteger(amount) || amount < 1
      ) {
        throw new Error("Invalid reserved product.");
      }
      form.set(`line_items[${index}][price_data][currency]`, "myr");
      form.set(`line_items[${index}][price_data][unit_amount]`, String(amount));
      form.set(
        `line_items[${index}][price_data][product_data][name]`,
        product.product_name,
      );
      form.set(`line_items[${index}][quantity]`, String(line.quantity));
    }
    const originalAccount = await stripeContext(stripeKey);
    // Even a lost database response can leave a committed, replayable submission.
    stripeRequestStarted = true;
    const { error: prepareError } = await db.rpc("marketplace_begin_submission", {
      p_checkout_id: checkoutId, p_form: form.toString(), p_stripe_context: originalAccount,
    });
    if (prepareError) throw prepareError;
    const stripeResponse = await fetch(
      "https://api.stripe.com/v1/checkout/sessions",
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${stripeKey}`,
          "Content-Type": "application/x-www-form-urlencoded",
          "Idempotency-Key": `ecocycle-checkout-${checkoutId}`,
        },
        body: form,
      },
    );
    if (!stripeResponse.ok) {
      // Definite validation/auth failures create no payable session.
      if ([400, 401, 403, 404, 422].includes(stripeResponse.status)) {
        stripeRequestStarted = false;
      }
      throw new Error(`Stripe rejected checkout (${stripeResponse.status}).`);
    }
    const session = await stripeResponse.json();
    stripeSessionId = session.id;
    if (
      typeof stripeSessionId !== "string" || typeof session.url !== "string"
    ) {
      throw new Error("Stripe did not return a checkout URL.");
    }
    const { error: attachError } = await db.rpc(
      "marketplace_attach_stripe_session",
      {
        p_checkout_id: checkoutId,
        p_session_id: stripeSessionId,
      },
    );
    if (attachError) throw attachError;
    return json({ checkout_id: checkoutId, url: session.url });
  } catch (error) {
    const released = await releaseFailedCheckout(
      db,
      stripeKey,
      checkoutId,
      stripeSessionId,
      stripeRequestStarted,
    );
    console.error("Marketplace checkout failed", error);
    return json({
      checkout_id: !released ? checkoutId : undefined,
      error: checkoutId && !released
        ? "Payment setup needs reconciliation. Do not pay again; check payment status or contact support."
        : "Could not start payment. Please retry.",
    }, 500);
  }
});
