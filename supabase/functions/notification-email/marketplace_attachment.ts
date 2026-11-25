import type { SupabaseClient } from "npm:@supabase/supabase-js@2";
import { Buffer } from "node:buffer";
import { marketplaceReceiptPdf, refundIdForReceipt } from "./content.ts";

type Delivery = {
  event_key: string;
  related_type: string;
  related_id: string;
  recipient_id: string;
  delivery_id: string;
};

export async function marketplaceAttachment(db: SupabaseClient, row: Delivery) {
  if (
    row.related_type !== "order" ||
    !["order_paid", "return_update"].includes(row.event_key)
  ) return null;
  let refundId: string | undefined;
  if (row.event_key === "return_update") {
    const { data: notice, error } = await db.from("notification")
      .select("dedupe_key, notification_email_delivery!inner(delivery_id)")
      .eq("notification_email_delivery.delivery_id", row.delivery_id)
      .eq("recipient_id", row.recipient_id).eq("related_id", row.related_id)
      .single();
    if (error || !notice) throw new Error("Return notification unavailable.");
    refundId = refundIdForReceipt(notice.dedupe_key);
  }
  if (row.event_key === "order_paid" || refundId) {
    const { data: order, error: orderError } = await db.from("orders")
      .select(
        "order_id,discount_cents,customer!inner(user_id),order_item(quantity,subtotal,product_snapshot,marketplace_product(product_name))",
      )
      .eq("order_id", row.related_id).eq("customer.user_id", row.recipient_id)
      .single();
    if (orderError || !order?.order_item.length) {
      throw new Error("Customer order unavailable.");
    }
    const { data: payment, error: paymentError } = await db.from("payment")
      .select("payment_id,amount,transaction_ref,paid_at").eq(
        "order_id",
        order.order_id,
      )
      .in("payment_status", ["paid", "refunded"]).single();
    if (paymentError || !payment?.paid_at) {
      throw new Error("Confirmed payment unavailable.");
    }
    let refund;
    if (refundId) {
      const { data, error } = await db.from("return_request")
        .select("refund_amount,refund_ref,refunded_at")
        .eq("return_id", refundId).eq("order_id", order.order_id).eq(
          "status",
          "refunded",
        ).single();
      if (
        error || !data?.refunded_at || !data.refund_ref ||
        !(Number(data.refund_amount) > 0)
      ) throw new Error("Confirmed refund unavailable.");
      refund = {
        amount: Number(data.refund_amount),
        reference: data.refund_ref,
        at: data.refunded_at,
      };
    }
    const pdf = await marketplaceReceiptPdf({
      orderId: order.order_id,
      paymentId: payment.payment_id,
      paidAt: payment.paid_at,
      paid: Number(payment.amount),
      paymentReference: payment.transaction_ref,
      refund,
      discount: Number(order.discount_cents ?? 0) / 100,
      items: order.order_item.map((i) => {
        const listing = Array.isArray(i.marketplace_product)
          ? i.marketplace_product[0]
          : i.marketplace_product;
        return {
          name: i.product_snapshot?.product_name ?? listing?.product_name ??
            "Device",
          quantity: i.quantity,
          subtotal: Number(i.subtotal),
        };
      }),
    });
    const reference = payment.payment_id.slice(0, 8).toUpperCase();
    return {
      filename: `EcoCycle-RC-${reference}-${refund ? "refund" : "payment"}.pdf`,
      content: Buffer.from(pdf),
      contentType: "application/pdf",
    };
  }
  return null;
}
