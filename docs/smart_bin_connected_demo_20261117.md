# Connected customer demo — applied 17 November 2026

**Later scope change:** the owner removed weighing from Smart Bin disposal.
The [item-type reward revision](smart_bin_item_type_rewards_20261117.md) removes
weight inputs and uses category rules only. Its backend SQL was applied after
separate approval on 17 November 2026. The workflow below otherwise remains.

The owner revised the demo requirement: customer actions may skip the missing
hardware, but must save normal Supabase QR/disposal records visible on the normal
admin pages. The owner explicitly chose **credit the normal wallet for testing**
so accepted demo disposals can fund actual voucher redemption.

This supersedes the separate sandbox record/wallet design. Following the owner's
explicit approval, only `supabase/smart_bin_connected_demo_20261117.sql` was
applied to the linked ecoCycle project on 17 November 2026.

## Resulting workflow

1. Keep the existing Admin → Security → Demo shortcuts switch on. Admin →
   Disposals → **Demo access** manages approved customer emails only; it has no
   second disposal list or record-creation controls. Existing approvals are reused.
2. Configure/publish an appropriate active **Smart Bin disposal** reward rule under
   Admin → Rewards. The live read-only preflight found **zero active Smart Bin
   rules**. This update installs/activates no rates. Rejection remains available
   without a rate; acceptance requires a matching active/effective rule.
3. Customer → Dispose → Try demo workflow → choose a current Normal/Almost full
   bin with space → generate QR. This writes a normal `qr_code_session` row with
   `is_demo=true`, skipping ESP32 connection/telemetry requirements only.
4. Demo: Scan QR → Demo: Deposit item writes a normal pending `disposal_record`
   linked to that QR/customer/bin. Admin sees it immediately under ordinary
   Disposals and QR activity (Realtime/polling/manual refresh).
5. Choose a supported simulated item, then Accept/Reject with one
   confirmation. Acceptance requires the current active rule and posts through
   the existing private reward core, projecting the normal balance/profile points.
   There is no fixed sample rate, inactive-rule preview or separate point wallet.
6. **View rewards** opens the normal wallet/voucher pages. Earned points may be
   redeemed normally; existing stock/eligibility/balance/idempotency checks remain.
7. Normal customer disposal history and normal admin records identify these rows
   with a **Demo** marker. No ESP32 identity, device event or physical evidence is
   fabricated. The AI/hardware result is explicitly simulated.

Ending a demo attempt closes it and marks a pending item Rejected, but retains
all saved records and previously earned/spent points. There is no destructive
demo reset for real records or wallet balances. Normal QR generation throttles
(five seconds/30 per hour), ownership, expiry, availability and the five-minute
deposit window still apply. All canonical QR activity is kept; the customer demo
shows its latest attempt and the admin normal QR activity list shows the history.

## Data contract and SQL scope

Checked against Project 1 section 4.2.2, the approved bin-code consolidation and
existing Phase 2A/3 attributes. All original attributes remain. Two additional
source markers were explicitly approved and installed:

| Entity | New attribute | Dart mapping |
| --- | --- | --- |
| `qr_code_session` | `is_demo boolean NOT NULL DEFAULT false` | `DisposalQrSession.isDemo` |
| `disposal_record` | `is_demo boolean NOT NULL DEFAULT false` | `SmartBinDisposal.isDemo` (also inherited by admin projection) |

The original device attributes remain but `disposal_record.recorded_by_device_id`
and `device_event_id` become nullable **only for marked demo rows**. CHECKs still
require both on every hardware row, and require both null on demo rows. Likewise,
used hardware QRs still require the existing verified device/request/time/deadline;
demo QRs may omit the device only, and cannot contain a fake verified device.
All other original verification/status/time checks stay in place. An additional
composite FK binds each disposal to a QR with the same demo/hardware origin.
Origin markers cannot change after creation. No identifier or status is renamed.

