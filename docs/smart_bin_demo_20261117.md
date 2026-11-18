# Smart Bin demo workflow — applied 17 November 2026

**Design revised by the owner:** future customer demo attempts should use normal
QR/disposal records and the normal reward wallet, with admin using the ordinary
record lists. The connected revision was applied on 17 November 2026 after
separate SQL approval. See [current revision](smart_bin_connected_demo_20261117.md).
The isolated implementation below remains a historical description; old sandbox
data is retained and is not automatically copied or credited.

The owner subsequently removed weighing from Smart Bin scope. See the
[item-type reward revision](smart_bin_item_type_rewards_20261117.md), applied
after separate SQL approval. Weight-based steps below are historical.

The demo presentation now matches the real disposal page: the customer layout
uses the same shared green header, three-step progress bar and guidance widgets,
with matching bin summary, separate QR card, status badges and disposal history
cards. The customer column matches the real 390px maximum width; admin uses the
existing wider header/layout. A visible Demo mode strip and labelled controls
remain. History cards open a themed details dialog that masks data after access
loss. QR activity is the admin tab label (the database session names are unchanged).
This presentation update needs no SQL or data changes.

Demo notices now name the actual action, for example “Demo QR generated
successfully!”, rather than the generic update title. Bin summary status badges
align to the same right edge as their fill values, matching the real page.
Both customer and administrator demo views now offer Disposal records / QR
activity choices. QR activity displays the latest persisted demo session and a
themed detail window with its status, creation/expiry/scan/deposit-deadline/closure
times. It does not display the QR payload or secret hash. The window masks data
after account/access changes or replacement/reset of that session. The view
explicitly states that only the latest demo QR is kept; this does not introduce
a historical QR archive. Existing live schemas/functions and real activity are
unchanged. Validation: 54 focused tests and Flutter analysis passed.

Rendered fixture previews are stored outside the repository:
[customer QR](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-demo-design-2026-11-17/demo-qr-light.png),
[narrow dark](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-demo-design-2026-11-17/demo-narrow-dark.png),
[admin records](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-demo-design-2026-11-17/demo-admin.png).

The debug app (or an explicit `--dart-define=ECOCYCLE_DEMO=true` build) adds
**Try demo workflow** on Customer → Dispose, and **Demo records** on Admin →
Disposals. These open a separate labelled sandbox in the app. Normal bin,
disposal, QR and rewards screens continue to use their existing real contracts.

## Setup after approved installation

1. Admin → Security → turn on the existing **Demo shortcuts** switch.
2. Admin → Disposals → Demo records → enter an existing customer's email and
   choose **Approve test account**. Approval is explicit; installation grants none.
3. Sign in as that customer → Dispose → **Try demo workflow**.
4. Choose a current Normal/Almost full bin with space and generate a demo QR.
   ESP32 connection and telemetry are replaced by the demo controls; the actual
   bin status, connection indicator and data are never changed.
5. **Demo: Scan QR**, then **Demo: Deposit item** (one confirmation). The scan
   alone creates no disposal/points. Deposit creates a pending demo record.
6. Choose a simulated item and weight, then **Demo: Accept item** or **Demo:
   Reject item**, with one confirmation. Accepted items receive calculated demo
   points; rejected items receive none. Inspect the demo wallet and record list.
7. Admin can select the same approved test account under Demo records to inspect
   its separate records and point balance. Reload or wait for the 10-second poll.
8. **Reset demo** clears only that customer's sandbox sessions, records and points
   after confirmation. Account approval remains. Admin may revoke approval; the
   existing demo history remains visible to admin. Turn off Demo shortcuts when done.

No customer account, bin, device, QR or disposal is automatically created by
installation. No device secret, real credential or real hardware connection is
created. Do not put live credentials or QR payloads in diagnostics/screenshots.

## Point calculations and limits

The default is explicitly **Sample demo rate: 10 points** per accepted accessory.
Supported simulated items are USB cables, phone chargers, wired earphones and
computer mice, matching the current collection scope. A user may instead preview
an existing Smart Bin rule for the chosen category. The preview uses its base,
weight, current campaign bonus, floor rounding and cap formula. It deliberately
allows inactive/historical versions for testing; it does not activate them or
claim their real eligibility dates are satisfied. All such points remain isolated.
The normal wallet, voucher, checkout, tier and reward ledger receive no writes.

The demo wallet/transactions preserve the original dictionary shapes, but are
JSON sandbox values, not public reward accounts/transactions. No redemption or
conversion RPC exists for demo points. The sandbox cannot be used to buy vouchers.
Up to 25 demo disposal records are kept per customer, then reset is required.
The sandbox keeps the current QR session and demo disposal/point history; it is
not a permanent QR session audit archive. Reset intentionally deletes this test data.

## Server and client checks

- Only active admins can approve/revoke test accounts or inspect other demo
  workspaces. Customers see/mutate only their own approved workspace. Collectors,
  missing identities, inactive customers and service-role callers cannot run steps.
- Every demo action checks the existing server demo switch plus explicit approval.
  Debug UI visibility is convenience, not the access control boundary.
- Demo QR prefix is `ecocycle:demo-disposal:v1:`; it is rejected by the real
  hardware endpoint. Only a SHA-256 hash is stored. The raw payload is returned once
  and retained in memory. Leaving/reloading may require an explicit QR refresh.
