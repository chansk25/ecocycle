Deno.serve((request) => {
  const state = new URL(request.url).searchParams.get("state");
  const cancelled = state === "cancel";
  const title = cancelled ? "Payment cancelled" : "Payment submitted";
  const message = cancelled
    ? "Return to EcoCycle and cancel the unpaid checkout to release the reserved item."
    : "Return to EcoCycle and tap Check payment status. Your order appears only after Stripe confirms payment.";
  return new Response(
    `<!doctype html><html lang="en"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title><body style="font:16px system-ui;padding:32px;max-width:440px;margin:auto;color:#102629"><h1>${title}</h1><p>${message}</p></body></html>`,
    {
      headers: { "Content-Type": "text/html; charset=utf-8" },
    },
  );
});