The existing private `workspace.state` is reused only for idempotent connected
result receipts at `connected_results[disposal_id]`: `result`, `item_type`,
`weight_kg`, `rule_id`, `transaction_id`. Old sandbox state is preserved, never
copied into normal records, and never converted into real points. New UI reads
normal records/wallets; old sandbox-only backend responses are blocked with a
setup message until this migration is installed.

The migration adds the two markers/constraints/origin triggers and replaces only
`get_smart_bin_demo` and `smart_bin_demo_step`. It adds one private origin trigger
function. Existing access approval, hardware, admin browsing, reward, voucher,
RLS and other module functions are unchanged. No Edge Functions are deployed.

The access gate remains server-side: active customer, explicit approved test
account and existing global demo switch, checked on every action. Admins cannot
create or accept a customer's disposal through these endpoints. Public direct
table writes and reward-core access remain denied. A global reward advisory lock
is acquired before profile/customer/wallet locks, matching the existing reward
core. Terminal results and reward source keys prevent double credits; failures
roll back both the result and reward. The reward core's transaction timestamp
contract is used for rule/campaign eligibility; QR expiry uses the wall clock.

Installation creates no QR/disposal rows, awards/deducts no points, changes no
rates, switch values or approvals, and migrates/deletes no sandbox data. Existing
rows get `is_demo=false`. Separate explicit SQL approval was received. Existing
function hashes and the original verification constraint must match or the
migration aborts. CREATE/ALTER statements fail safely if rerun; do not overwrite
an unexpected installed version.

## Validation

- 171 targeted Flutter UI/controller/store tests plus 14 admin/security tests
  passed. Flutter analysis passed.
- 217 disposable local PostgreSQL scenarios passed, including 14 connected-demo
  cases and the previous 203 cases. The normal record → active rule → wallet →
  actual voucher redemption path was verified locally, including retry safety.
- Coverage checks normal admin list visibility/points, nullable evidence only for
  demo rows, immutable/matching origins, intact normal device ingestion, denied
  device verification of a demo QR, active-rule requirements, rejected/pending
  handling, account isolation/access denial, QR replacement/throttling and retained
  records/balances when ending attempts. Demo account management no longer shows
  a second record list, and UI cannot present the old sandbox as real records.
- Read-only live preflight confirmed the existing reward core matches the tested
  local version; the markers are not installed, and no public QR/disposal rows
  exist. Live data currently has six bins (one archived), no devices and zero
  active Smart Bin reward rules.

Use `tool/qa/smart_bin_connected_demo_verify.sql` for enforced read-only pre/post
fingerprints. It removes only the new `is_demo` key when hashing existing QR/
disposal attributes and excludes only the two intentionally replaced functions.
`tool/qa/smart_bin_connected_demo_roles.sql` performs read-only role/storage checks
without approving customers or running successful demo steps.

Read-only evidence:
[preflight](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-connected-demo-2026-11-17/read-only-preflight.json).
The approved SQL was applied successfully. Backend-enforced read-only postchecks
passed: installed function bodies match the approved source, role/access checks
passed, and the new source constraints, immutable-origin triggers and private
function grants are installed. Pre/post fingerprints match for existing bin,
device, QR/disposal, wallet, ledger, profile points, audit, demo approval and old
sandbox data, plus all other functions, policies and table columns under review.
The demo switch is unchanged. No account approvals, reward mutations, Edge
Function deployment, commits or pushes were performed. There are still zero
active Smart Bin reward rules; the owner must activate a matching rule before
testing accepted disposals and voucher redemption.

Deployment evidence:
[verification summary](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-connected-demo-deployment-2026-11-17/verification-summary.json),
[access checks](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-connected-demo-deployment-2026-11-17/roles.json),
[origin constraints](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-connected-demo-deployment-2026-11-17/origin-schema.json).
No successful live demo attempt was created during installation. Physical
deposits, AI accuracy and separate-connection contention remain outside the local
verification.

Applied SQL SHA256:
`6DAA1B00F8601660AA675AAAD094FBBF2F2774B99552179203969AE49D78A034`.
