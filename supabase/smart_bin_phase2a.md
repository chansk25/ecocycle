> Historical Phase 2A contract: after applying the owner-approved single-code
> admin migration, bins use `bin_code` only and QR issuance/provisioning use
> `p_bin_code text`. The current directory also has one four-value `status`
> field; the old operating-status field is retired. See [current contract](../docs/smart_bin_admin_management.md).
> Do not rerun the original Phase 2A SQL over that newer schema.

# Smart Bin Phase 2A: QR session database and backend

Status: implemented locally on `master`, **not applied to shared Supabase and not
deployed**. Owner approval is required for either operation. The Flutter QR page
is integrated locally in [Phase 2B](smart_bin_phase2b.md) and handles unavailable
backend features. No physical device or AI model was tested.

## Scope and report mapping

This phase implements Project 1 section 4.2.2 `qr_code_session` and
`disposal_record`, retaining every original attribute. The Smart Bin report's
sections 3.3/3.5, 4.4.4, 4.5.7 and 4.7.1 require identity/bin checks, expiry,
single-use sessions and review before rewards. The physical bin scans the QR
shown by the app; the app does not scan a permanent bin QR.

`smart_bin_phase2a_20261104.sql` requires the existing `profiles`, `customer`,
`bin_location` and singular `smart_bin` tables. It does not run `schema.sql`,
seed/replace SB-JHR-001, change Phase 1 table policies, or modify teammate flows.
It can be reapplied without erasing sessions, disposals or device identities.
Its DDL/function changes are inside one transaction.

## Data and security decisions

- Dictionary IDs use UUIDs consistently with the application. A customer's
  `customer_id` is resolved via `customer.user_id = auth.uid()`, not assumed equal.
- `expired_at` retains its dictionary name. QR validity is 120 seconds; a refreshed
  QR replaces the previous active QR. A customer can have only one active QR.
- QR format: `ecocycle:disposal:v1:<qr_session_id>:<secret>`. The 64-character hex
  secret contains 244 random bits from two cryptographic UUIDs. Only a SHA-256
  hash is stored, in the inaccessible `smart_bin_private.session_secret` table.
  The raw QR is returned once, never logged. If the response is lost or the app
  restarts, request a replacement after the throttle interval.
- Each bin has one active device identity and a separate random secret. Provision
  and revoke are service-role-only RPCs. Rotation revokes the previous identity;
  devices never receive a Supabase service key. Raw credentials must be stored
  outside source control and must not appear in screenshots or diagnostics.
- Customers/admins can read their own/all session and disposal metadata through
  RLS. Inactive users and collectors cannot read these records. No app role can
  directly insert/update/delete them, inspect secrets, provision a device, or
  invoke device RPCs (even an administrator uses an approved backend operation).
- Profile/customer locks serialize issuance per customer. Device and bin locks
  serialize verification/recording. Unique constraints protect request/event IDs
  and one disposal per QR. Provisioning follows device-before-bin lock ordering.
- Expiry is checked using the wall clock after lock acquisition, not transaction
  start time. Issuance is limited to one per 5 seconds and 30 per hour per customer.
  Authenticated device calls share a 60/minute limit; expected denials return
  values so failed QR attempts still consume that limit. Unauthenticated traffic
  must also have infrastructure-level protection before a public hardware rollout.
- Availability requires an active location, `normal`/`almost_full` bin below 90%,
  telemetry at most 5 minutes old (not future dated), and an authenticated device
  heartbeat at most 90 seconds old. These are initial backend policy values, not
  calibrated hardware claims. Manually updated fill levels alone do not prove
  device connectivity. Heartbeats do not overwrite fill levels or bin timestamps.
  QR use also requires a sample received by the telemetry RPC for that active
  device; heartbeat plus manually edited bin data is insufficient.
- The `telemetry` action accepts calibrated fill percentage, UTC `sampled_at`,
  and an increasing safe-integer sequence persisted in ESP32 NVS across reboots.
  The backend alone derives `normal` (<70%), `almost_full` (70 to <90%), or `full`
  (>=90%) and stamps `last_updated` with server receipt time. It preserves a
  maintenance override and location operating status. Valid telemetry also
  refreshes the device heartbeat. Duplicates never refresh either timestamp;
  changed duplicates, backward sequences/sample times, invalid percentages and
  samples older than 60 seconds or over 5 seconds ahead are rejected. Synchronize
  the hardware clock before sampling and reprovision if the persisted sequence
  is lost. Suggested Phase 4 cadence: calibrated samples every 30 seconds;
  send a heartbeat between samples only if needed. No firmware is included here.
  Disconnects block QR use through freshness checks; a separate future monitor
  must mark the displayed status offline if required. No offline job is installed.
