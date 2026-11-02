import { PDFDocument, StandardFonts, rgb } from "npm:pdf-lib@1.17.1";

export function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
}

export function emailContent(subject: string, message: string) {
  const footer = "Open EcoCycle to view the latest booking, order or certificate details. This mailbox does not process cancellations or refunds.";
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

export async function certificatePdf(record: {
  bookingId: string; startedAt: string; completedAt: string; certifiedAt: string;
}): Promise<Uint8Array> {
  const doc = await PDFDocument.create();
  const page = doc.addPage([595, 842]);
  const font = await doc.embedFont(StandardFonts.Helvetica);
  const bold = await doc.embedFont(StandardFonts.HelveticaBold);
  page.drawText("EcoCycle", { x: 48, y: 776, size: 26, font: bold, color: rgb(0, .55, .4) });
  page.drawText("Data wipe completion certificate", { x: 48, y: 730, size: 21, font: bold });
  const lines = [
    `Certificate / booking ID: ${record.bookingId}`,
    `Wipe started (UTC): ${record.startedAt}`,
    `Wipe completed (UTC): ${record.completedAt}`,
    `Certificate issued (UTC): ${record.certifiedAt}`,
    "",
    "An EcoCycle administrator confirmed completion of the requested",
    "factory reset and data erasure after the home collection was completed.",
    "",
    "This record documents the administrator's completion confirmation.",
    "No independent forensic verification or external certification is implied.",
    "The matching certificate is available in EcoCycle Activity.",
  ];
  lines.forEach((line, i) => page.drawText(line, { x: 48, y: 680 - i * 25, size: 11, font }));
  doc.setTitle("EcoCycle data wipe completion certificate");
  return doc.save();
}
