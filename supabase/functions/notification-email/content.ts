export { certificatePdf, buybackReceiptPdf, marketplaceReceiptPdf } from "../_shared/pdf/documents.ts";

export function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
}

export function emailContent(subject: string, message: string, relatedType?: string, receiptAttached = false) {
  const attachmentNote = receiptAttached ? "Your PDF receipt is attached. " : "";
  const footer = relatedType === "order"
    ? attachmentNote + "Find your receipt in EcoCycle: My orders → Details & receipt → View receipt. It shows the amount paid, any refund and the net payment."
    : "Open EcoCycle to view the latest booking, order or certificate details. This mailbox does not process cancellations or refunds.";
  return {
    subject: subject.replace(/[\r\n]/g, " ").slice(0, 160),
    text: `${message}\n\n${footer}`,
    html: `<div style="font:16px Arial,sans-serif;color:#102b2a;max-width:600px;margin:auto"><h2 style="color:#009e75">EcoCycle</h2><h3>${escapeHtml(subject)}</h3><p style="white-space:pre-line">${escapeHtml(message)}</p><hr><p style="font-size:12px;color:#526568">${footer}</p></div>`,
  };
}

// Definite SMTP rejection is retryable. A connection loss after DATA may mean
// that Gmail accepted the message, so an administrator must check before retry.
export function classifyMailError(error: unknown): "failed" | "delivery_unknown" {
  const e = error as { command?: string; responseCode?: number; code?: string };
  if (e.responseCode && e.responseCode >= 400) return "failed";
  if (["EAUTH", "EDNS", "ECONNECTION"].includes(e.code ?? "")) return "failed";
  if (["CONN", "EHLO", "HELO", "AUTH", "AUTH PLAIN", "AUTH LOGIN", "MAIL FROM", "RCPT TO"].includes(e.command ?? "")) return "failed";
  return "delivery_unknown";
}

// A return can generate several updates. Only its terminal refund event owns a receipt.
export function refundIdForReceipt(dedupe: string | null) {
  return /^return_update:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):refunded(?::copy:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})?$/i.exec(dedupe ?? "")?.[1];
}
