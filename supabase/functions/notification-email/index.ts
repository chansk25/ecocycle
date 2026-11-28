import { marketplaceAttachment } from "./marketplace_attachment.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import nodemailer from "npm:nodemailer@10.3.1";
import { Buffer } from "node:buffer";
import { timingSafeEqual } from "node:crypto";
import { publishableKey, secretKey } from "../_shared/api_keys.ts";
import { buybackReceiptPdf, certificatePdf, classifyMailError, emailContent } from "./content.ts";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-notification-worker-key",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });
function workerAuthorized(request: Request) {
  const expected = Deno.env.get("NOTIFICATION_WORKER_KEY");
  const supplied = request.headers.get("x-notification-worker-key");
  if (!expected || !supplied) return false;
  const a = Buffer.from(expected), b = Buffer.from(supplied);
  return a.length === b.length && timingSafeEqual(a, b);
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response(null, { headers });
  if (request.method !== "POST") return json({ error: "POST required." }, 405);
  const url = Deno.env.get("SUPABASE_URL"), anon = publishableKey(), service = secretKey();
  if (!url || !anon || !service) return json({ error: "Service is not configured." }, 503);
  const db = createClient(url, service, { auth: { persistSession: false } });
  let authClient;
  if (!workerAuthorized(request)) {
    const authorization = request.headers.get("Authorization") ?? "";
    const token = authorization.replace(/^Bearer\s+/i, "");
    const auth = createClient(url, anon);
    const { data, error } = await auth.auth.getUser(token);
    if (error || !data.user) return json({ error: "Sign in again." }, 401);
    const { data: profile } = await db.from("profiles").select("role,status,deleted_at").eq("id", data.user.id).maybeSingle();
    if (profile?.role !== "admin" || profile?.status !== "active" || profile.deleted_at) return json({ error: "Active administrator required." }, 403);
    authClient = createClient(url, anon, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false } });
  }
  const smtpUser = Deno.env.get("NOTIFICATION_SMTP_USER");
  const smtpPassword = Deno.env.get("NOTIFICATION_SMTP_PASSWORD");
  // Do not claim or consume retry attempts while SMTP is not set up.
  if (!smtpUser || !smtpPassword) return json({ error: "Add NOTIFICATION_SMTP_USER and NOTIFICATION_SMTP_PASSWORD in Edge Function Secrets." }, 503);
  const body = await request.json().catch(() => ({}));
  if (body.mode === "test") {
    if (!authClient) return json({ error: "Owner sign-in required for a test." }, 403);
    const { error } = await authClient.rpc("owner_queue_email_test");
    if (error) return json({ error: error.message }, 403);
  }
  const { data: queue, error: claimError } = await db.rpc("claim_notification_emails", { p_limit: 5 });
  if (claimError) return json({ error: "Email queue unavailable. Check the email SQL migration." }, 503);
  const transport = nodemailer.createTransport({
    host: "smtp.gmail.com", port: 465, secure: true,
    auth: { user: smtpUser, pass: smtpPassword },
    connectionTimeout: 12000, greetingTimeout: 12000, socketTimeout: 15000,
    logger: false, debug: false,
  });
  const results: { delivery_id: string; status: string }[] = [];
  for (const row of queue ?? []) {
    let outcome = "failed", providerId: string | null = null, safeError: string | null = null;
    let smtpStarted = false;
    try {
      const attachments = [];
      if (row.event_key === "payout_paid" && row.related_type === "booking") {
        const { data: payout, error } = await db.from("buyback_payout")
          .select("customer_id,payout_status,receipt_snapshot,received_at,auto_received_at").eq("booking_id", row.related_id).single();
        const { data: customer } = await db.from("customer").select("user_id").eq("customer_id", payout?.customer_id ?? "").maybeSingle();
        if (error || payout?.payout_status !== "paid" || !payout.receipt_snapshot || customer?.user_id !== row.recipient_id) throw new Error("Payout receipt unavailable.");
        const pdf = await buybackReceiptPdf({ ...payout.receipt_snapshot, received_at: payout.received_at, auto_received_at: payout.auto_received_at });
        attachments.push({ filename: `EcoCycle-${payout.receipt_snapshot.receipt_number}.pdf`, content: Buffer.from(pdf), contentType: "application/pdf" });
      }
      if (row.event_key === "wipe_certificate" && row.related_type === "booking") {
        const { data: wipe, error: wipeError } = await db.from("data_wipe_consent")
          .select("wipe_started_at,wipe_completed_at,certified_at,consented_at").eq("booking_id", row.related_id).single();
        const { data: booking, error: bookingError } = await db.from("booking_appointment")
          .select("customer_id,booking_status,item_id").eq("booking_id", row.related_id).single();
        const { data: customer } = await db.from("customer").select("user_id").eq("customer_id", booking?.customer_id ?? "").maybeSingle();
        if (wipeError || bookingError || !wipe?.certified_at || booking?.booking_status !== "completed" || customer?.user_id !== row.recipient_id) {
          throw new Error("Certificate unavailable.");
        }
        const [{ data: device }, { data: handover }] = await Promise.all([
          db.from("e_waste_item").select("brand,model,capacity").eq("item_id", booking.item_id).maybeSingle(),
          db.from("pickup_handover").select("device_serial").eq("booking_id", row.related_id).maybeSingle(),
        ]);
        const pdf = await certificatePdf({ bookingId: row.related_id, startedAt: wipe.wipe_started_at, completedAt: wipe.wipe_completed_at, certifiedAt: wipe.certified_at,
          consentedAt: wipe.consented_at, deviceName: device ? [device.brand, device.model, device.capacity].filter(Boolean).join(" ") : undefined,
          serial: handover?.device_serial ?? undefined });
        attachments.push({ filename: `EcoCycle-Wipe-${row.related_id}.pdf`, content: Buffer.from(pdf), contentType: "application/pdf" });
      }
      const marketplace = await marketplaceAttachment(db, row);
      if (marketplace) attachments.push(marketplace);
      smtpStarted = true;
      const info = await transport.sendMail({
        from: { name: "EcoCycle", address: smtpUser }, to: row.to_email,
        messageId: `<ecocycle-${row.delivery_id}@${smtpUser.split("@")[1]}>`,
        ...emailContent(row.subject, row.message, row.related_type, marketplace !== null), attachments,
      });
      if (!info.accepted?.length) throw { responseCode: 550 };
      outcome = "sent";
      providerId = info.messageId;
    } catch (error) {
      outcome = smtpStarted ? classifyMailError(error) : "failed";
      safeError = !smtpStarted ? "Document preparation failed; check completed payout/wipe and recipient records."
        : outcome === "delivery_unknown" ? "SMTP confirmation was lost. Check Gmail Sent before manually retrying."
        : "SMTP rejected the message or connection. Check Gmail App Password, sender and recipient settings.";
    }
    const { error } = await db.rpc("finish_notification_email", {
      p_delivery_id: row.delivery_id, p_claim_token: row.claim_token,
      p_status: outcome, p_message_id: providerId, p_error: safeError,
    });
    // An accepted email with a failed database acknowledgement must not be resent.
    results.push({ delivery_id: row.delivery_id, status: error ? "acknowledgement_pending" : outcome });
  }
  transport.close();
  return json({ processed: results.length, deliveries: results });
});