- QR expiry (120 seconds), selected-bin availability, ownership, replacement,
  cancellation and a five-minute scan-to-deposit window are checked on the server.
  Demo mode does not invoke the real device availability/rate/provisioning RPCs.
- Per-customer advisory locks serialize steps. Repeated scans/deposits/results
  return existing state; changed final results are rejected. Points post once.
  Profile/customer, approval and switch row locks coordinate revocation/closure.
- Access loss or failed checks clear cached customer state/QR. Late responses after
  account changes are discarded. Confirmation windows recheck identity/session.
- Missing installation shows a setup message. No fake success or automatic fallback
  occurs. Confirmations/results use the existing shared app dialog components.

## Installation and data contract

After separate explicit owner approval, only
`supabase/smart_bin_demo_20261117.sql` was installed and verified on the linked
ecoCycle project on 17 November 2026.
It creates the unexposed `smart_bin_demo_private` schema with **two new tables**:

| Table | Attributes |
| --- | --- |
| `access` | `customer_id`, `enabled`, `granted_by`, `updated_at` |
| `workspace` | `customer_id`, `state`, `updated_at` |

These are new operational entities, reported explicitly in the data contract.
`state` contains a complete current demo QR session (all original and Phase 2A
attributes), disposal records (all original/Phase 2A attributes), a demo wallet
(all five originals), and transactions (all seven originals plus current ledger
metadata). Bin references use the approved `bin_code` mapping. Device/event IDs
remain null because no hardware evidence exists. Extra demo record JSON values:
`demo`, `demo_weight_kg`, `demo_rule_id`, `demo_sample_rate`, `demo_points`.
The internal `qr_hash` value is removed from every client response.

Three new authenticated-only RPCs:

- `get_smart_bin_demo(uuid)` — own allowed state, or admin-selected workspace.
- `admin_set_smart_bin_demo_access(text,boolean)` — admin approval/revocation.
- `smart_bin_demo_step(text,text,uuid,text,uuid,text,text,numeric,uuid)` — demo
  create/scan/deposit/result/cancel/reset, always on the caller's own workspace.

All use an empty search path and server role checks. No app role receives schema
usage or direct table grants; RLS is enabled without client table policies.
The SQL changes no existing functions, policies, table columns, bin statuses,
real records, rewards, credentials, switch value or account approval. It deploys
no Edge Functions. CREATE statements fail safely if already installed; do not
rerun as a replacement.

## Verification boundary

Local tests cover customer/admin demo UI in desktop/light and mobile/dark themes,
single confirmations, sign-out, stale replies, setup failure, store JWT boundaries,
the full sandbox workflow, once-only points, ownership, access revocation, expiry,
cancellation, timed-out deposits, rate previews and preservation of real data and
existing functions. The real hardware handler rejects demo QR payloads.

Demo acceptance/recognition is explicitly simulated. The real trusted AI/evidence
acceptance-to-reward adapter and hardware calibration are still future work.
The sandbox verifies software transitions and calculations, not physical deposits,
real recognition accuracy, production reward eligibility or sensor measurements.
Notifications remain in the final phase. No account approvals or successful live
demo steps were executed during installation/verification.

Checks passed: **89 Flutter tests, 203 disposable local database scenarios,
9 device API tests, and Flutter analysis**. The database total includes the
existing migration/management/disposal suites and 18 new demo scenarios.
`tool/qa/smart_bin_demo_roles.sql` was tested in an enforced read-only local
transaction and is ready for post-installation checks without enabling demos,
approving accounts or running any demo step. Separate-connection contention
and actual browser sessions with hosted demo data have not been exercised.

The read-only live preflight confirmed that the new schema/functions do not
exist yet and the existing demo helper is executable by the function definer.
The project still has six bins (one archived), no devices, QR sessions or actual
disposal records. Non-sensitive evidence:
[read-only preflight](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-demo-2026-11-17/read-only-preflight.json).
The candidate SQL SHA256 is
`EC1C4AA97A4F785CB008B9F72472C74DCE45EE0664716C0A135AF1967536D249`.
## Approved live installation

The exact candidate file above was installed after approval. All three installed
function source hashes match the approved SQL; security-definer/empty-search-path
settings and authenticated-only grants were verified. Enforced read-only live
checks passed for admin/customer reads, denied non-admin approvals, denied
non-customer steps and denied collector/inactive/missing/anonymous/service-role
access. Both new tables have RLS enabled and no direct application access.

All existing data/function/column/policy/foreign-key fingerprints matched before
and after installation. The existing Demo shortcuts switch was already ON and
remained unchanged. Both sandbox tables are empty: zero approvals/workspaces.
No real bin, device, QR, disposal, wallet, ledger, profile-point or audit rows
were changed. No Edge Functions, credentials, commits or pushes were involved.

See [deployment verification](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-demo-deployment-2026-11-17/verification-summary.json).
Hot restart the app, approve the desired existing customer email through the
admin Demo records page, then use the customer Try demo workflow entry. The
existing switch needs to remain ON. Hosted successful demo mutations are for the
owner's interactive test; this deployment verified them only in local fixtures.