- Private transactional events record creation, cancellation, invalid QR attempts,
  verification, pending disposals, provisioning and revocation without secrets.
  Phase 7 can expose an authorized administrator view of these events.

## Lifecycle and reward boundary

| Event | QR state | Disposal state | Points |
| --- | --- | --- | --- |
| Issue | `active` | No record | None |
| Replace/cancel | `failed`, reason recorded | No record | None |
| Expire before scan | `expired` | No record | None |
| Valid device scan | `used`; evidence deadline = verification + 5 minutes | No record | None |
| Device reports a physical deposit within deadline | Remains `used`, closes | `pending`, `item_type=unclassified`, `verified_at=NULL` | None |
| No deposit before deadline | Remains `used`, closes with `no_disposal_event` | No record | None |
| Future AI/admin verification | Remains consumed | Future trusted logic may accept/reject/review | Only Phase 6 may award |

`used` means QR consumed, never "disposal accepted". No Phase 2A endpoint can set
`accepted`, set `verified_at`, classify an item, supply a weight, or award points.
The device event is an assertion of a deposit, not validated AI/weight evidence.
One item/event per session is the initial contract. The future verifier must
require actual evidence, supported category, active-account eligibility and the
applicable rules. Even an accepted row is not permission for the client to credit
a wallet. There is deliberately no reward table, reward trigger or award RPC here.

`qr_session_id` is now NOT NULL following the owner's review, strengthening the
report's nullable constraint. The migration fails if existing null references
need reconciliation; it never backfills fabricated sessions. `item_type` stays non-null.
The live RPC always supplies a verified QR and uses explicit `unclassified`
until a later verifier identifies the item. `disposed_at` is server receipt time;
it is not a hardware measurement timestamp. The additional `verified_at` is null
until future authoritative verification. The database forbids `accepted` with
missing verification time or an unclassified item.

## Customer API (Supabase RPC, normal authenticated JWT)

- `create_smart_bin_qr_session(p_bin_id uuid)` -> `qr_session_id`, `bin_id`,
  `session_status`, `created_at`, `expired_at`, `server_time`, `qr_payload`.
- `cancel_smart_bin_qr_session(p_qr_session_id uuid)` -> void; only the owner's
  active session can be cancelled. Used sessions cannot be reopened or cancelled.
- Read/subscribe to `qr_code_session` and `disposal_record` using their primary
  keys, filtered by the customer's resolved ID. RLS is the security boundary.
  Both are added to the Realtime publication if it exists. No secret is published.
- UI must hide the QR when `expired_at` passes, refetch on resume/reconnect, and
  display errors rather than claiming success. An expired row can retain the
  stored `active` label until a check/maintenance call; the server always rejects
  it based on `expired_at`. Do not rely solely on the stored status string.

## Device API (Edge Function `smart-bin-device`)

POST JSON with `Authorization: Bearer <device_id>.<device_secret>`. Payloads are
limited to 1 KiB and unknown fields are rejected. This endpoint has no provisioning,
acceptance, reward, arbitrary RPC or simulation action. Its new telemetry and
abort actions are also restricted to the authenticated device's own bin.

```json
{"action":"heartbeat"}
```

```json
{"action":"telemetry","sequence":1,"fill_level":42.5,"sampled_at":"2026-11-05T01:00:00.000Z"}
```

The timestamp above illustrates the format only: send the current measured UTC
time. Caller-supplied `bin_id`, `status`, `last_updated` or reward fields are refused.

```json
{"action":"verify","qr_payload":"<scanned payload>","request_id":"<new UUID>"}
```

```json
{"action":"record_disposal","qr_session_id":"<verified session UUID>","event_id":"<persistent deposit event UUID>"}
```

Persist a request/event UUID before sending and reuse it for retries. A successful
first verification returns `actuate=true`; an exact retry returns `actuate=false`
and `replayed=true`. Other reuse is rejected. Firmware must also persist handled
session IDs so duplicated delivery of an original response cannot actuate twice.
If the first reply was lost, the exact verification retry reports the existing
authorization with `actuate=false` and `recovery_action=abort_then_new_qr` while
the operation is open. A closed/timed-out session returns `session_closed`.
Do not reinterpret a replay as permission to open. Transport errors are never success.

After reconciling that the compartment is safely closed and no item was deposited,
the same device can submit the original request ID to release the attempt early:

```json
{"action":"abort_session","qr_session_id":"<session UUID>","request_id":"<original verification request UUID>"}
```

