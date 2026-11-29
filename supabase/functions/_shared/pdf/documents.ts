import { EcoDocument, malaysiaTime } from "./design.ts";

export function bookingReference(id: string) {
  const seed = /^ec0c0000-0000-4000-8000-([0-9a-f]{12})$/i.exec(id);
  if (seed) return "BK-DEMO-" + seed[1].replace(/^0+(?=.)/, "").toUpperCase();
  return "BK-" + id.slice(0, 8).toUpperCase();
}

export async function buybackReceiptPdf(
  r: Record<string, unknown>,
): Promise<Uint8Array> {
  const values = Object.values(r).map((v) => String(v ?? ""));
  const pdf = await EcoDocument.create(
    "Buyback payout receipt",
    String(r.receipt_number),
    values,
  );
  const method = ({
    cash: "Cash on collection",
    duitnow: "DuitNow transfer",
    bank_transfer: "Bank transfer",
  } as Record<string, string>)[String(r.method)] ?? String(r.method);
  pdf.hero(
    "Accepted final amount",
    new Intl.NumberFormat("en-MY", {
      style: "currency",
      currency: "MYR",
      currencyDisplay: "narrowSymbol",
    }).format(Number(r.amount)).replace(/^RM\s*/, "RM "),
    r.method === "cash" ? "CASH RECORDED" : "TRANSFER RECORDED",
  );
  pdf.section("Collection details");
  pdf.field("Booking", bookingReference(String(r.booking_id)));
  pdf.field("Customer", r.customer_name);
  pdf.field("Device", r.device_name);
  pdf.gap();
  pdf.section("Payment details");
  pdf.field("Payment method", method);
  pdf.field("Recipient", r.account_name);
  pdf.field("Bank", r.bank_name);
  pdf.field("Account / DuitNow ID", r.account_masked);
  pdf.field("Transaction reference", r.reference);
  pdf.field("Recorded at", malaysiaTime(r.paid_at));
  if (r.transferred_at) {
    pdf.field("Transferred at", malaysiaTime(r.transferred_at));
  }
  if (r.auto_received_at) {
    pdf.field("Automatic confirmation (72 hours)", malaysiaTime(r.auto_received_at));
  } else if (r.method === "cash" || r.received_at) {
    pdf.field("Customer confirmation", r.received_at ? malaysiaTime(r.received_at) : "Awaiting confirmation when generated");
  }
  pdf.note("About this receipt", r.method === "cash"
    ? "The collector recorded a cash handover. The customer confirms receipt separately in Activity."
    : String(r.statement));
  pdf.paragraph(
    "View this payment in EcoCycle > Activity. Confirm receipt only after receiving the money.",
  );
  return pdf.save();
}

export type WipeCertificateRecord = {
  bookingId: string;
  startedAt: string | null;
  completedAt: string | null;
  certifiedAt: string;
  deviceName?: string;
  serial?: string;
  consentedAt?: string;
};
export async function certificatePdf(
  r: WipeCertificateRecord,
): Promise<Uint8Array> {
  const pdf = await EcoDocument.create(
    "Data wipe certificate",
    `WC-${r.bookingId.toUpperCase()}`,
    Object.values(r).map(String),
  );
  pdf.hero("Data handling record", "Wipe completed", "ISSUED");
  pdf.paragraph(
    "EcoCycle confirms that the requested factory reset and data erasure were completed after home collection and before refurbishment or resale.",
  );
  pdf.gap(20);
  pdf.section("Device & collection");
  pdf.field("Booking", bookingReference(r.bookingId));
  pdf.field("Booking ID", r.bookingId);
  if (r.deviceName) pdf.field("Device", r.deviceName);
  if (r.serial) pdf.field("Serial / IMEI", r.serial);
  pdf.gap(16);
  pdf.section("Completion record");
  if (r.consentedAt) pdf.field("Consent recorded", malaysiaTime(r.consentedAt));
  pdf.field("Wipe started", r.startedAt == null ? "Not recorded" : malaysiaTime(r.startedAt));
  pdf.field("Wipe completed", r.completedAt == null ? "Not recorded" : malaysiaTime(r.completedAt));
  pdf.field("Certificate issued", malaysiaTime(r.certifiedAt));
  pdf.field("Issued by", "EcoCycle administration");
  pdf.note(
    "Scope of this certificate",
    "This document records EcoCycle administrator confirmation. It does not imply independent forensic verification or external certification.",
  );
  pdf.paragraph(
    "The matching certificate is available in EcoCycle > Activity > View wipe certificate.",
  );
  return pdf.save();
}

export type MarketplaceReceipt = {
  orderId: string;
  paymentId: string;
  paidAt: string;
  paymentReference: string;
  paid: number;
  discount: number;
  items: { name: string; quantity: number; subtotal: number }[];
  refund?: { amount: number; reference: string; at: string };
};

export async function marketplaceReceiptPdf(r: MarketplaceReceipt) {
  const rm = (n: number) => "RM " + n.toFixed(2);
  const pdf = await EcoDocument.create("Marketplace receipt",
    "RC-" + r.paymentId.slice(0, 8).toUpperCase(), r.items.map(i => i.name));
  pdf.hero(r.refund ? "Amount refunded" : "Amount paid",
    rm(r.refund?.amount ?? r.paid), r.refund ? "REFUNDED" : "PAID");
  pdf.section("Order details");
  pdf.field("Order", "ORD-" + r.orderId.slice(0,8).toUpperCase());
  pdf.field("Paid at", malaysiaTime(r.paidAt));
  pdf.field("Payment reference", r.paymentReference);
  pdf.gap();
  pdf.section("Purchased items");
  for (const item of r.items) pdf.field("Qty " + item.quantity, item.name + "  /  " + rm(item.subtotal));
  pdf.gap();
  pdf.section("Payment summary");
  pdf.field("Items subtotal", rm(r.items.reduce((sum, item) => sum + item.subtotal, 0)));
  if (r.discount > 0) pdf.field("Voucher discount", "− " + rm(r.discount));
  pdf.field("Amount paid", rm(r.paid));
  if (r.refund) {
    pdf.field("Amount refunded", rm(r.refund.amount));
    pdf.field("Net paid", rm((Math.round(r.paid*100)-Math.round(r.refund.amount*100))/100));
    pdf.field("Refund reference", r.refund.reference);
    pdf.field("Refunded at", malaysiaTime(r.refund.at));
  }
  pdf.paragraph("View the latest receipt in EcoCycle > My orders > Details & receipt.");
  return pdf.save();
}
