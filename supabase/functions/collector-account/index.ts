import { createClient } from "npm:@supabase/supabase-js@2";
import nodemailer from "npm:nodemailer@10.3.1";
import { publishableKey, secretKey } from "../_shared/api_keys.ts";
import { classifyMailError, escapeHtml } from "../notification-email/content.ts";

const headers = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS", "Content-Type": "application/json" };
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers });
Deno.serve(async request => {
  if (request.method === "OPTIONS") return new Response(null, { headers });
  if (request.method !== "POST") return reply({ error: "POST required." }, 405);
  const url = Deno.env.get("SUPABASE_URL"), secret = secretKey(), anon = publishableKey();
  if (!url || !secret || !anon) return reply({ error: "Account service is not configured." }, 503);
  const db = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
  const body = await request.json().catch(() => ({}));
  if (body.action === "activate") {
    // Verify the code in an isolated Auth session. No credentials/tokens are logged or returned.
    const email = String(body.email ?? "").trim().toLowerCase(), password = String(body.password ?? ""), code = String(body.code ?? "");
    if (!/^\d{6}$/.test(code) || password.length < 8 || password.length > 72 || !/[A-Za-z]/.test(password) || !/\d/.test(password)) return reply({ error: "Use the 6-digit code and a password of 8-72 characters with a letter and number." }, 400);
    const { data: invitation } = await db.from("collector_invitation").select("user_id,activated_at").eq("email", email).maybeSingle();
    if (!invitation?.user_id || invitation.activated_at) return reply({ error: "No pending invitation. Ask your administrator to check or resend it." }, 400);
    const { data: identity } = await db.auth.admin.getUserById(invitation.user_id);
    const auth = createClient(url, anon, { auth: { persistSession: false, autoRefreshToken: false } });
    const { data, error } = await auth.auth.verifyOtp({ email, token: code, type: identity.user?.email_confirmed_at ? "magiclink" : "invite" });
    if (error || data.user?.id !== invitation.user_id || !data.session) return reply({ error: "The code is invalid or expired. Ask your administrator for a new invitation." }, 400);
    try {
      const { data: profile } = await db.from("profiles").select("role,status,deleted_at").eq("id", data.user.id).single();
      if (profile?.role !== "collector" || profile.status !== "invited" || profile.deleted_at) return reply({ error: "This staff account is unavailable. Contact your administrator." }, 403);
      const updated = await auth.auth.updateUser({ password });
      if (updated.error) return reply({ error: "Password could not be set. Request a new invitation and try another password." }, 400);
      const activated = await db.rpc("activate_invited_collector", { p_user_id: data.user.id });
      if (activated.error) return reply({ error: "Activation could not finish. Ask your administrator to resend the invitation." }, 409);
      return reply({ activated: true });
    } finally { await auth.auth.signOut(); }
  }
  const token = (request.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: login, error: loginError } = await db.auth.getUser(token);
  if (loginError || !login.user) return reply({ error: "Sign in as an administrator." }, 401);
  const { data: profile } = await db.from("profiles").select("role,status,deleted_at").eq("id", login.user.id).single();
  if (profile?.role !== "admin" || profile.status !== "active" || profile.deleted_at) return reply({ error: "Active administrator required." }, 403);
  if (!["create", "resend"].includes(body.action)) return reply({ error: "Unknown action." }, 400);
  const smtpUser = Deno.env.get("NOTIFICATION_SMTP_USER"), smtpPass = Deno.env.get("NOTIFICATION_SMTP_PASSWORD");
  if (!smtpUser || !smtpPass) return reply({ error: "Configure business email SMTP before inviting a collector." }, 503);
  const { data: invitation, error: reserved } = await db.rpc("reserve_collector_invitation", { p_actor: login.user.id, p_details: body, p_resend: body.action === "resend" });
  if (reserved) return reply({ error: reserved.message }, 409);
  let smtpStarted = false;
  try {
    let confirmed = false;
    if (invitation.user_id) {
      const { data } = await db.auth.admin.getUserById(invitation.user_id);
      confirmed = !!data.user?.email_confirmed_at;
    }
    const { data: link, error } = await db.auth.admin.generateLink({ type: confirmed ? "magiclink" : "invite", email: invitation.email, options: { data: { display_name: invitation.display_name, phone: invitation.phone } } });
    if (error || !link.user || !link.properties?.email_otp) throw new Error("Invitation generation failed.");
    if (!invitation.user_id) {
      // A competing public signup must never be promoted by an invite retry.
      if (Date.parse(link.user.created_at) < Date.parse(invitation.created_at) || link.user.email_confirmed_at) throw new Error("Email already registered; review Users & Roles.");
      const stamp = await db.auth.admin.updateUserById(link.user.id, { app_metadata: { collector_invitation_id: invitation.invitation_id } });
      if (stamp.error) throw new Error("Account provisioning could not finish.");
    } else if (link.user.id !== invitation.user_id) throw new Error("Invitation identity mismatch.");
    const provision = await db.rpc("provision_invited_collector", { p_invitation_id: invitation.invitation_id, p_user_id: link.user.id });
    if (provision.error) throw new Error("Account provisioning could not finish.");
    const code = link.properties.email_otp;
    const activationUrl = Deno.env.get("COLLECTOR_ACTIVATION_URL") || "ecocycle://activate-collector";
    const text = `Hello ${invitation.display_name},\n\nEcoCycle invited you to join as a Collector.\nYour activation code: ${code}\n\nOpen EcoCycle > Staff > Activate collector account. Enter your email, this code and choose your own password.\n${activationUrl ? `Or open ${activationUrl}\n` : ""}If the code expires, ask your administrator to resend the invitation. Never share your password.\n\nEcoCycle`;
    const transport = nodemailer.createTransport({ host: "smtp.gmail.com", port: 465, secure: true, auth: { user: smtpUser, pass: smtpPass }, connectionTimeout: 12000, socketTimeout: 15000, logger: false, debug: false });
    try {
      smtpStarted = true;
      const info = await transport.sendMail({ from: { name: "EcoCycle", address: smtpUser }, to: invitation.email, subject: "Activate your EcoCycle Collector account", text, html: `<div style="font:16px Arial;color:#153a30;max-width:560px;margin:auto"><h2>EcoCycle · Collector invitation</h2><p>Hello ${escapeHtml(invitation.display_name)},</p><p>Your activation code</p><p style="font-size:32px;letter-spacing:8px;font-weight:bold">${code}</p><p>Open EcoCycle → Staff → Activate collector account. Enter your email, code and choose your password.</p>${(activationUrl.startsWith("https://") || activationUrl === "ecocycle://activate-collector") ? `<p><a href="${escapeHtml(activationUrl)}">Open activation page</a></p>` : ""}<p>If the code expires, ask your administrator to resend the invitation.</p></div>` });
      if (!info.accepted?.length) throw { responseCode: 550 };
    } finally { transport.close(); }
    const saved = await db.from("collector_invitation").update({ delivery_status: "sent", last_sent_at: new Date().toISOString(), last_error: null }).eq("invitation_id", invitation.invitation_id);
    return reply({ status: saved.error ? "delivery_unknown" : "sent", message: saved.error ? "Email was accepted, but delivery status could not be saved. Check the recipient mailbox before resending." : "Invitation sent. The collector must activate their account." });
  } catch (error) {
    const status = smtpStarted ? classifyMailError(error) : "failed";
    const message = smtpStarted ? "Invitation delivery could not be confirmed. Check the mailbox before resending." : "Invitation could not be prepared. Check the account in Users & Roles, then retry the invitation.";
    await db.from("collector_invitation").update({ delivery_status: status, last_error: message }).eq("invitation_id", invitation.invitation_id);
    return reply({ status, error: message }, 409);
  }
});
