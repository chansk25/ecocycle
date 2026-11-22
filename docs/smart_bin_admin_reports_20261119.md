# Smart Bin and reward reporting

Status: implemented; approved reporting SQL applied to shared Supabase on 19 November 2026.

The existing Reports & Audit page keeps Collection & Marketplace reporting and
adds Smart Bins, disposal results by item type, QR activity, shared rewards and
customer voucher usage. Both summaries use the existing date presets/custom range
and refresh together. A missing new migration does not hide the existing report.
No predicted AI accuracy, hardware success rate or weight is invented.

## Meaning of totals

- Disposals: records disposed within the inclusive Malaysia calendar period,
  classified by current outcome, recorded item type and Real/Demo origin.
- QR activity: QR codes created in the period. Used means authorized, not an
  accepted deposit. Expired active codes are classified on read without writes.
- Bins: current inventory, including archived bins. Operational statuses and
  connected count exclude archived bins; connection uses an active ESP32's
  90-second heartbeat, independently of fill-reading age.
- Points: ledger activity created in the period. Earned, redeemed, reversed and refunded
  are separate gross totals; the Smart Bin earning subset is shown separately.
  Earned-point reversals and returned redemption points remain separate; opening
  balances/adjustments are not presented as earned points.
- Wallet count and available points: current totals, not historical balances.
- Vouchers issued: issue date in the period. Vouchers used: used date in the
  period, which may include a voucher issued earlier. These counts can differ.
  Shared wallet and voucher totals include all modules and normal-wallet demo awards.

## CSV and audit

Five additional Copy/Download options: current Smart Bin inventory, disposals,
QR activity, reward transactions and customer vouchers. Export queries use stable
identifier cursors and 500-row pages with a lookahead; the client retrieves every
page rather than silently exporting only the first page. The selected period and
filename are captured when export starts. Each page rechecks the active admin,
and the client discards results if its signed-in account changes.

Inventory is a current snapshot; all other exports use the activity dates above.
Customer vouchers are selected by **issue date** and retain original issued offer
terms. Disposal point columns show current recorded earnings/reversals for the
selected disposals, including ledger entries posted outside that disposal period.
Export times use UTC; monetary voucher fields use RM. CSV escaping/formula
protection uses the existing exporter. An export reads successive current pages;
concurrent edits while exporting are not an historical database snapshot.

Existing audit entries gain Smart Bins and Rewards & vouchers filters/icons.
No fake or retrospective audit events are generated.

## Database scope

Only `supabase/smart_bin_admin_reports_20261119.sql` was approved and installed.
It adds `admin_smart_bin_report_summary(date,date)` and
`admin_smart_bin_report_rows(text,date,date,text)`, stable, SECURITY DEFINER,
empty search paths, UTC serialization, active-admin role checks and authenticated
execution grants. Anonymous and service-role execution is revoked. Date ranges
use the existing one-year report validation. There are no new tables/columns,
business writes, changes to existing functions, reward rates, balances,
notifications, hardware requirements or Edge Function deployments.

Dependencies: existing admin operations, flattened Smart Bin directory/archive,
connected demo, shared reward ledger and voucher migrations. New teammate bin
dispatch and dashboard-alert migrations are not required by these reports.

The dictionary reconciliation and every new read alias are recorded in
`supabase/data_dictionary_contract.md`.

## Validation

- Full Flutter suite: 914 tests passed. After the final refund-point distinction,
  all 27 reporting/admin/layout checks passed again.
- Local PostgreSQL harness: 315 scenarios passed, including 11 new report cases.
  These cover install/rerun preservation, access denial, inclusive Malaysia date
  boundaries, all outcomes, Real/Demo classification, derived expiry, archive
  counts, 1,003-row export paging, ledger reversal/refund sums and original voucher
  terms after edit/delete. Hosted records were not used as test fixtures.
- Flutter analysis: no issues found. Git whitespace check passed.
- Read-only shared-project preflight: all prerequisites are present; both new
  report function names are absent. No hosted schema or records were changed.
- `tool/qa/smart_bin_admin_reports_verify.sql` checks the two installed bodies,
  stable/security-definer configuration, UTC/empty search path and execution
  grants. It is ready for read-only post-install verification.

Reviewed migration SHA256:
`FC25BE50B8CFD0C50D4E071EBE7FDA422742C097E5CE4B982228E7FAF9809F71`.

## Approved installation

The owner explicitly approved this exact file. Before installation, the linked
project was rechecked as ecoCycle (`knhzluuoldxpvipzdmdr`), all prerequisites passed,
both new function names were unused, and the file matched the reviewed SHA256.
Only that file was executed. No other migration or Edge Function was deployed.

Read-only post-install verification returned both functions and all 12 checks
passed: matching approved bodies, stable/security-definer configuration, empty
search paths/UTC, authenticated execution and blocked anonymous/service-role
execution. Local tests cover active-admin authorization; no hosted test disposals,
reward earnings, voucher redemptions or notifications were created for deployment.
The installed SQL contains no business data writes, table/column changes or
replacement of any pre-existing function. Git changes remain uncommitted/unpushed.

Refresh the running app and open **Reports & Audit**. The Smart Bin/disposal/QR
and reward/voucher sections use the selected period; inventory and wallet totals
are explicitly current. Copy/Download includes the five new CSV types.
