import { EcoDocument, malaysiaTime } from "./design.ts";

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
  pdf.field("Booking", `BK-${String(r.booking_id).slice(0, 8).toUpperCase()}`);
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
  pdf.note("About this receipt", String(r.statement));
  pdf.paragraph(
    "View this payment in EcoCycle > Activity. Confirm receipt only after receiving the money.",
  );
  return pdf.save();
}

export type WipeCertificateRecord = {
  bookingId: string;
  startedAt: string;
  completedAt: string;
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
  pdf.field("Booking", `BK-${r.bookingId.slice(0, 8).toUpperCase()}`);
  pdf.field("Booking ID", r.bookingId);
  if (r.deviceName) pdf.field("Device", r.deviceName);
  if (r.serial) pdf.field("Serial / IMEI", r.serial);
  pdf.gap(16);
  pdf.section("Completion record");
  if (r.consentedAt) pdf.field("Consent recorded", malaysiaTime(r.consentedAt));
  pdf.field("Wipe started", malaysiaTime(r.startedAt));
  pdf.field("Wipe completed", malaysiaTime(r.completedAt));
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