This closes the consumed session without reopening it, creates no disposal/points,
is retry-safe, and refuses another device/request or an already-recorded disposal.
The customer can then generate a new QR, subject to the issuance throttle. If a
deposit did occur, record it instead. If physical state is uncertain after a reboot,
require operator reconciliation; never automatically reopen or discard a deposit.
If abort cannot reach the server, the 5-minute timeout remains the safe fallback.
Exactly-once physical actuation cannot be guaranteed by HTTP retries alone.

A record retry returns the existing disposal ID, including after the evidence
deadline, provided it is the exact already-recorded event. Changed/rebound event
IDs are rejected. A bin becoming full or an account closing after authorization
does not discard an already-authorized physical deposit within the deadline; its
record remains pending and still cannot earn points. Device revocation denies
all further calls, including retries.

HTTP statuses: 200 success, 400 malformed/unsupported body, 401 invalid device,
405 wrong method, 409 lifecycle/availability conflict, 413 oversized body, 415
wrong media type, 429 rate limit, 503 backend failure. Responses use `no-store`.
QR failures deliberately do not disclose foreign sessions. Database errors and
credentials are not echoed to callers or logged by this handler.

## Operations requiring separate approval

Local review verified `auth_setup.sql` defines `current_app_role()` as SECURITY
DEFINER with an empty search path, resolving only the active profile for
`auth.uid()`. Authenticated callers can execute it; anonymous execution is denied
by the installed grants. Tests cover own/foreign customer rows, active admins,
collectors, inactive profiles and absent identities. The shared helper is unchanged.
The older definition in legacy `schema.sql` lacks these protections: do not run
it after auth setup. Confirm the actual hosted helper and Phase 1 bin table
grants/RLS before deployment. This migration does not replace those existing
table policies or claim their hosted configuration has been verified.

1. Compare the shared schema, policies, publication and deployed functions with
   the supplied snapshot. Confirm no conflicting QR/disposal structures now exist.
2. Review and approve this migration and the added attributes in the contract.
   Apply it through a trusted SQL session only after approval. Do not run the
   test bootstrap, fixtures or legacy `schema.sql` against the shared project.
3. Approve deployment of `smart-bin-device`. Only this function has
   `verify_jwt=false` in `config.toml`, because its bearer is a per-device credential,
   not a customer JWT. The function always delegates authentication to protected
   SQL. Do not disable JWT checks for unrelated functions.
4. Use existing server-only `SUPABASE_URL` and server secret configuration; the
   implementation supports the existing `api_keys.ts` secret-key conventions.
   No existing credentials have been changed or new production credentials issued.
5. Provision a real bin device with `provision_smart_bin_device(p_bin_id,p_label)`
   only after approval, securely transfer its one-time credential, and test
   authenticated telemetry/heartbeat before enabling customer QR use. Revocation uses
   `revoke_smart_bin_device(p_device_id)`; rotation calls provision again.
6. Optionally schedule service-only `expire_smart_bin_sessions()`. No schedule is
   installed in Phase 2A. Correct expiry enforcement does not depend on this job.
7. Verify real hosted RLS, Realtime, gateway configuration and simultaneous-client
   contention before rollout; then perform scanner/actuator tests in Phase 4.

If migration execution fails, its transaction rolls back. After successful use,
prefer a reviewed forward fix; do not drop evidence tables to roll back code.
Disabling the device endpoint/revoking a device can stop new intake while retaining
records. Existing account erasure disables the profile, which denies new sessions
and customer reads. Retention/anonymization of the new operational records needs
an explicit Phase 7 policy; existing deletion routines were not rewritten here.

## Local validation

Use the already pinned PGlite dependency in `tool/qa/package-lock.json` and Node 24
(native TypeScript stripping for the shared HTTP handler). These commands use no
live database and write no preview/result files:

```powershell
node tool/qa/smart_bin_phase2a_test.mjs
node --test tool/qa/smart_bin_device_http_test.mjs
node tool/qa/feedback_security_test.mjs
node tool/qa/marketplace_feedback_test.mjs
node tool/qa/collector_timetable_test.mjs
```

The new SQL suite installs the existing 26 migration files before this migration,
uses distinct Auth/customer IDs, and tests actual SQL grants, RLS, hashes, state
changes, expiry, rate limits, deduplication, bin locking outcomes and no point
changes. PGlite is a single-connection fixture, not hosted Supabase: it does not
prove simultaneous transaction behavior, GoTrue, PostgREST, Edge deployment,
Realtime delivery, hardware, or AI. The HTTP tests execute the shared handler and
mock transport; Deno deployment remains untested.

See `shared_reward_design_proposal.md` for the updated Phase 3 design awaiting
approval. No reward database implementation is included in this migration.
