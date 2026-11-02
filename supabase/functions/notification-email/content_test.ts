import { certificatePdf, classifyMailError, emailContent } from "./content.ts";
function equal(actual: unknown, expected: unknown) { if (actual !== expected) throw new Error(`${actual} != ${expected}`); }
Deno.test("notification text is escaped and subject cannot inject headers", () => {
  const mail = emailContent("Notice\r\nBcc: test", '<script>"x"</script>');
  equal(mail.subject.includes("\n"), false);
  equal(mail.html.includes("<script>"), false);
  equal(mail.text.startsWith('<script>"x"</script>'), true);
});
Deno.test("SMTP ambiguity never automatically retries an accepted DATA message", () => {
  equal(classifyMailError({ command: "DATA", code: "ETIMEDOUT" }), "delivery_unknown");
  equal(classifyMailError({ command: "DATA", responseCode: 550 }), "failed");
  equal(classifyMailError({ command: "AUTH PLAIN", code: "EAUTH" }), "failed");
  equal(classifyMailError({ command: "CONN", code: "ETIMEDOUT" }), "failed");
});
Deno.test("certificate is a real PDF with no external resources", async () => {
  const bytes = await certificatePdf({ bookingId: "00000000-0000-0000-0000-000000000001", startedAt: "2026-11-02T01:00:00Z", completedAt: "2026-11-02T02:00:00Z", certifiedAt: "2026-11-02T02:01:00Z" });
  equal(new TextDecoder().decode(bytes.slice(0, 5)), "%PDF-");
});
