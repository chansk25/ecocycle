# Smart Bin and reward notifications — 18 November 2026

Applied to the linked ecoCycle Supabase project on 18 November 2026 after
separate owner approval of the exact migration. Local UI changes are ready.

## Events

All 21 new event settings are enabled initially and can be changed individually
by an active administrator under Notifications → Automatic notifications.
The list can be filtered by Smart Bin, Rewards, Collection or Marketplace.

| Audience | Events | Destination |
| --- | --- | --- |
| Customer | Item accepted, item rejected, disposal reviewed | Own disposal details |
| Customer | Deposit not detected after an authorized attempt | Disposal activity |
| Customer | Points earned, points corrected, reward level changed | Own reward history |
| Customer | Voucher redeemed, used, restored after refund, cancelled | Owned vouchers |
| Customer | Voucher expires within three days, voucher expired | Owned vouchers |
| Admin | Bin almost full (70–below 90%), full (90–100%), space available again (below 70%) | Bins filtered by permanent bin code |
| Admin | ESP32 connected/reconnected, disconnected | Bins filtered by permanent bin code |
| Admin | Disposal pending for more than five minutes | Disposals filtered by bin code |
| Admin | Accepted disposal still missing a credit after five minutes | Disposals filtered by bin code |
| Admin | Voucher reaches its redemption stock limit | Voucher catalogue |

Accepted/rejected/reviewed messages report the stored disposal result. A
separate points message is emitted only for an actual positive earn transaction;
acceptance alone never claims that points were awarded. Zero-point rules do
not produce missing-credit alarms. Imports/opening balances do not create
points-correction messages. Level changes use the existing stored reward level.
Demo disposal/credit messages are explicitly labelled Demo.

Notifications never change disposal results, points, bin statuses, device
credentials, voucher terms or checkout/refund behavior. Voucher notifications
read the entitlement's immutable offer; restoring a voucher retains its original
expiry and does not claim a points refund. Reserved checkout attempts and normal
QR generation/expiry do not create extra messages. Cancellation, a manual bin
edit, rule edit or catalogue publication does not broadcast to all customers.

## Delivery, monitoring and duplication

The new events are **in-app only**, using the existing notification table,
recipient RLS, Realtime stream, unread badge and mark-read RPC. Smart Bin Home
now includes a bell. The centre adds the Smart Bin filter and links to relevant
pages. Unavailable/inaccessible records are handled by the existing protected
destination reads. Account changes reset rows, unread state and pending actions;
late responses cannot populate the next account. No arbitrary URL is opened.

Immediate events use database triggers. Bin checkpoints serialize capacity and
connection transitions and prevent repeated messages from heartbeats or polling.
Contact uses the existing 90-second Connected/Disconnected definition, independent
of fill-reading age. Never-connected bins get no disconnect warning. Archived
bins are excluded. A recovered bin may generate a new warning on a later episode.

If the existing pg_cron extension is available, one new minute-by-minute job
runs the private monitor. It checks lost connections, stalled records, missing
credits and voucher reminders without needing an open app. It never overwrites
an existing job with that name. The app also syncs on opening/resuming and once
per foreground minute; customer sync is restricted to that customer's voucher
reminders, while admins can run the global monitor. No new extension, Edge
Function or credentials are installed. An absent cron extension leaves app-based
sync working but requires background scheduling before claiming closed-app
monitoring. This is not an OS push/FCM implementation.

Notification failures are caught inside business triggers so they cannot undo
a valid deposit, reward or checkout. They produce a generic database warning;
this is best-effort in-app delivery, not a guaranteed external message queue.
The existing newest-100 stream limit remains. No new emails are queued: the
existing email trigger retains its worker and all existing events while
excluding only the new `sb_`/`rw_` event prefixes.

## Schema contract and installation scope

Rechecked Project 1 section 4.2.2 extraction (reward account/transaction,
QR/disposal/bin/recognition tables) and `supabase/data_dictionary_contract.md`.
All original and previously approved attributes remain, including every
notification attribute. Reported additions are documented in the contract:

- Nullable `notification.related_code` text → `AppNotification.relatedCode`,
  preserving the readable bin key without changing UUID `related_id`.
- Private `bin_state` checkpoint with seven fields and `runtime` monitor metadata
  with three fields. These are implementation state, not editable bin statuses.
- Existing category constraints add `smart_bin`; existing related types are
  preserved and extended for disposal, QR, bin, reward and voucher links.

