// Stripe Checkout returns the customer here after paying or cancelling.
// Supabase Edge Functions serve GET responses as text/plain (HTML is not
// rendered on the default functions domain), so the page is plain text.
Deno.serve((request) => {
  const state = new URL(request.url).searchParams.get("state");
  const cancelled = state === "cancel";
  const text = cancelled
    ? [
      "EcoCycle - You left checkout",
      "",
      "Return to EcoCycle to check your payment status.",
      "If checkout is still open, you can resume it or cancel the unpaid reservation.",
    ]
    : [
      "EcoCycle - Payment submitted",
      "",
      "Thank you. You can close this page.",
      "Go back to the EcoCycle app and tap Check payment status.",
      "Your order appears once Stripe confirms the payment. Do not pay again.",
    ];
  return new Response(text.join("\n") + "\n", {
    headers: { "Content-Type": "text/plain; charset=utf-8" },
  });
});
