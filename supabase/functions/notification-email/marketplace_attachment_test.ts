import { createClient } from "npm:@supabase/supabase-js@2";
import nodemailer from "npm:nodemailer@10.3.1";
import { marketplaceAttachment } from "./marketplace_attachment.ts";
import { emailContent } from "./content.ts";

const id = "12345678-1111-2222-3333-123456789abc";
const base = {
  event_key: "return_update",
  related_type: "order",
  related_id: id,
  delivery_id: id,
  recipient_id: id,
};
function client(state: string, recipient = id) {
  return createClient("http://localhost.invalid", "test", {
    auth: { autoRefreshToken:false, persistSession:false, detectSessionInUrl:false },
    global: {
      fetch: (input) => {
        const url = new URL(String(input)), q = url.searchParams;
        const rows: Record<string, unknown> = {
          notification: { dedupe_key: "return_update:" + id + ":" + state },
          orders: {
            order_id: id,
            discount_cents: 500,
            order_item: [{
              quantity: 1,
              subtotal: 17,
              product_snapshot: { product_name: "QA sample device" },
            }],
          },
          payment: {
            payment_id: "81dcc469-qa",
            paid_at: "2026-11-25T16:16:00Z",
            amount: 12,
            transaction_ref: "QA-SANDBOX",
          },
          return_request: {
            refund_amount: 12,
            refund_ref: "QA-REFUND",
            refunded_at: "2026-11-25T16:20:00Z",
          },
        };
        const table = url.pathname.split("/").pop()!;
        if (
          table === "orders" &&
          q.get("customer.user_id") !== ("eq." + recipient)
        ) {
          return Promise.resolve(
            Response.json({ message: "recipient mismatch" }, { status: 406 }),
          );
        }
        if (
          table === "return_request" &&
          (q.get("status") !== "eq.refunded" ||
            q.get("return_id") !== "eq." + id)
        ) throw Error("Unscoped return");
        return Promise.resolve(Response.json(rows[table]));
      },
    },
  });
}
Deno.test("receipt is a MIME attachment on paid and confirmed refund emails only", async () => {
  const smtp = nodemailer.createTransport({
    streamTransport: true,
    buffer: true,
    newline: "windows",
  });
  for (
    const [event, state, kind] of [
      ["order_paid", "approved", "payment"],
      ["return_update", "refunded", "refund"],
      ["return_update", "approved", ""],
      ["return_update", "received", ""],
      ["order_shipped", "", ""],
    ]
  ) {
    const file = await marketplaceAttachment(client(state), {
      ...base,
      event_key: event,
    });
    if (Boolean(file) !== Boolean(kind)) {
      throw Error("Wrong receipt attachment");
    }
    const mail = await smtp.sendMail({
      from: "qa@example.invalid",
      to: "customer@example.invalid",
      ...emailContent(
        kind === "refund" ? "Refund sent" : kind === "payment" ? "Payment receipt ready" : "Order update",
        kind === "refund" ? "RM 12.00 for ORD-12345678 was refunded to your original payment method. Reference QA-REFUND."
          : kind === "payment" ? "Receipt RC-81DCC469 for ORD-12345678 (RM 12.00) is saved under My orders."
          : "Your order was updated.", "order", !!file),
      attachments: file ? [file] : [],
    });
    if (!(mail.message instanceof Uint8Array)) throw Error("Expected a buffered message");
    const mime = mail.message.toString();
    if (
      kind &&
      (!mime.includes("Content-Disposition: attachment") ||
        !mime.includes("application/pdf") ||
        !mime.includes("EcoCycle-RC-81DCC469-" + kind + ".pdf") ||
        !mime.includes("JVBER"))
    ) throw Error("Missing PDF in actual MIME");
    if (kind && Deno.env.get("PDF_QA_DIR")) {
      await Deno.writeFile(
        Deno.env.get("PDF_QA_DIR") + "/marketplace-" + kind + ".eml",
        mail.message,
      );
    }
  }
});
Deno.test("different recipient cannot get the customer's PDF", async () => {
  try {
    await marketplaceAttachment(client("refunded", "other-user"), base);
  } catch (error) {
    if (String(error).includes("Customer order unavailable")) return;
    throw error;
  }
  throw Error("Unexpected customer receipt");
});