`supabase/smart_bin_notifications_20261118.sql` creates the private schema/tables,
14 functions (13 private and one protected sync RPC), eight business-event
triggers and two indexes. It seeds 21 settings and silent current-bin checkpoints,
extends three constraints, and adds the optional background job. Existing email
trigger filtering changes; no existing function body is replaced. Schema/table/
function access to the private implementation is revoked from app roles.
The migration refuses unexpected existing notification constraints, event-prefix
collisions, a modified email trigger or an existing monitor job.

Installation sends no historical disposal/bin messages, changes no existing
notification settings, and edits no bins, devices, rewards or entitlements.
Future reminders for currently owned vouchers can appear after activation.
No live notification, email or hardware credential is used for testing.

## Verification and test workflow

`tool/qa/smart_bin_admin_management_test.mjs` includes isolated PostgreSQL cases
for real connected-demo acceptance/rejection, actual wallet credit, stock,
expiry, refund restoration, ownership, roles, disabled events, failure isolation,
transition deduplication, archived/never-connected bins, delayed checks and cron
registration. PGlite serializes commands; native concurrent connections and real
ESP32 delivery are not claimed as tested.

Flutter tests cover filtering, record links, mark-read failure, account changes,
foreground sync, settings filtering, voucher destinations and existing shared
workflows. Production widgets are rendered in light, dark, mobile and enlarged
text layouts with isolated fixtures. Live metadata/preservation checks use
`tool/qa/smart_bin_notifications_verify.sql` in a backend-enforced read-only
transaction.

After installation: use an approved customer demo to accept one item; confirm
the outcome and actual points alerts in the bell, open their links, then verify
the real disposal/wallet on admin. Reject another demo item and confirm it has
an outcome alert with no earn alert. Redeem a test voucher normally and check
its owned-voucher link. Bin connection/capacity alerts require real device
changes or isolated local fixtures; this feature introduces no live sensor spoof.

[Customer preview](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-notifications-2026-11-18/customer-mobile-dark.png)
and [admin alerts](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-notifications-2026-11-18/admin-alerts-dark.png).

## Completed local checks and live preflight

- 87 Flutter/widget/render checks passed, including the six-layout preview.
- Flutter analysis reported no issues; formatting and diff whitespace checks pass.
- 304 disposable PostgreSQL scenarios passed, including 20 notification cases
  and the existing Smart Bin, rule, wallet, demo and voucher regressions.
- Backend-enforced read-only preflight on the linked ecoCycle project found
  the expected 13 original notification columns, unmodified original constraints
  and email trigger, no new event settings/functions/job, and an available cron
  scheduler. No live notification, business data or configuration was changed.

[Read-only preflight evidence](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-notifications-2026-11-18/deployment/read-only-preflight.json).

Applied SQL SHA256:
`6057285895616DCDC4978905BAC1F5C0B4E0658CD76979F26639DDD7711C02F6`.

## Approved installation and verification

Only the approved file was applied, after rechecking the linked project and
the pinned SHA256. Read-only postchecks confirm all 14 installed function bodies,
search paths and grants match the reviewed source; all 21 event settings are
enabled; all 13 original notification attributes remain plus nullable
`related_code`; and the existing email worker remains with the intended new-event
exclusion. No Edge Function, credential or other migration was deployed.

Immediate pre/post fingerprints match for existing notifications and settings,
announcements, email queue, wallets, ledger, reward rules, offers, redemptions,
bins, devices, QR/disposal history, audits and all existing business functions.
No real disposal, credit, voucher redemption, email or sensor contact was
fabricated to test the installation.

The new minute-by-minute cron job is active. A subsequent read-only health check
confirmed a successful scheduled execution and an updated private `last_run_at`.
This validates the hosted monitor execution; authenticated browser interaction,
OS push and physical ESP32 delivery were not exercised during deployment.

[Deployment summary](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-notifications-2026-11-18/deployment/verification-summary.json)
and [scheduled monitor health](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-notifications-2026-11-18/deployment/read-only-monitor-health.json).

## Deferred issue — Collector notification bell

The shared bell calls `sync_my_notifications` and then
`sync_smart_bin_notifications` when opened in the foreground, on resume and
on its one-minute timer. The second call returns PostgreSQL error `42501`
for a Collector because the Smart Bin function accepts customers and admins.
The first call completes independently, and the bell still reads stored alerts.

When revisiting this issue, keep the general reminder sync for all active roles
and call the Smart Bin sync only for customers and admins. Verify that a
Collector receives an assignment notification without sending the Smart Bin
request, and that customer and admin reminders still sync.
