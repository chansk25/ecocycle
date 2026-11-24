// Stripe returns here after checkout. A static HTTPS page can render the branded
// result even when the Supabase project's default domain only serves plain text.
Deno.serve((request) => {
  const raw = new URL(request.url).searchParams.get("state");
  const state = raw === "success" || raw === "cancel" ? raw : "unknown";
  const hosted = Deno.env.get("MARKETPLACE_RETURN_PAGE_URL");
  if (hosted && URL.canParse(hosted)) {
    const page = new URL(hosted);
    if (page.protocol === "https:") {
      // The deployment selects the destination. Only forward a known state.
      page.searchParams.set("state", state);
      return Response.redirect(page.toString(), 303);
    }
  }

  const instructions = {
    success: [
      "EcoCycle - Payment submitted",
      "Return to EcoCycle and tap Check payment status.",
      "Your order appears in My orders once Stripe confirms payment. Do not pay again.",
    ],
    cancel: [
      "EcoCycle - You left checkout",
      "Return to EcoCycle and check payment status.",
      "You can resume an open checkout or cancel the unpaid reservation.",
    ],
    unknown: [
      "EcoCycle - Check payment status",
      "Open EcoCycle to check your order.",
    ],
  };
  return new Response(instructions[state].join("\n\n"), {
    headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" },
  });
});
