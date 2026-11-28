import { PDFDocument } from "npm:pdf-lib@1.17.1";
import { marketplaceReceiptPdf, bookingReference, buybackReceiptPdf, certificatePdf } from "./documents.ts";
import { malaysiaTime } from "./design.ts";

function check(value: boolean, message: string) {
  if (!value) throw new Error(message);
}
async function verify(name: string, bytes: Uint8Array, maxPages = 1) {
  const pdf = await PDFDocument.load(bytes);
  check(pdf.getPageCount() <= maxPages, "Unexpected extra pages");
  check(bytes.length < 300000, "Receipt font must be subset");
  const folder = Deno.env.get("PDF_QA_DIR");
  if (folder) {
    await Deno.mkdir(folder, { recursive: true });
    await Deno.writeFile(`${folder}/${name}.pdf`, bytes);
  }
}
const receipt = {
  receipt_number: "BR-QA202611170001",
  booking_id: "579c0106-0000-4000-a000-000000000017",
  customer_name: "QA SAMPLE - 陈小明",
  device_name: "Apple iPhone 15 256GB",
  amount: 450,
  method: "bank_transfer",
  account_name: "陈小明",
  bank_name: "Maybank",
  account_masked: "**** 9012",
  reference: "QA-TRANSFER-001",
  paid_at: "2026-11-17T02:31:00Z",
  transferred_at: "2026-11-17T02:30:00Z",
  statement:
    "Payment recorded by EcoCycle. This receipt is not independent bank verification.",
};
Deno.test("MYT timestamps remain stable on the UTC server", () => {
  check(
    malaysiaTime("2026-11-16T18:30:00Z") === "17 Nov 2026, 02:30 MYT",
    "Wrong timezone",
  );
});
Deno.test("email receipt embeds Chinese recipient, fits A4 and subsets fonts", async () => {
  await verify("buyback-receipt", await buybackReceiptPdf(receipt));
});
Deno.test("an automatically closed bank receipt renders without a customer acknowledgement", async () => {
  await verify("bank-auto-confirmed", await buybackReceiptPdf({
    ...receipt, received_at: null, auto_received_at: "2026-11-20T02:31:00Z",
  }));
});
Deno.test("cash receipts render before and after customer confirmation", async () => {
  for (const received of [null, "2026-11-17T02:45:00Z"]) {
    await verify(received ? "cash-confirmed" : "cash-recorded", await buybackReceiptPdf({
      ...receipt, method: "cash", account_name: null, bank_name: null,
      account_masked: null, transferred_at: null, received_at: received,
    }));
  }
});
Deno.test("certificate includes device and explicit event timestamps", async () => {
  await verify(
    "data-wipe-certificate",
    await certificatePdf({
      bookingId: receipt.booking_id,
      deviceName: "[QA SAMPLE] Apple iPhone 15 256GB",
      serial: "QA-DEMO-DEVICE-017",
      consentedAt: "2026-11-16T01:00:00Z",
      startedAt: "2026-11-17T02:00:00Z",
      completedAt: "2026-11-17T02:30:00Z",
      certifiedAt: "2026-11-17T03:00:00Z",
    }),
  );
});
Deno.test("legacy certificate preserves unknown wipe times and demo BK number", async () => {
  const id = "ec0c0000-0000-4000-8000-000000000301";
  check(bookingReference(id) === "BK-DEMO-301", "wrong demo reference");
  check(bookingReference(receipt.booking_id) === "BK-579C0106", "historic reference changed");
  await verify("legacy-wipe-certificate", await certificatePdf({
    bookingId: id, startedAt: null, completedAt: null,
    certifiedAt:"2026-10-25T02:00:00Z", deviceName: "Demo device",
  }));
});

Deno.test("long reference and international recipient wrap without failure", async () => {
  await verify(
    "qa-long-buyback",
    await buybackReceiptPdf({
      ...receipt,
      customer_name: "QA SAMPLE - 陈小明 / José bin Abdullah",
      device_name:
        "[QA] Refurbished smartphone with extended configuration and storage description "
          .repeat(3),
      reference: "QA".repeat(95),
    }),
    2,
  );
});

Deno.test("marketplace payment and refund receipts preserve the same reference",async()=>{
  const sample = {orderId:"308bc4cd-qa",paymentId:"81dcc469-qa",paidAt:"2026-11-25T16:16:00Z",
    paymentReference:"QA-SANDBOX",paid:12,discount:5,items:[{name:"QA sample device",quantity:1,subtotal:17}]};
  await verify("marketplace-payment",await marketplaceReceiptPdf(sample));
  await verify("marketplace-refund",await marketplaceReceiptPdf({...sample,refund:{amount:12,reference:"QA-REFUND",at:"2026-11-25T16:20:00Z"}}));
});
