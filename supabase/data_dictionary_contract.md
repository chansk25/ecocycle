# Project 1 section 4.2.2 data contract

## Expired QR scan feedback · applied 28 November 2026

The existing private event table records `qr.expired_scan` once per real QR
after the station, bin and QR secret are verified and the expired code is refused.
The owner can read a boolean for authenticated cancelled or expired scans. The
existing cancelled-only endpoint remains available. No stored attributes are added.

## Cancelled QR scan feedback · applied 28 November 2026

The existing private event table records `qr.cancelled_scan` once per real QR
after the bin and QR secret are verified and the cancelled session is refused.
An authenticated customer can read a boolean for their own cancelled QR. This
adds no stored attributes and exposes neither QR secrets nor device details.

## Visible unverified item guidance · applied 28 November 2026

The existing `station_command.recognition.label` and `detected_item` projection
can carry `unverified_item` when the calibrated tray shows an item and item
recognition does not verify a supported category. The existing uncertainty
stage remains in use, with zero item-classification confidence for this
guidance label. No database attributes, item categories, deposit permissions,
disposal records or reward effects are added.

## Empty tray guidance · applied 28 November 2026

The existing pre-deposit `station_command.recognition.label` accepts
`empty_tray` after a calibrated comparison. Its `confidence` value is zero
because this comparison supplies no item-classification score. The station
snapshot returns the value through its existing `detected_item` projection,
and Flutter maps it to `trayEmpty`. The validated capture still uses the
`item_uncertain` stage. There are no new database attributes, item categories,
disposal records or reward effects for an empty scan.

## Confirmed empty tray at disposal timeout

`smart_bin_empty_tray_timeout_20261203.sql` uses the latest successful intake
capture and its existing `recognition.label` to end an empty attempt at the
public deadline or when a scan already underway finishes. A later door
command supersedes the capture. The timeout uses the existing
`qr_code_session.evidence_deadline`, closure reason and rejected disposal
receipt. The six QR session attributes and seven disposal record attributes
in Project 1 section 4.2.2 retain their mappings, including `bin_id` to
`bin_code`. The migration adds no stored attributes.

## Customer-ended disposal attempts · applied 28 November 2026

A verified Smart Bin attempt ended by the customer before a deposit was
claimed creates a rejected `disposal_record`. It uses the existing `bin_code`
mapping for Project 1's `bin_id` and the existing QR closure reason for the
history label. The originating `qr_session_id` also serves as the device-event
key for idempotency. No stored attributes, recognition results or rewards are added.

## Finish an intake disposal after the public countdown · applied 27 November 2026

An intake scan claimed before the five-minute cutoff reserves the existing
bounded finishing window even when it started earlier in the visit. The
existing evidence deadline and station command fields still govern capture,
deposit and retrieval. No stored attributes or reward rules are added.

## Disposal timeout and customer outcomes · applied 27 November 2026

The existing QR session, disposal record, AI recognition, and reward transaction
attributes are retained. A verified timeout without a claimed deposit uses a
rejected disposal record and the existing QR session closure reason. An unknown
item remains unclassified. The timeout's idempotency key is the originating
session ID in the existing device-event field. An unresolved claimed deposit
uses the existing pending review and recognition evidence fields. None of these
paths awards points. Door recovery uses existing station commands and the same
authorized station. The admin's inspection uses the existing event and audit
fields. Customer outcomes, the countdown and the admin's recovery session ID
are display projections.
No stored attributes are added.
Live verification confirmed the expiry schedule, admin alert setting, and
restricted device recovery function.

`smart_bin_timeout_on_read_20261128.sql` lets an authenticated owner's station
status check apply the existing expiry rules to that customer's session after
its evidence deadline. Scheduled cleanup uses the same rules. Both paths use
the existing closure, disposal, recognition and notification attributes.

`smart_bin_timeout_close_reason_20261129.sql` uses the existing door command
request time and acknowledgement to preserve `no_disposal_event` when the
customer closes the door after the displayed countdown. A close requested
before the countdown ends keeps the existing `intake_ended` reason. The targeted
correction uses the same evidence for existing rejected receipts. All six QR
session attributes and seven disposal record attributes from section 4.2.2
retain their existing mappings. No entity or attribute is added.
Applied on 29 November 2026. The live check confirmed five corrected reasons
and no remaining cancellations among the matching receipts.

## Inspection evidence and receipt confirmation · 27 November 2026

- `inspection_gallery_20261127.sql` retains `pickup_inspection.proof_image_url` as the selected screen photo linked to the AI check. New `pickup_inspection.evidence_photos` (JSONB array, default empty) stores up to five supporting records, each with a private object path, capture stage (inspection or handover) and server attachment time. The primary photo remains available on legacy records.
- `receipt_deadlines_20261127.sql` adds nullable `receipt_due_at` and `auto_received_at` (timestamptz) to `buyback_payout` and `orders`. The existing `buyback_payout.received_at` and `orders.customer_received_at` continue to identify a manual customer acknowledgement. New financial and delivery transitions start the timer. `buyback_receipt_all_methods_20261130.sql` extends the same window to recorded cash handovers. An open payment enquiry suspends confirmation. Resolving an enquiry restarts 72 hours for an unconfirmed paid payout. Automatic cash completion closes the accepted pickup and booking without writing a manual customer acknowledgement. Existing paid cash pickups still waiting for receipt receive a full window from installation. No new attributes.
- `orders.parcel_issue_at`, `orders.parcel_resolved_at` (timestamptz) and `orders.parcel_resolution` (text) record the latest delivery enquiry. Audit events retain the investigation history. Open enquiries suspend automatic acknowledgement. Delivery, return eligibility and reward timing continue to use the original fulfilment fields.
- The server job `ecocycle-confirm-due-receipts` processes eligible unconfirmed rows every minute. Historical records have no deadline until a new eligible transition. Deploy `notification-email` after the receipt migration to include the confirmation source on a generated buyback PDF.

## Automatic Smart Bin item recognition · applied 25 November 2026

`smart_bin_auto_item_detection_20261125.sql` keeps the QR session, disposal,
AI recognition and reward transaction fields in section 4.2.2. The added
`qr_code_session.auto_detect_item` boolean distinguishes new automatic QR codes
from legacy QR codes. The existing `declared_category` column keeps the previous
customer selection for legacy QR codes. For an automatic QR, the server fills
that column once from the latest validated capture when the deposit is queued.
The disposal still stores the accepted type in `disposal_record.item_type`.
Live verification matched all five installed function definitions to the tested
migration and confirmed the new QR field.

## Voucher titles in Reward History — applied 25 November 2026

The existing reward transaction and redemption attributes are retained. The
read-only reward history joins an authorised transaction to its own redemption
and offer version to return the existing voucher title. Dart maps the optional
projection to `RewardTransaction.voucherTitle`. No stored attributes or reward
effects are added, and existing history filters and access rules are retained.
Live verification confirmed the account ownership check and three linked redemptions.

## Purchased items in Reward History — 25 November 2026

The existing order-item and reward transaction attributes are retained. The
reward history uses the original order item quantity and existing product
snapshot name where available, with the listing name as a legacy fallback.
`RewardTransaction.marketplaceItems` is a display projection, not a stored
attribute. Existing order-item read policies and database objects are reused.

## Disposed item in Reward History — 25 November 2026

The existing disposal and reward transaction attributes remain intact. Reward
History reads the existing disposal item type through the disposal table's row
policies and maps it to optional `RewardTransaction.disposalItemType` for display.
This derived value adds no database attribute and requires no SQL deployment.

## Customer disposal reward display — applied 25 November 2026

The original section 4.2.2 disposal, reward account and transaction mappings
are retained. Customer history reads two derived ledger totals, awarded and
reversed points, through a customer-owned read function. The Dart projection
maps them to `rewardPointsAwarded` and `rewardPointsReversed`. Missing data is
distinct from zero points. There are no added attributes, columns or awards.
The owner approved the read function. Live verification confirmed its owner
filter and that only the authenticated database role can execute it.

## Disposal deadlines and hardware inspection — applied 25 November 2026

The existing QR session, door/tray command, disposal and reward mappings remain
intact. The disposal deadline and individual command expiries govern late result
handling. The existing scheduled expiry records unsuccessful attempts using
existing closure fields. Missing command results stay unknown in hardware history.
An admin inspection confirmation is transient input. Existing transfer audit
details can include the inspected timeout command IDs. No tables or columns are
added and installation changes no existing business rows.
The owner approved installation. Live read-only checks confirmed the deadline
guards, the inspection-aware transfer function and the active expiry schedule.

## Smart Bin session expiry schedule — applied 25 November 2026

Checked the existing section 4.2.2 QR session and disposal mappings. The approved
database job calls the existing `expire_smart_bin_sessions()` every minute, using
the existing expiry, closure and failure fields. A consumed QR closed with
`no_disposal_event` displays as an unsuccessful disposal attempt. There are no
new business attributes, entity mappings, disposal rows or point awards. The
existing missing-deposit notification can run when the job closes a session.

## Immediate device reassignment — applied 25 November 2026

The reassignment follow-up replaces the two-minute timer with an explicit stop
confirmation passed to the admin function. The confirmation is temporary input,
not a new stored attribute. Existing Smart Bin, QR, disposal and audit mappings,
plus the controls for unfinished operations and assignment conflicts, stay intact.
The owner approved the follow-up. Read-only checks confirmed the timer was removed
and the station was still assigned to `SB-ABC-003` after installation.

## Admin device reassignment — applied 25 November 2026

Rechecked the original Smart Bin/location, QR/disposal and audit attributes in
Project 1 section 4.2.2 against the existing mappings below. No original entity,
field, mapping, table or column changes. The new admin projections reuse existing
device `device_id`, `label`, `bin_code`, `last_seen_at`, existing intake capability
and directory fields. Search, pagination and confirmation are transient UI state.

`smart_bin_private.device.bin_code` denotes current assignment. A confirmed
transfer updates that assignment, clears its last-contact/latest reading context
while retaining its sequence, moves intake capability, marks both bins Unavailable
and records old/new assignment in the existing audit log. Historical QR, disposal,
collection and boot rows retain their original bin/device IDs. Credentials, point
balances and demo exceptions are not transferred or exposed. There are no new
persisted attributes. Two narrowly scoped admin RPCs enforce this operation;
installation itself changed no records. The owner approved live installation,
and read-only checks verified both functions and the existing station assignment.
See [scope, workflow and validation](../docs/smart_bin_device_assignment_20261125.md).

## Smart Bin deletion dependencies — applied 25 November 2026

Checked the extracted Project 1 section 4.2.2 Smart Bin, QR/disposal and reward
attributes against their existing mappings below. The approved correction only
replaces `admin_delete_smart_bin(text,jsonb)`; no original attribute, entity,
mapping, stored field, table, column or grant changes. Installation alters no
existing records. A later admin-confirmed deletion of an unused bin may clean up
only its existing notification checkpoint and clearance/intake configuration rows.
Disposal, QR, device and collection history remain protected. No new persisted
attribute, business record, balance change or Edge Function is introduced.
See [scope and validation](../docs/smart_bin_delete_dependencies_20261125.md).
The owner separately approved the exact SQL file. Installation and read-only
postchecks confirmed the reviewed body and unchanged execution grants; no bin
deletion was performed. The selected bin and checkpoint remain present.

## Marketplace reports and emailed receipts — 26 November 2026

The marketplace scope is derived from the existing Checkout Stripe session identifier. The order CSV adds two derived export columns, `payment_source` and `report_scope`. Unverified historical sources are excluded in both scopes. The admin RPCs `admin_scoped_report_summary` and `admin_scoped_order_rows` use the original Order, Payment and Return attributes. Receipts use the stored order items and confirmed payment/refund records. No table attributes are added.

## Live navigation route progress — 24 November 2026

`RoadGuidance.remainingSeconds`, `travelledPoints` and `remainingPoints` are
computed presentation values from the existing route geometry and transient
position, not entity or persisted attributes. No Project 1 section 4.2.2 model,
mapping, stored field, table or API is removed or changed. Automatic navigation
is opt-in only for the standalone presentation fixture. No GPS history,
business record, SQL, wallet or disposal change is introduced.

## Direct Mock GPS website link — 24 November 2026

The local Windows URL handler carries the same existing bin navigation projection
and starting coordinate in a transient launch request. It creates no new entity,
stored attribute, persistence mapping, table, column, RPC or business record.
Every original section 4.2.2 attribute and existing mapping is retained. The
standalone demo needs no authentication or Supabase connection. Windows link
registration and the external preview build are laptop-only presentation setup.

## Cash handover and collector estimate — 25 November 2026

Section 4.2.2 retains all existing attributes. Cash offer acceptance fixes the price and leaves the booking and task at `awaiting_customer`. The assigned collector records cash handed over in `buyback_payout.paid_at`. The customer's existing payout acknowledgement sets `received_at` and completes the booking and task atomically. New ratings on accepted cash visits require that acknowledgement. Completed historical visits keep their recorded completion times. Transfer and declined-visit handling retain the existing rules.

The inspection review returns the existing payout method and status plus a derived receipt flag. The collector reads the device's existing category before the photo check. The physical questionnaire screen answer and the screen condition confirmed for pricing map to the existing inspection image check's declared and confirmed conditions. No additional persistent attributes.

## Payment review and wallet pending purchases — proposed 24 November 2026

Section 4.2.2 payment, orders, reward account, transaction and payout attributes retain their existing mappings.
New server-only recovery journal `private.checkout_submission` has `checkout_id` (UUID PK/FK),
`request_form` (text, exact URL-encoded Stripe creation parameters), `stripe_context` (text, Stripe account ID
and mode), and `submitted_at` (timestamptz). The last three are null until submission. The journal is deleted
when checkout becomes open, paid or expired. Older checkouts have no journal.
The wallet adds a computed `pending_purchases` projection (order ID, points, eligibility time, return hold).
The admin review queue and transfer-reference matches are computed. Confirmed duplicate references are
audited using the existing audit log. Net paid, refund display fields and the order voucher outcome at refund are derived.

## Selected-bin mock GPS handoff — 24 November 2026

The full-app revision keeps controls inside EcoCycle in an isolated controlled
browser. `MockGpsDemoState` (session, binId, playing, finished, progress, speedKmh,
multiplier, point) is transient control/status UI state, not a dictionary entity
or stored attributes. It does not replace the persisted Smart Bin model or any
original section 4.2.2 mapping. The app's normal location adapter still receives
browser Geolocation updates. The full app authenticates normally; the companion
does not copy credentials, cookies or account storage. No schema, model
persistence, SQL, balance or business-record changes are involved. Earlier
standalone-preview/playback notes below describe superseded demonstrations.

The mock GPS button replaces internal Auto/Manual playback. It transfers an
in-memory navigation projection of the selected Smart Bin (`id`, `binCode`,
`locationName`, `address`, `latitude`, `longitude`) and a start coordinate to the
local companion. These are existing model attributes, not new database fields.
The unchanged SmartBinRecord entity retains every original attribute and mapping;
the controlled view is a navigation-only projection, never persisted back to
that entity. No session, credential, reward or disposal data is transferred.
All source/model/persistence mappings remain intact. There is no schema, table,
column, RPC, live SQL or Edge Function change.

## Browser GPS test tool — 24 November 2026

The standalone browser GPS presentation controller changes only an isolated
test browser's transient geolocation through Chromium's emulation protocol.
The sample page uses the existing production location adapter and all existing
`PositionSample` fields. It has no Supabase connection and does not change a
dictionary entity, persistence model, stored attribute, backend API, credential,
balance, QR or disposal record. All original section 4.2.2 mappings are retained.
See [browser API test behavior](../docs/smart_bin_navigation.md).

## Navigation presentation playback — 23 November 2026

The customer navigation demo reuses existing road geometry and transient
`PositionSample` values. Its playback position, progress, speed and timers are
in-memory UI state, not dictionary entities or stored attributes. No Supabase
table, Dart persistence model, GPS record, QR, disposal, wallet, credential or
other original entity changes. All section 4.2.2 mappings remain intact. The
demo's location source is discarded before real GPS is read again. See
[navigation behavior and validation](../docs/smart_bin_navigation.md).

The 24 November manual mode uses the same existing location-source interface
and `PositionSample` fields for fresh simulated readings. The step size, mode
and coordinate display are transient UI state only. Real GPS is reacquired on
exit. Every original entity/model attribute remains; no persisted attribute,
table, permission, GPS record or backend API is added or changed.

## Marketplace purchase wait demo — applied 22 November 2026

Rechecked the original section 4.2.2 orders, order_item, payment, reward_account
and reward_transaction attributes and their approved mappings. Every original
attribute and all ten existing private purchase receipt attributes remain.
The demo proposal adds one nullable finite private receipt timestamp,
`reward_private.marketplace_purchase_reward.demo_wait_skipped_at`, mapped to
`MarketplacePurchasePoints.demoWaitSkippedAt`. This additional attribute is
reported to the project owner for separate live SQL approval. Its read projection
also adds `demo_skip_available` → `demoSkipAvailable` and `can_skip_demo_wait` →
`canSkipDemoWait`; these are computed flags, not stored columns. Older responses
default to no demo access. No original field is omitted, renamed or repurposed.

The shortcut uses the normal wallet/ledger settlement and existing transaction
calculation JSON to mark a demo credit. Order delivery dates and the original
receipt `eligible_at` remain unchanged. Installation releases no points and
enables no accounts or settings. See the
[demo scope, safeguards and validation](../docs/marketplace_purchase_wait_demo_20261122.md).
The owner separately approved the exact migration and additional private
timestamp. Its reviewed SHA256 matched before execution. All 16 installed
definition/schema/access/schedule checks passed; complete-row fingerprints for
all 16 existing data groups matched before and after. The new marker remains
null on every existing receipt. Installation released no points, added no demo
audit event and changed no order dates, balances, rates, vouchers or demo controls.

## Visual Reports & Audit — 22 November 2026

The report redesign reuses the existing read-only reporting projections and
all section 4.2.2 mappings below. Every stored entity and model attribute is
retained. Charts, derived explanatory figures and the aggregate PDF introduce
no persisted attribute, entity, column, table or RPC. The existing CSV column
sets remain unchanged. Session checks only discard stale read/export responses
after an account change. No live SQL is required. See the
[report definitions and validation](../docs/admin_visual_reports_20261122.md).

## Marketplace purchase earning — applied 22 November 2026

Rechecked the original orders/order_item/payment/reward account/transaction
entities and approved mappings. Every original field and all existing model
attributes remain. One new private receipt entity is reported to the owner:
`reward_private.marketplace_purchase_reward` contains `order_id` uuid PK/FK,
`rule_id` uuid FK, `points` integer, `eligible_spend_cents` bigint,
`points_per_rm10` integer, `created_at` timestamptz, nullable `eligible_at`
timestamptz, `state` text, nullable `transaction_id` uuid FK and nullable
`processed_at` timestamptz. The new `MarketplacePurchasePoints` projection
retains all ten attributes under their direct camelCase mappings. Its computed
`holdForReturn` flag is a read projection, not a column.

The proposal reuses all 18 reward-rule fields for one initial active Marketplace
purchase rule (1 point per complete RM10 after discounts). Rate edits use the
existing rule APIs; order receipts preserve their original rate. Pending points
are held until after the existing seven-day return window and resolved returns,
then enter the existing wallet and ledger as `marketplace_order`. Existing
`calculation_breakdown` JSON records the purchase calculation without new ledger
columns. No weight, password, original field rename or public table extension
is introduced. See the [full mapping and rollout scope](../docs/marketplace_purchase_rewards_20261122.md).
The owner separately approved the ten added attributes and exact migration.
Only that approved SQL was applied after its SHA256 guard passed. All 15 live
definition/access/schema/trigger/schedule checks passed; the initial rule is
active at one point per RM10, the receipt table is empty, and the authorized
background job has run successfully. Before/after complete-row fingerprints
match for all 13 existing business-data groups. No customer payment or earning
was created to test installation, and no old order was enrolled.

## Reward level thresholds — applied 21 November 2026

Rechecked section 4.2.2 reward account/transaction attributes and the approved
shared mapping. Basic 0–99, Silver 100–199 and Gold 200+ use the same derived
lifetime qualifying earnings. All five original reward account attributes and
all existing transaction/model attributes remain. `tier_level` and, only when
it changes, `updated_at` are recalculated for existing wallets; `total_points`
is unchanged. There is no new entity, column, attribute, model or API. The
six-field benefit policy and immutable redemption snapshots are unchanged.
This supersedes the older numeric thresholds documented below. See
[scope and validation](../docs/reward_tier_thresholds_20261121.md).
Only the separately approved threshold SQL was applied after its SHA256 guard
passed. All three live definition/access/tier-consistency checks passed; full
before/after fingerprints confirmed unchanged existing business data. Both
current wallets already remained Basic under the new thresholds.

## Reward level benefits — applied 21 November 2026

Rechecked the original section 4.2.2 reward account/transaction attributes and
the approved shared reward/voucher mappings. All original entity and model
attributes remain, including the 18 current voucher-offer attributes. This
proposal adds one private singleton `reward_private.tier_benefit_policy` with
six attributes, reported to the owner for approval: `policy_id` boolean PK,
`silver_percent` smallint, `gold_percent` smallint, `revision` bigint,
`updated_at` timestamptz and nullable `updated_by` uuid. Their complete Dart
mapping is `AdminRewardTierBenefits.policyId`, inherited `silverPercent`,
`goldPercent`, `revision`, and `updatedAt`/`updatedBy`. `updated_by` is audit
metadata without a new FK restricting profile deletion. Basic remains 0%;
the proposed initial Silver/Gold rates are 5%/10%, editable only by admins.

The customer rates projection exposes only percentages/revision. The computed
five-field `RewardBenefitQuote` is returned under `RewardOffer.benefitQuote`;
it adds no offer column and is excluded from the unchanged 18-field `toMap()`
snapshot. Existing ledger `calculation_breakdown` JSON records the exact benefit
quote used by each future voucher redemption. No original field is renamed or
removed; original vouchers, ledger entries, balances, thresholds, earning rules
and cash discounts remain unchanged. See the
[complete mapping and validation](../docs/reward_tier_benefits_20261121.md).
The owner approved these six additional attributes and the exact SQL, which
was applied after its SHA256 guard passed. All 13 live definition/schema/access
checks passed. Complete-row before/after fingerprints confirmed unchanged rules,
wallets, ledger entries, disposals, offers and customer vouchers. Only the new
private policy row was seeded; no live test redemption was created.

## Customer accepted-item guidance — applied 21 November 2026

Rechecked the section 4.2.2 Smart Bin, disposal and reward mappings and the
approved shared rule extension. Every original entity field and existing model
attribute remains. The new customer read projection returns existing
`reward_rule.item_category` keys as `List<String>`; no entity, model field,
stored attribute, table or column is added. Eligibility filters use existing
source, active/deletion state, effective dates and the installed support helper.
The fixed display-only list is removed from bin details; it was never a per-bin
dictionary attribute. The Dispose guidance now uses the shared current accepted
list. No QR, acceptance, reward or hardware persistence behavior changes. See
[scope and validation](../docs/smart_bin_customer_accepted_items_20261121.md).
Only the exact accepted-items SQL was applied after separate owner approval.
All four installed definition/access checks passed. Before/after complete-row
fingerprints confirmed unchanged rules, wallets, ledger entries, disposals,
offers and customer vouchers. The API schema reload was requested.

## Inactive Smart Bin rules and supported activation — applied 21 November 2026

Rechecked the original section 4.2.2 reward account/transaction attributes and
the approved shared rule mapping. Every original field and all 18 current rule
attributes remain. The existing `is_active` defaults to false for manual rule
creation, and the server checks the configured supported-item catalogue on
activation. Manual names retain the existing `item_category` normalization;
`rule_key` retains UUID retry identity. No model field, attribute, table or column
is added. The new support helper and activation trigger are code-only policy
checks and do not change AI/hardware acceptance or other reward sources. The
approved SQL changes no existing records during installation and aborts if an
unsupported rule is currently active. See
[scope and validation](../docs/reward_rule_activation_support_20261121.md).
The exact approved file was applied after separate owner approval. All 11 live
definition/permission/trigger checks passed; complete-row fingerprints confirmed
unchanged rules, wallets, ledger entries, disposals, offers and customer vouchers.
The private helper definitions were checked through metadata without granting
the read-only CLI role access to execute them.

## Manual Smart Bin rule publication — applied 21 November 2026

Rechecked the extracted section 4.2.2 reward account/transaction entities and
the approved shared rule mappings. Every original entity attribute and all 18
current `reward_rule` attributes remain. Manually entered Item type maps to the
existing `item_category` key after case/separator normalization; the existing
`rule_key` stores the form's publishing UUID identity. No new attribute, model
field, table or column is proposed. New rules publish atomically through one
admin RPC. The new database insert guard prevents a new logical rule for an
already configured Smart Bin category, whether its existing rule is active or
inactive. Existing revisions, duplicate rows and reward references remain;
editing retains item identity and all optimistic snapshot fields. Manual naming
does not expand hardware/demo acceptance or train AI. See
[scope and validation](../docs/reward_rule_publish_unique_20261121.md).
The exact approved SQL was applied after separate owner authorization. All eight
installed-body/permission/trigger checks passed. Before/after complete-row
fingerprints confirmed unchanged rules, wallets, ledger entries, disposals,
voucher offers and customer vouchers. No other migration was applied.

## Automatic bin codes — applied 25 November 2026

Rechecked section 4.2.2 `smart_bin.bin_code` (VARCHAR(50), unique, required) and
the approved flattened directory mapping. All nine current public Smart Bin
attributes and every existing entity/model remain. Existing codes are not
renamed or reformatted. No public column, reward field or location attribute
is added. Add bin omits the code input and obtains a permanent `SB-0001`-style code at Save; Edit keeps
the existing code read-only. Location/date/status filtering is unchanged.

`smart_bin_auto_code_20261121.sql` installs one protected registration RPC and
two private operational objects, reported here for the owner's review:

| Object / attribute | Type | Purpose |
|---|---|---|
| `smart_bin_private.bin_code_number` | bigint sequence, NO CYCLE | Atomic increasing code source; existing and previously allocated codes are skipped. |
| `smart_bin_private.registration_request.request_id` | uuid PK | Stable per-form registration request, generated by the client. |
| `actor_id` | uuid, required | Authenticated admin who submitted it. No FK is added to profiles, so this metadata does not introduce account-deletion restrictions. |
| `bin_code` | varchar(50), unique, required | Assigned permanent code. No FK to smart_bin: the receipt survives bin deletion and prevents automatic reuse. |
| `request_data` | jsonb object, required | Trimmed location name/address and numeric latitude/longitude used to reject conflicting retries. No QR/device/reward secrets. |
| `created_at` | timestamptz, required, default now() | Server receipt time. |

The RPC uses the existing admin-management lock and save function, so validation,
location uniqueness, audit and initial Unavailable status stay intact. Registration
and its receipt commit together. Same-admin, same-details retries return the
original code, including after edits/archive. A deleted bin is not resurrected by
retry. Automatic allocation never reuses a code kept in the receipt table. Legacy
manual APIs remain unchanged for compatibility; the application Add form no
longer calls them or supplies a chosen code.

The private receipt is operational metadata, not a new public dictionary entity.
RLS and explicit revoked grants deny application table/sequence access; only the
active-admin SECURITY DEFINER RPC is executable by authenticated accounts.
The client keeps the request UUID and locks submitted fields after an uncertain
response; a definite transaction rejection unlocks fields for correction. These
are transient UI states, not public bin attributes. Sequential codes may have
gaps after rejected/rolled-back attempts. Counter/receipt data is not reset on
reinstall. Live SQL remains pending separate owner approval.

## Administrator bin map selection and search — 21 November 2026

Checked the section 4.2.2 Smart Bin/location source tables and the approved
flattened directory mapping below. All nine existing bin attributes, existing
entity models, status/ESP32 checks and history relationships remain unchanged.
No tables, columns, new entities or SQL functions are added by this feature.

Register/Edit reuse `PickupMapPicker` with optional bin-specific text and search.
The confirmed pin fills existing `latitude` and `longitude`; it is not persisted
until the existing Save action. Address suggestions fill an empty existing
`address` field, or are offered for review without overwriting entered text.
Manual coordinate/address entry stays available. The customer pickup picker
keeps its original default wording and reverse-lookup behavior.

`BinLocationMatch` is a transient external-service projection, not a replacement
dictionary model: Geoapify `lat`/`lon` map to response `latitude`/`longitude` and
Dart `point`; `formatted` maps to `address`; `name`/`address_line1` supplies
`label`. Search query/results, selection, loading/error states and suggested
addresses are UI-only. No new location/name attribute is stored.

The new `search-bin-locations` Edge Function verifies bearer tokens through
Supabase Auth, checks active/non-deleted admin role, and uses the existing
server-side `GEOAPIFY_API_KEY`. Explicit searches use the existing shared
geocoder quota slot; there is no new cache/table or search-on-every-keystroke.
Provider requests prefer Malaysia, return at most five matches, and do not
expose provider keys/raw errors. Search/reverse lookup failure still permits
manual map selection and address entry. No existing function or business
record is replaced by deployment.

The new Edge Function was deployed alone to shared ecoCycle and verified ACTIVE
at version 1. All ten pre-existing deployed function metadata records are
unchanged. Live CORS and missing/invalid-token rejection checks passed; no hosted
bin or reward data was created. No SQL migration was needed. See
`docs/admin_bin_map_picker_20261121.md` for implementation and validation.

## Admin Smart Bin and reward reports — applied 19 November 2026

Rechecked section 4.2.2 using `artifacts/data-dictionary-2026-11-02/source/report_all_tables.json`:
Smart Bin (six original fields), QR activity (six), disposal (seven), reward account
(five) and reward transaction (seven), against the approved bin-code mapping and
subsequent extensions below. `smart_bin_admin_reports_20261119.sql` adds only two
admin-only read functions. No entity, stored attribute, existing function or record
is added, omitted, renamed or modified. Existing dictionary models remain intact.

`SmartBinReportSummary` / `ReportItemTotals` are read projections: `bins`, `disposals`,
`qr_activity` (Dart `qrActivity`), `rewards` and `items` contain aggregate counts/point
totals. They are not replacement entity models. Item rows group the recorded
`item_type`; real/demo counts use existing `is_demo`. QR expiry is calculated from
`expired_at` without changing `session_status`. Current bin counts exclude archived
rows from operational bands and connectivity, and use the existing 90-second active
device heartbeat. Inventory and wallet balances are explicitly current snapshots.

Activity uses inclusive Malaysia calendar dates: disposal `disposed_at`, QR
`created_at`, ledger `created_at`, voucher issuance `issued_at`, voucher use `used_at`.
Reward earnings, redemptions, earned-point reversals and redemption refunds are
separate ledger sums; balances are
never inferred from accepted disposal counts. Shared reward/voucher totals include
all sources and normal-wallet demo awards. Voucher exports use their original
`offer_id` join even after catalogue edits/deletion, and select by issuance date.

CSV projections use `status` aliases for existing status fields, `source` for a
real/demo display label, `customer` for the profile display name, and RM conversions
`discount_rm` / `minimum_order_rm` from existing cents fields. `awarded_points`,
`reversed_points` and `net_points` are current ledger totals for each selected
disposal. `_cursor` is a transient stable identifier used to retrieve every export
page (500 plus a lookahead), never an additional stored attribute. Export timestamps
are UTC. No password/hash, QR token/hash, device secret, payment account number,
reward idempotency key or calculation evidence is selected.

The owner separately approved this exact migration; it was applied to shared
ecoCycle after the dependency/name/hash preflight. Read-only postchecks verified
both installed bodies and all 12 configuration/grant checks. See
`docs/smart_bin_admin_reports_20261119.md` for the installation record.

## Smart Bin customer intake door · 23 November 2026

The private operational table `smart_bin_private.intake_bin` lists the
`bin_code` of each physical bin equipped with the user-facing intake door.
The initial installation is SB-ABC-003. An intake-aware QR verification
creates its first `open_intake` command in the same transaction. Existing
sessions retain their protocol. The existing private station-command kind
also accepts `end_intake`, which closes the door after the user removes the
item. A new door-open request invalidates all preceding capture approvals.
For an intake session, tray release names its latest matched capture UUID.
The QR closure reason `intake_ended` records an acknowledged user-requested
end without a disposal or reward. Motor acknowledgements refer to the
commanded target. There is no door position switch.

## Collection door on USB power-up · 23 November 2026

The private `door_boot_check` table records the authenticated `device_id`, its
ESP32 `boot_id`, the device's `bin_code`, and a nullable `guard_until`. The pair
of device and boot IDs permits one decision per power-up. A non-null deadline
protects the short movement interval from a concurrently starting collection.
Returning to the closed position on power-up creates no clearance command or
collector task acknowledgement.

## Recovery of a timed-out physical tray command · 23 November 2026

The private station command's nullable `claim_block_reason` records the last
observed refusal to claim an open-tray command. An expired command with no
`claimed_at` can be ended by its customer. The QR's existing `failure_reason`
then becomes `tray_not_received_ended`. Ending the attempt releases the bin and
creates no disposal or wallet entry.

If the station claimed the command and its result is missing after expiry, the
customer can submit the matched photo for review. The existing QR and unique
disposal are linked to the original capture, device and tray command.
`tray_result_review` on the QR and `tray_result_missing` on the recognition
record distinguish these submissions. The before image is preserved. Late
station evidence can supply the optional after image and cycle acknowledgement.
The admin decides the case using the existing review, audit and wallet records.
A physical mouse approval awards 100 points once per QR. A physical charger
approval records the decision with zero points.

## Administrative review of physical mouse disposals · 22 November 2026

`smart_bin_mouse_review_20261122.sql` keeps section 4.2.2's existing disposal,
recognition and wallet attributes. The existing recognition `review_note` stores the
administrator's explanation. New private recognition fields `reviewed_by` and
`reviewed_at` identify the decision maker and time, `cycle_confirmed` records the
station's acknowledgement of both actuator commands, and `credited_basis` distinguishes
the original empty-image check, a confirmed demonstration cycle and an administrator's
approval. Historical stations may have a null cycle acknowledgement. Each administrative
decision is recorded in the existing audit log. The wallet's unique original disposal
ID protects both automatic and administrative 100-point credits during concurrent retries.

The new private `mouse_rephoto` table records `command_id`, unique `disposal_id`,
`requested_at`, `claimed_at`, `finished_at` and optional JPEG `photo`. A customer
can request one supplementary image on their pending physical mouse receipt within
90 seconds of the original tray claim. An intervening verified customer visit or
collector clearance ends eligibility. The device checks this binding again when
it returns the image. The reviewer can open the original photo, post-return photo
and supplementary image independently of the paginated admin disposal list.

Only the linked demonstration bin `SB-ABC-003` starts in temporary cycle-reward mode.
The new private `mouse_cycle_reward_bin` table holds `bin_code`, `enabled` and
`enabled_since`. The server uses the actual actuator claim time for eligibility.
After calibrating the installed tray, the database owner can restore empty-image
verification immediately with:

```sql
update smart_bin_private.mouse_cycle_reward_bin
set enabled=false where bin_code='SB-ABC-003';
```

To start another demonstration interval, set `enabled=true, enabled_since=clock_timestamp()`
on the same row. Each receipt preserves the decision basis in force when awarded.

## Mouse disposal and reward after the tray returns · 22 November 2026

`smart_bin_mouse_rewards_20261122.sql` maps section 4.2.2's
`ai_recognition` entity to `smart_bin_private.ai_recognition`. Its dictionary
attributes are `recognition_id`, `disposal_id`, `detected_item`,
`confidence_score`, `recognition_status`, `review_note` and `recognized_at`.
Recognition and disposal IDs use the project's UUID keys. Confidence records
the pre-release mouse classifier score scaled to 0–100. A successful empty
tray check and wallet entry yields `accepted`; a case awaiting confirmation
uses `manual_review`. The optional free-text review note is available for an
administrator.

The additional private attributes are `capture_command_id` (the matched
pre-release capture), `after_outcome` (empty, occupied or uncertain),
`after_photo` (the bounded JPEG from the inside camera, nullable after camera
or station failure), and `pending_reason` (the reason automatic completion
could not proceed). Its disposal's existing `device_event_id` holds the
one-shot tray command ID. Device authentication and session ownership restrict
the evidence and result. Customer history uses the existing disposal record.
The wallet uses one existing Smart Bin earn transaction keyed by disposal ID.
The customer's station snapshot adds the recorded points, disposal ID and
pending reason. No public table attributes change.

## Phone charger disposal rewards · 25 November 2026

`smart_bin_charger_rewards_20261125.sql` uses the existing Smart Bin disposal,
recognition, reward rule, account and reward transaction attributes. A newly
accepted physical charger disposal with a confirmed tray cycle can earn points
from the active `phone_charger` rule. The existing ledger links the award to the
disposal ID. Historical receipts and the administrator review path are unchanged.

## Physical phone charger disposal history · 24 November 2026

`smart_bin_charger_history_20261124.sql` uses the existing section 4.2.2
`disposal_record` and `ai_recognition` attributes. A successful, authenticated
tray result for a phone charger records one accepted disposal for the verified
QR, together with the matched pre-release capture, its original confidence and
the tray command ID. The original claim supplies the disposal time and the
station's successful report supplies the verification time. The recognition
retains `after_outcome='uncertain'` because this flow takes no post-return
photo. Physical chargers currently earn zero points. An existing review keeps
its administrator decision path when a delayed station report arrives.

## Recognition of the item on the physical tray · 22 November 2026

`smart_bin_tray_recognition_20261122.sql` adds one private attribute,
`smart_bin_private.station_command.recognition`. Each successful capture can
store its camera JPEG and a machine result together. The result contains
`model_version`, `label` (`computer_mouse`, `phone_charger` or `unknown`) and
`confidence` on a 0–1 scale. Historical captures can have a null result.
The customer reads the latest capture and its match status. Only the bin's
authenticated device can submit a prediction. A retake creates its own
capture ID; a tray-opening command names the current matched capture.

These records describe the item on the tray **before** the customer releases
it. The section 4.2.2 post-disposal recognition entity is associated with a
disposal ID, a 0–100 confidence score and a review result. The pre-release
check creates no disposal, acceptance or reward record. The existing QR,
disposal and post-disposal attribute mappings continue to apply.

## Customer-declared e-waste category on a Smart Bin QR · 22 November 2026

`smart_bin_qr_declared_category_20261122.sql` extends the section 4.2.2 QR
session entity with one public attribute, `qr_code_session.declared_category`.
For each new physical disposal QR, the customer selects `computer_mouse` or
`phone_charger` before issuance. The latter denotes a phone's wall charger.
These codes use the existing Smart Bin item vocabulary. Historical QR sessions
and simulated sessions can have a null declaration.

The create RPC takes `p_bin_code` and `p_declared_category`. It saves the
declaration on the specific QR session and returns it to the customer. The
device receives that session's declaration after successful QR verification.
The QR still carries the existing session ID and token. A declaration records
the customer's selection. An inspected item, its recognition result and any
awarded points belong to their respective later stages.

## Anytime clearance for the physical demonstration bin · 21 November 2026

`smart_bin_clearance_anytime_20261121.sql` adds a private, database-owner
configuration table `smart_bin_private.clearance_anytime_bin` with `bin_code`
(foreign key to the actual bin) and `enabled`. Installation enables the
existing physical demo bin `SB-ABC-003`. The owner can set its flag to false
to restore normal scheduling. On installations created before that bin exists,
the owner can register it after provisioning. No existing task, shift, trip or
assignment is edited. There are no new public table attributes.

The staff-only `bin_clearance_list` adds a derived `clearance_anytime` boolean.
The assigned collector can start this bin's clearance on any date. Its trip
can run alongside an operational clearance or home pickup. Operational trips
retain their existing mutual exclusion rules. For this bin, the admin-only
`bin_clearance_anytime_options(p_task)` returns one eligible working shift
per collector, nearest the Malaysian calendar date, including its `work_date`.
Admins assign the returned `schedule_id` through the existing revision-checked
`dispatch_bin_clearance` RPC. The dated options RPC still supports choosing
a specific shift. Demo shifts may be in the past, beyond the usual 30 days or
past today's slot end time. Area, staff, booking capacity, occupied shifts and
same-day collector availability continue to be checked. RFID access, proof
and capacity verification continue through the existing clearance workflow.

## Smart Bin collector RFID and clearance proof · 21 November 2026

Apply `smart_bin_clearance_door_20261121.sql` after `bin_dispatch_20261118.sql`
and deploy the matching `smart-bin-device` Edge handler. The new public
attribute `bin_clearance.rfid_managed` identifies clearances using a provisioned
station. The flag persists across device revocation. Completed historical tasks
keep their original mode. Every existing clearance and Smart Bin attribute
remains available. A managed task requires an assigned collector to start the
trip, mark arrival, scan their registered badge, and use their phone to upload
and save proof to the existing private `bin-clearance-proof` bucket.

| Private entity | Additional attributes |
| --- | --- |
| `smart_bin_private.badge_key` | `singleton`, `pepper` (database-generated secret for UID fingerprints). |
| `smart_bin_private.collector_badge` | `collector_id`, `binding_id`, `fingerprint`, `last_four`. Each collector and UID can have one current binding. |
| `smart_bin_private.badge_change` | `change_id`, `changed_at`, `collector_id`, `binding_id`, `prior_binding_id`, `source`, `actor_user`, `db_actor`. |
| `smart_bin_private.clearance_scan` | `device_id`, `request_id`, `scanned_at`, `fingerprint`, `authorized`, `task_id`, `binding_id`. |
| `smart_bin_private.clearance_door_command` | `command_id`, `request_id`, `task_id`, `device_id`, `collector_id`, `binding_id`, `kind`, `created_at`, `expires_at`, `claim_request_id`, `claimed_at`, `finished_at`, `succeeded`. |

The admin app uses `admin_collector_badge` and `admin_set_collector_badge`
to inspect the final four characters, bind, replace or revoke a card. Passing a
null UID revokes it. Database-owner initialization uses
`smart_bin_private.owner_set_collector_badge` and records the real database
actor with source `database_owner`. The existing private Storage policy allows
the assigned collector to upload after the opening acknowledgement or after
they inspect an opening with a lost acknowledgement. The collector and admin
can read task photos. `save_bin_clearance_photo` persists the path in the
existing `proof_path` field; `request_bin_clearance_close` requires that
same path. `bin_clearance_door_state` returns `managed`, `stage` and `proof_path`.

The device submits `clearance_scan` with a canonical hex UID and a fresh UUID
per presentation. A valid scan permits a 15-second open command for the
device's own bin and arrived task. `clearance_claim` takes an optional request
UUID (the station persists it before polling) and grants each command once.
Expired claims with no outcome appear as `unconfirmed_command`, including
the original claim UUID, for receipt reconciliation. The collector's close
command expires in 40 seconds. `clearance_result` records positive and negative
firmware acknowledgements. The last unsuperseded claim accepts a delayed receipt.
These records describe servo commands; this prototype has no door-position switch.
After a positive close receipt the task awaits a new valid device sample with
fill below 70% and a sampling time at or after the receipt. The original 90%
queue threshold and admin notification `sb_bin_full` apply.

## Smart Bin station capture and manual tray command · 21 November 2026

`smart_bin_station_20261121.sql` extends the existing authenticated, consumed
hardware QR flow. Section 4.2.2's public Smart Bin, QR and disposal entities
keep all their attributes. A tray acknowledgement closes the QR session using
its existing `closed_at` field. An uncertain actuator failure also sets
`failure_reason=tray_command_failed`. Neither action writes an accepted
disposal, records a detected drop, classifies an item or credits a wallet.

The new private operational entity `smart_bin_private.station_command` has
`command_id` (customer-generated UUID for safe retries), `qr_session_id`
(parent verified session), `kind` (capture/open_tray), `created_at`,
`expires_at` (45 seconds or the remaining session window), `claimed_at`,
`succeeded`, `finished_at`, and `photo` (one completed JPEG, maximum 256 KiB
per verified session). A session can have a new capture attempt after failure
or timeout, and at most one tray attempt. A missing acknowledgement never
redelivers a hardware command. The owner may retrieve the private photo through
the authenticated station state RPC; no object is published by URL. Command
and photo records follow their parent on deletion. There is no automatic
time-based image purge in this migration.

## Smart Bin alerts on the Admin Dashboard · 18 November 2026

Install `admin_dashboard_bin_alerts_20261118.sql` after the existing bin dispatch and Smart Bin notification migrations. This admin-only read projection adds no stored entity or attribute to Project 1 section 4.2.2. The existing Smart Bin directory, private device heartbeat, notification checkpoint and open clearance supply the data.

| RPC output | Meaning |
|---|---|
| bin_code, location_name, address, latitude, longitude, bin_status | Existing directory fields for a non-archived Smart Bin. |
| fill_level, last_updated | Last saved percentage and directory reading timestamp. Connectivity is calculated independently. |
| connection, last_contact_at | Server-derived connected, lost or never. An active device contact within the past 90 seconds is connected. Historical contact (including a revoked device) or the previously-connected checkpoint distinguishes lost from never. The last known time may be null. |
| task_id, clearance_status, revision | Optional open clearance and expected revision used by the existing dispatch RPC. |
| reason | Exactly one primary reason per returned bin, in priority order: dispatch (queued), offline (connection lost), almost_full (70% inclusive to 90% exclusive, no open clearance), setup (never connected). Other reasons are reflected by the connection and task fields. Healthy bins needing no action are omitted. |

The preview counts distinct operational rows and lists initial setup separately. Assigned and in-progress jobs do not create a second dispatch action. Notification read status and weekly demo filters do not affect this current-state projection.

## Shared Home Collection and Smart Bin dispatch — 18 November 2026

Install `bin_dispatch_20261118.sql` after the collector planning and Smart Bin notification migrations. A read-only review on 22 November 2026 confirmed the feature is installed on the shared project. Its live schema also includes newer RFID changes absent from this checkout: the additional required boolean `bin_clearance.rfid_managed` (default false), derived `clearance_anytime` list flag and private per-bin anytime setting. These additions are reported to the owner in the [review](../docs/smart_bin_clearance_review_20261122.md). The complete returned row remains retained by `BinClearance.row`; the UI now honors the derived anytime flag when enabling Start. No live schema or stored attribute was changed in the review. Reconcile the newer source before reapplying the original SQL.

### Public entity · bin_clearance

| Attribute | PostgreSQL type | Required | Meaning |
|---|---|---|---|
| task_id | uuid, PK | Yes | Server-generated clearance identifier |
| bin_code | varchar, FK → smart_bin.bin_code | Yes | Bin to empty. Its operational history retains the bin reference. |
| status | text | Yes | queued, assigned, en_route, arrived, awaiting_reading, completed or cancelled |
| schedule_id | uuid, FK → collector_schedule.schedule_id | After assignment | Links to the collector, service area, Malaysia work date and time slot. Releasing a shift clears this link. |
| revision | integer | Yes | Starts at zero. A mutation must present the current revision. |
| opened_at | timestamptz | Yes | Time the clearance entered dispatch |
| assigned_by | uuid, FK → profiles.id | After dispatch | Admin who last assigned, reassigned or released the shift |
| assigned_at | timestamptz | After dispatch | Time of the last assignment decision, including release |
| started_at | timestamptz | After start | Assigned collector started the trip |
| arrived_at | timestamptz | After arrival | Collector acknowledged arriving at the bin |
| reported_at | timestamptz | After submission | Collector submitted emptying proof |
| proof_path | text | After submission | Private bin-clearance-proof object path under the task UUID |
| verified_at | timestamptz | After verification | Device sample time of a qualifying reading after arrival |
| verified_fill | numeric | After verification | Measured fill percentage confirming emptying |
| rfid_managed | boolean | Yes | A provisioned device controls the collector door for this clearance (21 November migration). |

One bin can have many historical clearances and one open clearance. One scheduled collector slot can serve one home pickup or one clearance. Every non-cancelled, non-rejected customer booking reserves capacity, including requests awaiting confirmation or assignment. Dispatch and customer booking submission acquire the same transaction lock. Malaysian customer booking and rescheduling dates span tomorrow through day 30 inclusive. Staff may schedule a bin today while the collector is available and the shift has time remaining.

Read access uses role-checked RPCs. Admins see all tasks, collectors see their assigned tasks and customers have no access. `bin_clearance_list` reads tasks, `bin_clearance_options` finds free shifts, `dispatch_bin_clearance` changes assignments and `advance_bin_clearance` records collector actions. Timetable entries add derived bin_code and bin_task_id values which open the exact clearance, including a historical one. The per-area timetable summary includes bin_jobs, a derived count of reserved bin shifts. Available client capacity excludes shifts held for clearances. Storage policies restrict private photo uploads to the assigned collector after arrival and reads to that collector or an admin.

The existing sb_bin_full event alerts admins at 90%. The assignment and reporting events are sb_clearance_changed and sb_clearance_reported. Existing full bins enter the queue on installation. A queued task closes when an active bin drops below 70% or is archived. Releasing a shift also closes its task if the bin is already below 70%. After a collector reports emptying, an authenticated device sample below 70% with sample time at or after arrival verifies completion. Changes to the displayed fill percentage alone do not sign off a visit.

## Booking references and notification history — 18 November 2026

The presentation fixes add no stored attributes. Booking IDs remain UUIDs. Ordinary
display references use the uppercase eight-character UUID prefix. Seed bookings in the
reserved demo namespace display BK-DEMO- followed by the significant UUID suffix.
A unique expression index enforces the displayed value. The booking ID default
retries occupied codes when creating new bookings. The existing notification UUID
and creation time form a stable paging cursor. The account-wide unread total is
derived from read_at for the authenticated recipient. Legacy missing wipe times
stay null. The Demo iPhone's bundled product image is the iPhone 15 Pro image from
[Apple Support](https://support.apple.com/en-my/111829).

## Admin dashboard weekly activity — 18 November 2026

`public.admin_dashboard_weekly_activity()` returns a read-only, active-admin projection.
The seven dates span today and the six preceding calendar days in Asia/Kuala_Lumpur.
Each day provides real, demo and unverified counts for completed pickups (task completion),
paid orders (payment time, including orders subsequently refunded), and accepted deposits
(verification time, falling back to deposit time for older records). The chart excludes
unverified sources in both modes. Pickup classification uses recorded arrival, handover,
early-start and seed evidence. Order classification uses Stripe Checkout session mode.
Deposits use the stored `disposal_record.is_demo` flag. No stored attributes are added.

## Customer wallet search and paging — applied 18 November 2026

Rechecked Project 1 section 4.2.2 reward account/transaction tables against
`artifacts/data-dictionary-2026-11-02/source/report_all_tables.json` and the
approved mappings below. All five original wallet attributes remain; no model,
table, column or stored attribute is added, removed or renamed.

`reward_wallet_admin_search_20261118.sql` adds one admin-only read function.
Name/email filtering uses existing `profiles.display_name` and `profiles.email`
before cursor pagination. The response retains the original account attributes
and existing display-name/status/role projection; it does not return email or
credentials. The original `admin_reward_accounts` function stays unchanged.
The five-row limit, search text, previous-page cursors and loading/error state
are client state. See [implementation and checks](../docs/reward_wallet_admin_search_20261118.md).
Only this SQL file was applied after separate owner approval. Read-only checks
confirmed the exact function body, restricted grants and unchanged original RPC,
wallet columns, wallet records and reward ledger.

## Smart Bin/reward notifications — applied 18 November 2026

Rechecked the original extracted Project 1 section 4.2.2 reward account,
transaction, bin, QR, disposal and recognition tables against their mappings,
plus the approved shared notification/voucher extensions. All original and
approved attributes are retained; no business attribute or identifier is renamed.

Additional attributes were reported to and approved by the owner:

| Entity | Attribute | Type / mapping | Purpose |
| --- | --- | --- | --- |
| `notification` | `related_code` | nullable text → `AppNotification.relatedCode` | Permanent bin key for Smart Bin alerts. For a Collector schedule change, the same field contains the first published date in `YYYY-MM-DD` format (see `notification_schedule_links_20261118.sql`). Existing undated rows can be null. UUID `related_id` is retained for disposal/QR/reward/voucher IDs. |
| `smart_bin_notification_private.bin_state` | `bin_code` | varchar PK/FK to `smart_bin.bin_code`, delete cascades | One private checkpoint per bin. |
| same | `fill_band` | smallint, 0–2 | Last observed below-70 / 70–below-90 / 90–100 band. |
| same | `connected` | boolean | Previous observed ESP32 connection for transition detection. |
| same | `ever_connected` | boolean | Prevents disconnect warnings for never-connected bins. |
| same | `episode` | nonnegative bigint | Distinguishes recurring alerts after recovery. |
| same | `last_contact_at` | nullable timestamptz | Last eligible authenticated contact observed by the monitor. |
| same | `updated_at` | timestamptz | Checkpoint observation time. |
| `smart_bin_notification_private.runtime` | `singleton` | boolean PK, true only | One monitor installation record. |
| same | `started_at` | timestamptz | Suppresses historical disposal/expiry backfill. |
| same | `last_run_at` | nullable timestamptz | Last completed background/global check. |

The notification model also now exposes existing `recipient_id`,
`announcement_id` and `dedupe_key` as nullable `recipientId`, `announcementId`
and `dedupeKey` for complete read-model retention. These are existing columns,
not new attributes. Older response fixtures may omit optional link metadata.
All 14 notification attributes remain represented. Private checkpoint entities
are server-only; no device credential/identifier enters notification bodies.

Existing notification/category constraints retain every old value and add
`smart_bin`. Existing related types retain booking/order/announcement and add
smart_bin/disposal/qr_session/reward_transaction/reward_voucher. The new 21 event
settings use the existing complete `notification_setting` entity and admin
controls. No extra settings columns, public connection status or financial data
are introduced. The optional minute-by-minute cron job is infrastructure state.

`smart_bin_notifications_20261118.sql` was applied after separate owner approval. It changes
no existing bins, credentials, point rules, wallet balances, vouchers or business
functions. Installation adds only the link metadata, private checkpoints, event
settings, triggers/indexes, helper functions and optional scheduler entry. New
events are in-app only; original email delivery events remain unchanged.
Live read-only checks confirmed the complete schema, exact installed functions,
permissions, all 21 enabled event settings and unchanged business-data fingerprints.
The active background job also completed a scheduled run successfully. See
[event matrix, scope and checks](../docs/smart_bin_notifications_20261118.md).

## Voucher catalogue edit and delete — applied 18 November 2026

UI simplification on 21 November 2026: Create voucher generates the existing
`reward_offer.offer_key` as `voucher_<UUID v4>` once per form; Create and Edit
hide this internal identifier. Edit retains the original key in its save payload.
Rechecked the section 4.2.2 reward tables and approved voucher mappings: all
attributes remain, with no new attribute, schema change or live SQL required.
Activate/Deactivate now uses the catalogue card's action menu and the existing
confirmation; editing voucher details does not change publication state.

Checked the section 4.2.2 extraction (`report_all_tables.json`, tables 12–13)
against the original reward account/transaction mappings and the approved
voucher extension below. All original fields and all 17 offer attributes remain.
One additional attribute was reported to and approved by the owner: `reward_offer.deleted_at`
(nullable TIMESTAMPTZ), mapped to `RewardOffer.deletedAt`. The complete model and
optimistic snapshot retain 18 attributes; older responses parse its absence as
null. No existing column or status is renamed or omitted.

Deleting disables the logical offer and marks its latest version for removal
from the catalogue. Old versions and all customer entitlements/ledger links
remain. Editing creates an immutable replacement version internally; the UI
shows only the latest offer. Its cumulative redeemed count and total stock limit
continue from the previous version, preventing an edit from replenishing stock.
Published state and availability dates are retained on edit. Issued vouchers
continue to reference the old immutable terms, cost, discount and validity.

`reward_offer_admin_actions_20261118.sql` adds the nullable field/CHECK, three
protected public admin functions and a private snapshot helper; it updates the
existing offer creation/publication, immutability and catalogue functions.
Installation changes no existing offer data, balances, redemptions or checkout
functions. The exact SQL was applied after separate owner approval; read-only
checks confirmed its function bodies, permissions, complete attribute retention
and unchanged business-data fingerprints. Local validation and installed scope are recorded in
[the implementation note](../docs/reward_offer_admin_actions_20261118.md).

## Hidden Smart Bin rule keys — 18 November 2026

The owner requested item type instead of a manually managed rule key. Rechecked
the existing section 4.2.2 mappings and approved shared rule extensions: no
attribute/model/table is omitted or renamed. `reward_rule.rule_key` remains the
immutable logical history key. The Smart Bin create/edit form hides it; new
forms supply an item-prefixed UUID key through the existing protected save RPC.
The UUID token is generated once per form and stays within the existing 100-char
limit, allowing new independent rules after deletion without reusing old keys.
Edits always send the exact existing key. This adds no attributes or schema/API
changes and rewrites no stored keys, rates or records. The fixed reward-source
control is also hidden on Smart Bin edits. On 21 November 2026, new rules were
fixed to `smart_bin_disposal` and the source selector was hidden on creation;
the existing `source_type` attribute remains in the save payload. Other existing
source rules retain their original source and edit controls. Existing typed
18-attribute optimistic snapshots remain.

## Rule deletion and card actions — applied 18 November 2026

The owner requested pencil/three-dot controls, status changes inside Edit and
Delete rule in the menu. Rechecked original section 4.2.2 reward/QR/disposal
attributes against the existing mappings: all original and approved fields
remain. One additional nullable attribute was separately reported and approved:
`reward_rule.deleted_at timestamptz`, mapping to `RewardRule.deletedAt`. NULL is
unmarked; a timestamp removes the logical rule from the current list while its
row and ledger references remain. The complete model/snapshot has 18 attributes.
Older backend responses omit the new property and parse as null.

Existing stored `is_active` is retained. Deleting stops all published revisions
under the logical key, marks only the latest row and adds an audit entry without
changing previous awards. A CHECK and updated immutable guard prohibit an
active deleted row and resurrection through old publication/create calls.
Latest-only reads cannot expose older rows after a deletion. Direct app writes
remain denied. The UI's `_action`/discard marker is transient and never sent as
rule entity data. No status values, IDs or other attributes are renamed/removed.

`reward_rule_delete_20261117.sql` was applied after separate owner approval on
18 November 2026; it adds
one column/CHECK, replaces five rule functions and adds a protected delete RPC.
Installation deletes/deactivates no rules, alters no rates/balances and changes
no other entities or hardware functions. Live read-only source, role, schema and
existing-data preservation checks passed. See
[scope and checks](../docs/reward_rule_delete_20261118.md).

## Simple Smart Bin rule editing — applied 17 November 2026

The owner requested a simple points form and Edit rule instead of copy/version
controls. Rechecked extracted Project 1 section 4.2.2 reward, QR and disposal
attributes: all original and approved attributes remain. No entity/column is
added, removed or renamed. `RewardRule.toMap()` maps all 17 existing snake_case
rule attributes back from the complete Dart model for a typed optimistic
snapshot; dates are UTC ISO timestamps. This is transient request data only.

The Smart Bin UI hides weight/cap/campaign/date controls. The new admin API
derives fixed-item values: cap equals points (minimum 1 for zero-point rules),
zero weight/campaign rates, no end/campaign dates, and starts on publication or
published edit. The shared stored fields and advanced Home Collection/Marketplace
forms remain. Existing rule-key/source/item-type identities stay fixed on edit.

Editing retains earlier rule rows and their ledger references internally using
existing `version`, while a new latest-only read shows one logical rule per key.
No previous award is recalculated. Unchanged saves are no-ops; stale snapshots
and conflicting publications are rejected atomically. Existing immutability,
reward, hardware and customer functions are unchanged. Three protected admin
functions in `reward_rule_simple_admin_20261117.sql` were installed after
separate owner approval on 17 November 2026. Read-only installed-source, grants,
role and preservation checks passed. Installation changed no existing records. See
[implementation and checks](../docs/reward_rule_simple_admin_20261117.md).

## Initial Smart Bin point rates — published 17 November 2026

Following the owner's delegated choice and explicit instruction to save the
stated rates, four existing `reward_rule` records were created and published:
USB cable 10, wired earphones 15, phone charger 20 and computer mouse 20 points
per accepted disposal. Each cap equals its base points; weight/campaign rates
are zero. No attributes, schema, models or functions changed. Existing audits
record creation/publication, and no historical earnings/balances were changed.
See [configuration and verification](../docs/smart_bin_item_type_rates_20261117.md).

## Smart Bin item-type rewards — applied 17 November 2026

The owner removed load-cell/HX711 weighing from the FYP. Checked the original
extracted section 4.2.2 QR/disposal/reward tables against the mappings below:
all six original QR fields, seven disposal fields, five reward-account fields
and seven reward-transaction fields remain, including the approved bin-code
mapping. No original attribute is added, dropped or renamed. Weight was not an
original disposal attribute. All approved later entity attributes also remain.

`reward_rule.weight_points_per_kg` / `RewardRule.weightPointsPerKg` remain shared
compatibility attributes for other modules and immutable historical versions.
New Smart Bin rules save zero for that attribute; Smart Bin calculations ignore
it even on older rules. Points use item type, configured base points, existing
eligible campaign bonus and cap. Home Collection/Marketplace behavior is intact.
No schema attributes are added. `SmartBinDemoData.itemTypeRewards` maps transient
RPC `reward_basis=item_type`; it is not stored. New demo receipts omit the old
`weight_kg` key; old receipts remain. Demo reads no longer project
`demo_weight_kg`, and customer demo screens have no weight field.

Compatibility RPC weight parameters retain their signatures, but Smart Bin
actions neither require nor use/store them. New Smart Bin ledger breakdowns omit
weight inputs/components; existing immutable entries and balances remain.
`smart_bin_item_type_rewards_20261117.sql` was separately approved and applied
on 17 November 2026. Installed source, grants, role checks and all preservation
fingerprints passed. It replaces four functions only and changes no stored
records/rates/switches. See
[scope and validation](../docs/smart_bin_item_type_rewards_20261117.md).

## Connected customer demo — applied 17 November 2026

The owner revised the sandbox design to save customer demo attempts in normal
Supabase records and explicitly selected normal-wallet credits for redemption
testing. Checked against the original section 4.2.2 QR/disposal/reward attributes
and existing approved mappings/extensions: every attribute remains.

Additional source attributes reported to and explicitly approved by the owner:
`qr_code_session.is_demo` and `disposal_record.is_demo`, boolean NOT NULL default
false, mapping to existing complete Dart models' new `isDemo` properties. The
admin projection inherits the same property. Existing rows are hardware-origin
by default. Source cannot be toggled after creation; a composite FK preserves
source consistency between a disposal and its QR. No dictionary identifier,
status or existing attribute is omitted or renamed.

Explicit nullable-evidence exception: `recorded_by_device_id` and `device_event_id`
remain on `disposal_record`, but are null only on `is_demo=true` records. CHECKs
require both for hardware rows and prohibit fabricated device/event IDs on demo
rows. Used hardware QRs retain all original verification requirements; used demo
QRs omit only the verified device identity. All other constraints remain.

The existing private workspace gains a `state.connected_results[disposal_id]`
JSON receipt (`result`, `item_type`, `weight_kg`, `rule_id`, `transaction_id`) for
retries. It no longer supplies newly created demo records or a fake reward wallet.
Old sandbox state is retained without automatic migration or conversion to points.
Transient `storage_mode=normal` identifies the new RPC response; it is not a new
entity attribute. Existing response `demo_points` now derives each record's net
points from the normal ledger; `demo_weight_kg`/`demo_rule_id` project the private
receipt. These are not new public table columns. Normal reward tables/rules and original reward model attributes
are unchanged; accepted tests post through the existing active-rule reward core.

`smart_bin_connected_demo_20261117.sql` was applied after separate explicit owner
approval. Read-only source, access and preservation checks passed. Installation
copied/created no records, credited no wallets, activated no rates and changed no
approvals/switch values. See
[design and validation](../docs/smart_bin_connected_demo_20261117.md).

## Smart Bin demo sandbox — applied 17 November 2026

Checked against the original section 4.2.2 QR, disposal and reward attributes
below, the existing Phase 2A/Phase 3 extensions and the approved `bin_code`
mapping. The owner requested an explicitly controlled demo workflow before IoT
integration. All original/approved real entities and their Dart models remain.

Two additional owner-approved private operational entities are:
`smart_bin_demo_private.access(customer_id, enabled, granted_by, updated_at)` and
`smart_bin_demo_private.workspace(customer_id, state, updated_at)`. `state` is a
bounded JSON sandbox with a complete current QR session, disposal records,
five-attribute wallet and complete reward-transaction shapes. Original snake_case
keys are retained and parsed using the existing complete Dart models. No new
real device/verification identity is fabricated: device/event values are null.
The sandbox keeps current QR state and up to 25 disposal records, not permanent
session history. Reset intentionally clears that test workspace only.

Additional demo JSON values are explicitly reported: private `qr_hash` (never
returned), and record `demo`, `demo_weight_kg`, `demo_rule_id`, `demo_sample_rate`,
`demo_points`. Rule previews read existing rule fields and do not activate them.
`SmartBinDemoData` is a transient aggregate, not another stored entity. Demo
wallet/transaction values never enter the actual reward tables or vouchers.
After separate explicit owner approval, only `smart_bin_demo_20261117.sql` was
installed and verified on 17 November 2026, adding three role-checked RPCs and
two empty private tables. Read-only live role/storage checks passed. Existing
data, rewards, columns, policies and function fingerprints remained unchanged.
It granted no accounts and left the existing demo switch unchanged (already ON).
See [design, mappings and setup](../docs/smart_bin_demo_20261117.md).

## Administrator disposal browsing — applied 17 November 2026

Checked against the original section 4.2.2 `disposal_record` attributes below,
the owner-approved `bin_id` → `bin_code` mapping, and the three approved Phase 2A
device/verification attributes. `SmartBinAdminDisposal` extends the complete
`SmartBinDisposal` model and retains every attribute. No entity attributes,
tables, identifiers, statuses or reward posting rules are changed.

Four additional read-projection values are reported for the owner's review:
`customer_name` maps from `profiles.display_name` through `customer.user_id`;
`location_name` maps from the existing `smart_bin.location_name`;
`awarded_points` sums existing matching Smart Bin earn entries in the customer's
reward account; `reversed_points` sums their matching full ledger reversals.
These map to Dart `customerName`, `locationName`, `awardedPoints` and
`reversedPoints`, respectively. They are joined/derived response values, not
new stored attributes. Net points, search, date period, sorting and pagination
are transient. After separate explicit owner approval, only the admin-only
`admin_list_smart_bin_disposals` read function was installed and verified on
17 November 2026. Live read-only role checks passed; existing data, rewards,
columns, policies and function fingerprints remained unchanged. See
[implementation and checks](../docs/smart_bin_admin_disposals_20261117.md).

## Administrator sorting — applied 12 November 2026

Checked against the section 4.2.2 mapping below. All nine approved directory
attributes, four stored statuses and history mappings remain unchanged.
`smart_bin_admin_sorting_20261111.sql` adds an admin-only read RPC with a
whitelisted `p_sort` parameter. Sort options/controller selection and the internal
ordering rank are transient values, not stored or additional response attributes.
Existing list and mutation contracts remain intact. After separate explicit owner
approval, only this read function was installed and verified on 12 November 2026.
All stored records and pre-existing function fingerprints remain unchanged. See
[sorting design and verification](../docs/smart_bin_admin_sorting_20261111.md).

## Administrator All filter — applied 11 November 2026

The owner requested All to include archived bins. Checked against the existing
section 4.2.2 mapping: all nine approved attributes, four stored status values and
history mappings remain unchanged. `smart_bin_admin_all_filter_20261111.sql`
changes only the admin list predicate, adding no stored or response attributes.
Status-specific views still exclude archived rows; customer directory RLS stays
unchanged. After separate explicit owner approval, only this correction was
installed and verified on 11 November 2026, without changing any stored rows. See
[All filter correction](../docs/smart_bin_admin_all_filter_20261111.md).

## Restore archived Smart Bins — applied 11 November 2026

The owner revised retirement behavior to allow admin restoration. Rechecked
against the section 4.2.2 mapping below; no attributes are added, omitted or
renamed. The separately owner-approved `smart_bin_restore_20261111.sql` reuses
`smart_bin.archived_at`: a timestamp means archived until restoration; NULL means
current. Restore clears it with status Unavailable, preserves all other fields,
and leaves old ESP32 credentials revoked. Prior archive timestamps remain in
the existing audit snapshots. `p_archived_at` is transient confirmation metadata,
not another stored field. After separate explicit approval, this correction was
installed and verified on shared Supabase on 11 November 2026. No existing bin
was restored and all data/reward fingerprints remain unchanged. It supersedes
the original permanent-retirement rule. See [restore design and verification](../docs/smart_bin_restore_20261111.md).

## Smart Bin retirement extension — applied 11 November 2026

Rechecked the Smart Bin report `(M)GohJiaZhe_Project I Portfolio.pdf`, section
4.2.2, PDF pages 101–102, Tables 4.13–4.14, against the owner-approved merged
directory below. The owner requested separate Archive and Delete actions.
All eight deployed directory attributes and all history attributes remain.
The separately owner-approved `smart_bin_archive_delete_20261111.sql` adds one attribute:
`smart_bin.archived_at` nullable `timestamptz`, mapping to
`DisposalBin.archivedAt`. NULL means current; a timestamp means permanently
retired. It was installed and verified on shared Supabase on 11 November 2026,
making nine columns; all six existing bins remain current. It is retirement
metadata, not a fifth status, another identifier or an operating-status field.
The four status values remain unchanged; an archived bin has status unavailable.
Actor identity and before/after snapshots use the existing audit log.

`admin_list_smart_bins` also derives transient `can_delete` metadata from the
absence of disposal, QR-session and private device references. Flutter exposes
it through `SmartBinAdminResult.deletableCodes`; it is not a stored attribute.
`lifecycleAvailable` is transient deployment-capability metadata. Existing
eight-column reads remain compatible before this migration is approved.
See [archive/delete implementation and deployment boundary](../docs/smart_bin_archive_delete_20261111.md).

## Owner-approved design: one place, one bin — 10 November 2026

**The main migration and separately approved directory RLS correction were deployed
and verified on 10 November 2026.** See
[deployment evidence](../docs/smart_bin_deployment_20261110.md). This replaces
the earlier undeployed two-table administrator-management proposal. Rechecked
Project 1 section 4.2.2, Tables 4.13–4.14, Smart Bin PDF pages 101–102, against
the supplied Database.txt. The owner explicitly requested merging `bin_location`
into `smart_bin` rather than maintaining two entities.

The owner subsequently approved **one permanent readable `bin_code` only**.
The owner also explicitly approved a single status. The current local design
has eight `smart_bin` columns: `bin_code, fill_level, status, last_updated,
location_name, address, latitude, longitude`. This supersedes the previous
nine/ten/eleven-column drafts. There is no separate operating-status field.
`status` allows only normal, almost_full, full and unavailable.

Explicit owner-authorized deviations from section 4.2.2:

| Original attribute | Current storage / mapping |
| --- | --- |
| `smart_bin.bin_id` | Retired; existing unique `bin_code` is now the primary key |
| Both former `location_id` attributes | Retired after location-field backfill |
| Location name/address/coordinates | Same names and values on `smart_bin` |
| `bin_location.operating_status` | Retired; inactive/maintenance map to the single `status=unavailable` |
| Legacy status offline/maintenance | Map to unavailable; the other three values remain |
| `qr_code_session.bin_id` | `qr_code_session.bin_code` varchar, mapped through the original bin code |
| `disposal_record.bin_id` | `disposal_record.bin_code` varchar, same mapping |
| Private `device.bin_id` | Private `device.bin_code` varchar, same mapping |

All other original and Phase 2A attributes remain. This is an explicit owner
revision, not a silent omission or rename. The historical entity table below
remains the original report transcription; the report ERD/dictionary needs these
revisions. The PDF is not edited. Codes become immutable. The 10 November
read-only hosted preflight found one leading TAB on `SB-JHR-001`; the current
local migration explicitly proposes removing only that tab before key mapping,
with a collision guard and separate live-write approval still required. Other
codes remain unchanged. See [preflight evidence](../docs/smart_bin_deployment_preflight_20261110.md).
The temporary conversion map is discarded on commit; no alternate
stored bin identifier or compatibility lookup is retained. Unknown consumers
or data conflicts abort the entire transaction.

`DisposalBin`, `DisposalQrSession` and `SmartBinDisposal` expose `binCode` rather
than `binId`. `DisposalBinLocation` projects the same row without a location ID.
The generic customer directory `SmartBinRecord.id` and UI route/selection IDs
are aliases of that same bin code, not independent stored attributes. Queries
use the code primary key; the admin UUID-to-code display lookup is removed.
RPCs use `p_bin_code text` for admin save, customer QR creation and privileged
provisioning. Old UUID overloads are removed. Device/session/request UUIDs,
QR token format, secrets, authorization, rate limits and pending-disposal rules
are preserved. Existing hardware HTTP action parameters remain unchanged.

`p_accepting_disposals` is a transient admin enable request, not a stored
attribute. `p_expected` and derived `is_unavailable` are transient too. The
single Unavailable state is a manual disable that telemetry cannot clear.
New and moved bins are Unavailable. On 11 November the owner requested
manual enablement without hardware prerequisites: the separate
`smart_bin_admin_manual_enable_20261111.sql` correction derives the fill status
from the saved reading and preserves all timestamps. It was installed and
verified after explicit owner approval. QR hardware-readiness checks remain
unchanged. See
[manual enable correction](../docs/smart_bin_manual_enable_20261111.md).
The owner then clarified that enabling must require a connected ESP32, but not
a recent fill reading. The separate
`smart_bin_admin_connected_enable_20261111.sql` correction enforces the existing
device connection window only, preserving all stored fields and QR guards.
It was installed and verified after separate explicit approval, superseding the
manual-enable rule.
See [connected-only enable design](../docs/smart_bin_connected_enable_20261111.md).
The owner earlier
approved displaying the saved status directly on customer pages, matching the
administrator view, instead of changing its label when readings become old.
The existing `last_updated` remains visible separately; `SmartBinRecord.lastUpdated`
now exposes that same dictionary attribute for customer details, not a new stored
field. QR creation still checks recent readings and device connection on the
server. No second availability flag/reason column is introduced.

Monitoring fields are not editable;
active QR/deposit guards and atomic audit writes remain. The conversion verifies
all linked rows, device credentials and state against mapped before-images.
Existing audit snapshots, reward/user entities and teammate function bodies are
unchanged. See [current schema, API, migration and limitations](../docs/smart_bin_admin_management.md).

## Administrator connection display — 11 November 2026

Rechecked Project 1 section 4.2.2 against extracted report tables 23–24 and the
owner-approved eight-column merged directory above. All current attributes
remain. The owner requested just Connected/Disconnected, grouping missing
devices with devices that stopped communicating, without reason explanations.
No persisted connection-status field, table, device attribute or bin status is
added. The `admin_smart_bin_connections(text[])` read-only RPC derives
temporary `server_time` and `connected_until` response metadata from the existing
private `device.bin_code`, `revoked_at` and `last_seen_at` fields. It exposes no
device identifiers or credentials and requires an active administrator.
`SmartBinConnectionSnapshot` and the optional result metadata are transient
display values. The owner separately approved this read function, and it was
installed and verified on shared Supabase on 11 November 2026; no directory or
device data changed.
See [design and deployment boundary](../docs/smart_bin_connections_20261111.md).

## Smart Bin administrator read-only foundation — 10 November 2026

Rechecked Smart Bin Project 1 section 4.2.2, PDF pages 101–104, Tables
4.13–4.16, against the attributes below. The administrator views reuse the
unchanged complete `DisposalBin`, `DisposalBinLocation`, `DisposalQrSession`,
and `SmartBinDisposal` models, including all Phase 2A additions. No entity or
persisted attribute is added, omitted, renamed, or changed. `SmartBinAdminResult`
contains transient page rows, a lookahead flag, and a joined bin-ID/code lookup;
these are display/pagination data only. IDs and timestamp mappings remain the
existing Phase 2A mappings. See [administrator foundation](../docs/smart_bin_admin_foundation.md).

## Collector invitations and buyback receipts — 17 November 2026

Additive migration `collector_accounts_buyback_20261117.sql`. Checked the existing
§4.2.2 mappings for User, Collector, Booking_Appointment and Pickup_Task and the
Buyback_Payout extension below. No original attribute is removed or renamed.
Passwords remain exclusively in Supabase Auth; neither the administrator form
nor public tables store passwords or activation codes.

**New entity: Collector_Invitation** (one per normalized email):

| Attribute | Type / constraint | Meaning |
|---|---|---|
| invitation_id | uuid PK | Invitation identifier. |
| email | text unique, lowercase | Invited address; existing accounts require explicit Users & Roles handling. |
| user_id | nullable uuid unique FK profiles.id | Auth/profile identity provisioned by the server. |
| display_name, phone | text not null | Staff name and contact details. |
| vehicle_no, assigned_area | nullable text | Initial work details; area is descriptive, not the geographic schedule boundary. |
| invited_by | uuid FK profiles.id | Administrator authorizing creation. |
| delivery_status | text: pending/sent/failed/delivery_unknown | SMTP delivery outcome; sent means accepted by SMTP, not inbox confirmation. |
| created_at, dispatch_started_at, last_sent_at | timestamptz; last two nullable | Creation, resend throttle and last successful SMTP acceptance. |
| activated_at | nullable timestamptz | Collector verified the email code and set a password. |
| attempt_count | integer default 0 | Invitation dispatch attempts. |
| last_error | nullable text | Safe error text, no credentials or OTPs. |

Existing **User.status → profiles.status** adds `invited` for these accounts.
Invited profiles are excluded from scheduled capacity and assignment until
activation. New Collectors start unavailable and need working details and
published shifts. Existing Collector accounts remain unchanged. The server
also checks pending invitations in current_app_role; normal role/status edits
cannot enable an unactivated invitation. Auth app_metadata stores the server's
collector_invitation_id as a provisioning recovery marker, never a signup role.

**Additional Buyback_Payout attributes:**

| Attribute | Type / default | Meaning |
|---|---|---|
| transferred_at | nullable timestamptz | Administrator-entered actual bank transfer time. paid_at remains server recording time. |
| proof_path | nullable text | Immutable bank proof in private ecocycle-payout-proofs; admin-only read. |
| receipt_snapshot | nullable jsonb | Frozen receipt number, booking/device/customer, accepted amount, method, masked account, transaction reference and timestamps. Historical paid rows receive a snapshot at migration; unknown transfer time stays NULL. |
| received_at | nullable timestamptz | Optional customer's acknowledgement; does not alter paid status. |
| issue_status | text default none: none/open/resolved | Payment support case state. |
| issue_note, issue_reported_at | nullable text / timestamptz | Customer's current issue and report time. |
| resolution_note, resolved_at, resolved_by | nullable text / timestamptz / uuid FK profiles.id | Administrator's resolution. |
| payout_events | jsonb default [] | Append-only guarded history of transfer, failures, issues and resolutions. |

Existing payout statuses stay awaiting_offer/pending/paid/cancelled. Collection
completion, recorded payment and customer receipt acknowledgement are separate.
No bank verification or automatic payout API is implied. Pending transfers
require proof, actual transfer time and a reference before recording. The old
admin_mark_payout_paid endpoint refuses incomplete legacy requests. Cash still
uses the assigned Collector's existing guarded payment endpoint and receives a
receipt automatically. Failed attempts do not produce success mail or receipts.
Unresolved payment issues also block account deletion, deactivation and role
changes through the existing open-work checks, even when payout_status is paid.

Storage adds private **ecocycle-payout-proofs**, 5 MB JPEG/PNG/PDF objects; the
current mobile/web upload UI accepts JPEG/PNG. Only active administrators may
insert/read; no client update/delete policy. Receipt PDF downloads use the
existing user's private ecocycle-documents/receipts folder. Receipt numbers use
BR plus the full payout UUID, avoiding short-reference collisions.

RPCs: reserve_collector_invitation/provision_invited_collector/
activate_invited_collector (service-only), buyback_payout_details (role and
ownership guarded), admin_record_buyback_transfer, admin_note_buyback_failure,
customer_buyback_response and admin_resolve_buyback_issue. New notification
events: admin_payout_issue and payout_issue_resolved. Existing payout_paid now
opens the receipt in the app and includes its PDF in the business email worker.
No old notifications are resent by the migration.

New Edge Function: collector-account; update notification-email. Existing
business SMTP secrets are reused. COLLECTOR_ACTIVATION_URL is optional for a
published HTTPS activation page; otherwise ecocycle://activate-collector opens
the mobile form, with Staff → Activate collector account as the email-code
fallback. Activation verifies an Auth OTP in an isolated session and returns
no token to the administrator. The public activation operation never grants
administrator roles.

## Manual inspection price approval — 16 November 2026

Additive migration: `collection_price_approval_20261116.sql`, after
`onsite_appraisal_20261116.sql`. Rechecked the extracted Project 1 §4.2.2
Price_Appraisal, Collector and Pickup_Task attributes; none are removed or
renamed. The original final_price remains NULL until customer acceptance.

Additional attributes on **Pickup_Inspection**:

| Attribute | SQL type / default | Meaning |
|---|---|---|
| price_review_status | text NOT NULL, not_required | not_required, pending, approved or rejected. Preserves the approval outcome after customer response. Historical offers default to not_required. |
| quote_version | integer NOT NULL, 1; >0 | Incremented on a returned price revision. Admin and Collector mutations must supply the current version. |
| price_reviewed_by | uuid nullable, FK profiles.id | Active administrator who reviewed this version. Cleared on resubmission; historical decisions remain in history. |
| price_reviewed_at | timestamptz nullable | Server time of approval or return. |
| price_review_note | text nullable | Administrator feedback, maximum 1000 characters; rejection requires trimmed 10–1000. |
| price_review_history | jsonb NOT NULL, [] | Append-only through guarded RPCs: action, version, actor, time, amounts/reason or review note. Submission records both policy limits. No client write grant. |

The existing `offer_status` adds **pending_admin** and **revision_required**.
Existing pending_customer/accepted/declined remain. Approval compares the
absolute manual difference from `recommended_price`: direct submission is
allowed only when difference <=10% **and** <=RM100. Changes caused by the
inspection answers themselves do not trigger this manual-price gate.

While approval/revision is outstanding, booking/task remain arrived; the
customer cannot accept, complete collection or trigger payout. Approval changes
them to awaiting_customer. Revision changes price/reason only and preserves
condition answers, report, snapshot and photo evidence.

RPCs: `admin_review_inspection_price(uuid,integer,boolean,text)` and
`collector_revise_inspection_price(uuid,integer,numeric,text)`. Both serialize on
booking/task/inspection locks, verify role/state/version, and prevent stale or
duplicate actions. The existing customer response still verifies ownership,
awaiting_customer and pending_customer. A database trigger additionally blocks
pending/rejected approvals becoming acceptable offers. Original submit and
review RPC signatures remain unchanged; review adds status/version/note/time.

Notification settings add admin_price_review, collector_price_review and
customer_price_review; they use the existing notification/email pipeline.
Audit events add inspection.price_submitted/approved/rejected. No new Storage
bucket, secret, Edge Function or public table is required.

FYP data configuration `segamat_demo_service_20261116.sql` uses the existing
service-area, weekly-template and schedule entities. It adds **no columns**.
The area is named `Segamat town & surroundings` and covers a 10 km circle
around the saved college map point. `segamat_service_area_name_20261124.sql`
updates the display name on the existing service-area ID. Two Collectors
can share an area, with separate templates and one capacity unit per published
working Collector/slot. The second account is not automatically created.

## On-site appraisal and photo review — 16 November 2026

Additive migration: `onsite_appraisal_20261116.sql`. All original attributes and
historical records remain. Operating/deployment details: `onsite_appraisal.md`.

| Existing entity | Added attribute | SQL type / default | Meaning |
|---|---|---|---|
| price_appraisal | pricing_snapshot | jsonb, nullable | Reference value, all 27 v2 factors, rule version, method, source and capture timestamp saved for new customer estimates. Old rows stay NULL. |
| pickup_inspection | recommended_price | numeric(10,2), nullable | Server-calculated recommendation from confirmed inspection answers. Separate from proposed/final price. |
| pickup_inspection | pricing_snapshot | jsonb, nullable | Exact reference/factors used. Source is original_estimate or legacy_current_rules; legacy data is not presented as historical rules. |
| pickup_inspection | calculation_breakdown | jsonb, nullable | Component factors, raw and capped factors, minimum salvage factor and duplicate-fault safeguards generated by condition_quote. |
| pickup_inspection | price_adjustment_reason | text, nullable | Required trimmed length 10–1000 when proposed_price differs from recommended_price; maximum 1000. |

New entity **Inspection_Image_Check** (`public.inspection_image_check`):

| Attribute | SQL type / constraint | Meaning |
|---|---|---|
| check_id | uuid, PK, generated | Evidence record ID. |
| pickup_task_id | uuid, NOT NULL, UNIQUE, FK pickup_inspection.pickup_task_id | One saved check for the submitted inspection. |
| photo_path | text, NOT NULL | Object path in private ecocycle-pickup-proofs; set from validated uploaded proof. |
| prediction | text, NOT NULL, enum check | cracked, scratches, no_obvious_crack or inconclusive. For scratches, the confirmed grade maps flawless to minor_scratches and cracked to heavy_scratches. Other declared grades are retained. |
| confidence | double precision, nullable, 0–1 | Model score; not measured accuracy. |
| model_version | text, NOT NULL, trimmed 1–100 characters | Client-reported model identifier, or unavailable. |
| image_sha256 | text, NOT NULL, 64 lowercase hex characters | Client hash of exact submitted JPEG; SQL does not inspect pixels. |
| declared_screen_condition | text, NOT NULL | Screen answer when the selected photo was analysed. |
| confirmed_screen_condition | text, NOT NULL | Current inspection screen answer, validated against submitted answers. |
| consistency_status | text, NOT NULL, enum check | Server-derived consistent, possible_mismatch, inconclusive or not_applicable. |
| resolution_note | text, nullable | Physical check note; required 10–1000 characters except for consistent results; maximum 1000. |
| reason | text, NOT NULL | Model/fallback explanation, maximum 500 characters. |
| created_at | timestamptz, NOT NULL, now() | Transaction creation time. |

RPC-only access: RLS enabled; no direct table read/write grants to anon or
authenticated. `collector_preview_inspection(uuid,jsonb)` requires the assigned,
active, arrived Collector and a verified handover. It returns suggested price,
original answers, immutable new-estimate price basis and an ephemeral preview
checksum. `collector_submit_inspection_v2(uuid,jsonb,integer,text,numeric,text,text,text,jsonb)`
locks task/booking, recalculates/validates the preview and saves all inspection,
price and image-check fields atomically. With the subsequent approval migration,
only within-policy or administrator-approved prices set awaiting_customer.
The old six-argument submit function refuses submissions requiring an app update.
`staff_inspection_review(uuid)` admits an active admin or assigned active Collector.
`customer_collection_review(uuid)` admits only the active owning customer. Both
review projections add these fields plus item_id/original_answers; these two
projection values are not new columns. Existing private Storage policies and
60-second signed links apply. Only customer acceptance records final_price.

The image result is advisory/client-reported. Metadata validation and consistency
calculation do not certify that the photographed device is genuine or belongs to
this job. An inconclusive result requires physical verification, not an invented
AI verdict. No extra photo-based deduction is added to the rule-based price.

## Collector planning phases 1, 2 and 4 — 10 November 2026

Implementation: `collector_planning_20261110.sql`; optional daily execution:
`collector_planning_cron_20261110.sql`. These are local deployment files; cloud
installation is a separate step. No phase-3 leave/change-request entity is added.

Rechecked Project 1 §4.2.2: all five original Collector attributes, eight
Booking_Appointment attributes and seven Pickup_Task attributes remain.
`collector.assigned_area` remains the original descriptive work-area attribute;
structured service coverage is an addition, not a replacement. `user.password_hash`
continues to map only to Supabase Auth. Shared Reward schema/role guards remain intact.

### New entity: Collection_Service_Area (`public.collection_service_area`)

| Attribute | SQL type | Constraint / default | Description |
|---|---|---|---|
| service_area_id | uuid | PK; generated | Stable service-area identifier. |
| name | text | Required; unique; trimmed length 1–100 | Administrator-defined area name. |
| latitude | double precision | Required; −90 to 90 | Coverage centre latitude. |
| longitude | double precision | Required; −180 to 180 | Coverage centre longitude. |
| radius_km | numeric(6,2) | Required; 0.10–100.00 | Coverage radius in kilometres, measured by great-circle distance. |
| is_active | boolean | Required; true | Enables matching for new pickup locations. |
| created_by | uuid | Nullable FK → profiles.id | Creating administrator. |
| updated_by | uuid | Nullable FK → profiles.id | Most recent editing administrator. |
| created_at | timestamptz | Required; now() | Creation timestamp. |
| updated_at | timestamptz | Required; now(); set on edit | Latest edit timestamp. |

An active area containing the pickup map point is selected by the nearest centre,
then UUID for ties. Overlapping coverage does not combine staff from multiple areas.
Names do not substitute for map coordinates. Area boundary/deactivation changes are
blocked while future working slots or matching open bookings depend on the area.

### New entity: Collector_Schedule_Template (`public.collector_schedule_template`)

| Attribute | SQL type | Constraint / default | Description |
|---|---|---|---|
| template_id | uuid | PK; generated | Weekly-template identifier. |
| collector_id | uuid | Required; UNIQUE FK → collector.collector_id | One saved weekly template per collector. |
| service_area_id | uuid | Required FK → collection_service_area.service_area_id | Area for newly generated working slots. |
| weekly_slots | jsonb | Required object; validated by write RPC | Seven ISO weekday keys `1`–`7`, each containing an array of working slot strings; empty array means off. |
| effective_from | date | Required | First date covered by the template. |
| effective_to | date | Nullable; >= effective_from | Last covered date; NULL means no fixed end. |
| is_active | boolean | Required; true | Allows template publication/generation. |
| auto_extend | boolean | Required; false | Opt-in generation of missing dates through the next 30 days. |
| created_by | uuid | Nullable FK → profiles.id | Creating administrator. |
| updated_by | uuid | Nullable FK → profiles.id | Latest approving/editing administrator. |
| created_at | timestamptz | Required; now() | Creation timestamp. |
| updated_at | timestamptz | Required; now(); set on edit | Latest template edit timestamp. |
| last_generated_at | timestamptz | Nullable | Latest successful automatic-extension check, including checks with zero new dates. |
| last_generation_error | text | Nullable; writer stores at most 500 characters | Latest extension failure; cleared after success or template save. |

Valid slots: `09:00-11:00`, `11:00-13:00`, `14:00-16:00`, `16:00-18:00`,
interpreted in Asia/Kuala_Lumpur. Template save does not rewrite published days.
A weekly example is `{"1":["09:00-11:00","11:00-13:00"],"2":[],"3":[],"4":[],"5":[],"6":[],"7":[]}`.

### Additional attributes on existing entities

| Entity | Attribute | SQL type / constraint | Description |
|---|---|---|---|
| collector_schedule | service_area_id | Nullable uuid FK → collection_service_area | Published slot coverage; legacy rows remain NULL until explicitly mapped. |
| collector_schedule | template_id | Nullable uuid FK → collector_schedule_template | Source template for template-generated rows; NULL for manual/copy/legacy rows. |
| collector_schedule | schedule_source | Required text; default `legacy`; `legacy/manual/template/copy` | Provenance of the latest slot publication. Automatic generation uses `template`. |
| booking_appointment | service_area_id | Nullable uuid FK → collection_service_area | Server-matched area at booking creation/rescheduling; legacy rows may remain NULL. |

Original schedule, booking, consent, payout, inspection and task attributes remain.
Dart `CollectionServiceArea.id` maps `service_area_id`; `CollectorWeeklyTemplate.id`
maps `template_id`; entry `source` maps `schedule_source`. The newly represented
schedule audit properties map existing `created_by`, `updated_by`, `created_at`,
`updated_at` columns; these four columns are not new database additions.

### Publication, capacity and permissions

The UI requests an authenticated server preview before publication. Preview rows,
`days_to_publish`, `can_publish` and `preview_token` are transient RPC results, not
stored attributes. The server recomputes the preview before publication. Any
conflict/stale token rejects the batch without partial changes. Timetable, assignment
and booking writes use the existing transaction-scoped timetable lock. Published
rows remain unique by collector/date/slot: one collector supplies one booking place
per two-hour slot. A future slot does not depend on the current Available switch;
same-day dispatch still requires Available.

Capacity depends on an active collector account with vehicle/work-area details and
published working slots in the matched area. No-service, outside-area and full-slot
responses disable booking. Legacy booking coordinates contribute to the matched area
count when a stored area is absent; global capacity also remains protected. An
assigned legacy slot can be labelled with the matching area without changing the
assignment; moving an assigned slot to a different area or off duty requires
reassignment. No coordinates/areas are guessed or backfilled during migration.

Fill-only publication preserves any existing date, including explicit off days.
Replace mode retains booking/capacity guards. Daily automatic extension runs only
for active opted-in templates, from tomorrow to today + 30, within template dates.
Manual days, partial days and off days are preserved. Changing a template affects
future missing dates; changing existing dates requires previewed replace mode.

New tables have RLS enabled and no direct application read/write grants. Guarded
admin RPCs manage areas/templates/publication. Collectors read only their own
published timetable; customer slot queries expose availability, not staff identities.
`area_name`, `day_tasks`, `previous_stop_km` and `recommended` are computed response
fields, not stored attributes. Recommendation ranks eligible staff by fewer daily
assignments, then shorter distance from the previous booked stop when available.
Distance is straight-line, not road travel time or route optimization. Admin approval
and the final server conflict check remain mandatory.

### Profile integration with the existing shared Reward wallet

Home Collection Profile → Rewards opens the teammate's existing `RewardsPage`.
Profile uses `profiles.reward_points`, maintained by the existing Reward balance
projection; wallet uses `get_reward_wallet` → `reward_account.total_points`.
Returning from the wallet or re-entering/refreshing Profile reloads the projection.
Smart Bin retains the existing Rewards-tab navigation. No separate reward balance,
new reward column, automatic earning rule, voucher schema or reward migration is
introduced by this change. Existing earning/redemption rules remain authoritative.


## Lifetime earned points and accepted-item guidance — 6 November 2026

Rechecked both supplied PDFs, section 4.2.2 (Smart Bin report PDF p.95 and
Home Collection report PDF p.129). All five original `reward_account` fields
remain. `total_points` still means the current spendable balance.
`RewardAccount.lifetimeEarnedPoints` maps the optional RPC JSON property
`lifetime_earned_points`, derived from the complete ledger with the existing
tier policy. It is not a stored attribute or a second wallet/balance. No original
attribute is renamed, omitted or added to the database. The migration
`reward_lifetime_earned_20261106.sql` was subsequently approved and applied to
the linked ecoCycle project on 6 November 2026. See the deployment evidence in
`reward_lifetime_earned_deployment_20261106.md`.

The common accepted-item guidance uses the Smart Bin report's section 2.1.5,
PDF p.22 (printed p.20): USB cables, phone chargers, wired earphones, computer
mice. It is presentation content shared by bin/disposal screens, not a new entity,
per-bin database policy, AI classifier configuration or evidence of tested hardware.

## Smart Bin address search and directions — 6 November 2026

Checked against section 4.2.2, Tables 4.13–4.14 (archived source tables 23–24).
The existing `bin_location.address` is now fetched by the customer bin explorer
and mapped to `SmartBinRecord.address`. `SmartBinRecord` remains a flattened
display projection; its existing fields are retained. `name` is the legacy alias
of `smart_bin.bin_code`, not a new persisted name. The complete `DisposalBin`
and `DisposalBinLocation` dictionary models and all database attributes remain
unchanged. No entity or stored attribute is added, renamed or removed.

Directions links use the existing location latitude/longitude. Search, selection,
external-link loading and errors are transient UI state, not persisted data.

## Reward level policy and voucher extension — 5 November 2026

The owner approved Basic/Silver/Gold thresholds of 0/500/2,000 lifetime verified
earned points, excluding reversed earnings and opening balances. Local
`reward_tiers_20261105.sql` uses the existing `reward_account.tier_level` and ledger
attributes; no entity/attribute is added or omitted. This migration was subsequently
approved and applied on 5 November 2026.
The owner subsequently approved continuing with the [voucher design](reward_voucher_extension_design.md).
`reward_vouchers_20261105.sql` was also approved and applied to shared Supabase;
see [deployment verification](reward_voucher_deployment_20261105.md).
All original account/ledger/customer/Marketplace attributes remain. Added entities:

| Entity | Complete implemented attributes |
| --- | --- |
| reward_offer | offer_id, offer_key, version, title, reward_kind, points_cost, discount_cents, minimum_spend_cents, validity_days, stock_limit, redeemed_count, is_active, available_from, available_to, terms, created_by, created_at |
| reward_redemption | redemption_id, reward_account_id, offer_id, reward_transaction_id, idempotency_key, redemption_status, issued_at, expires_at, used_at |
| reward_voucher_reservation | reservation_id, redemption_id, checkout_id, reservation_status, reserved_at, hold_until, released_at |

Added `marketplace_checkout`: `subtotal_cents`, `discount_cents`,
`voucher_reservation_id`. Added `orders`: `subtotal_cents`, `discount_cents`,
`redemption_id`. Existing `total_amount` stays the payable RM amount and existing
item prices remain original prices. Money-off vouchers only are currently
implemented; `reward_kind` is restricted to `marketplace_discount` and
`discount_cents` is required. Minimum spend leaves at least RM2 payable.

Dart offer/redemption models map every attribute to camelCase. RPC `display_status`
is a computed expiry label, not a stored status rename; the embedded `offer` is
the immutable version join. Reservation attributes are server-only. Pending
redemption keys in SharedPreferences and selection/paging/loading are client
state, not new database columns. The seven original reward_transaction fields
remain, with `reward_redemption` as the previously reserved redemption source.
See [implementation/deployment details](reward_voucher_implementation.md).

## Shared Reward Phase 3 foundation — approved local implementation

After owner approval of Phase 3A, `shared_reward_phase3_20261105.sql` implements
all original reward attributes. It was applied to shared Supabase with separate
owner approval on 5 November 2026. UUID/TIMESTAMPTZ
mappings follow [the field specification](shared_reward_phase3_design.md).

- `reward_account`: all five original attributes; no additional columns.
- `reward_transaction`: all seven originals plus approved `idempotency_key`,
  `rule_id`, `balance_after`, `reverses_transaction_id`, `actor_user_id`, `reason`,
  `calculation_breakdown`.
- New `reward_rule`: `rule_id`, `rule_key`, `version`, `source_type`,
  `item_category`, `base_points`, `weight_points_per_kg`, `campaign_bonus_points`,
  `campaign_start_at`, `campaign_end_at`, `max_points`, `rounding_mode`,
  `effective_from`, `effective_to`, `is_active`, `created_at`, `created_by`.

Dart models retain these attributes using camelCase. Actor, reason and calculation
fields are nullable in customer responses because the RPC omits internal data;
admin responses include them. Wallet `displayName` comes from the existing profile
join, not a new stored attribute. Filters/pagination/loading/notices are UI state.
The private schema adds functions only. Existing audit logs record rule changes.
`profiles.reward_points` becomes an atomic compatibility projection of the wallet.
See [implementation notes](shared_reward_phase3_implementation.md) for safeguards.

## Shared Reward Phase 3A review - 5 November 2026 (proposal only)

Both reports' reward dictionaries were rechecked: all five `reward_account`
attributes and all seven `reward_transaction` attributes are retained in the
[approval design](shared_reward_phase3_design.md). That design separately lists
the proposed UUID/time mappings, seven additional transaction attributes and
the complete new `reward_rule` entity. These are reported to the owner for
approval, not implemented dictionary/schema changes. The
[read-only review](reward_phase3a_review_20261105.md) records live balances,
role/customer mapping, privileges and profile-guard compatibility constraints.
No reward table, model, persistence path or balance was changed in Phase 3A.

## Smart Bin Phase 2B — 5 November 2026 (Flutter only)

The new `smart_bin_disposal_data.dart` models were checked against the Smart Bin
report's section 4.2.2, PDF pages 102–104 (printed 100–102), and the Phase 2A
contract below. `DisposalQrSession` retains all six dictionary fields and the
six Phase 2A verification/closure fields. `SmartBinDisposal` retains all seven
dictionary fields and the three Phase 2A device/verification fields.
`DisposalBin` and `DisposalBinLocation` retain all six fields of each entity.
Database snake_case maps directly to Dart camelCase, e.g. `expired_at` to
`expiredAt`, `qr_session_id` to `qrSessionId`, and `disposed_at` to `disposedAt`.
No dictionary attributes were renamed in storage or omitted from these models.

`IssuedDisposalQr.payload` and `serverTime` represent the existing RPC response's
`qr_payload` and `server_time`; these are transient UI data, not new database
attributes. The payload is held only in memory. Snapshot, countdown, selected
bin, history pagination and loading/error state are also UI-only. There are no
new SQL columns, tables, reward structures or balance writes in Phase 2B.
Customer identity is resolved from authenticated `user_id` to `customer_id`.


## Smart Bin Phase 2A — 4 November 2026 (local, not deployed)

`smart_bin_phase2a_20261104.sql` implements all six `qr_code_session` and all
seven `disposal_record` dictionary attributes, checked against section 4.2.2 in
both supplied Project 1 PDFs. No attribute is omitted or renamed. IDs use UUIDs
to match the existing customer/bin relationships; `expired_at` retains its
original name. `customer_id` references `customer.customer_id`, resolved through
`customer.user_id`, rather than assuming it equals the Auth user ID.

Additional attributes, reported for the project owner's review:

| Entity | Added attributes | Purpose |
| --- | --- | --- |
| `qr_code_session` | `verified_at`, `verified_device_id`, `verification_request_id`, `evidence_deadline`, `closed_at`, `failure_reason` | Server verification time/device, retry identity, bounded deposit window and closure reason. |
| `disposal_record` | `recorded_by_device_id`, `device_event_id`, `verified_at` | Authenticated event attribution, deduplication and future authoritative acceptance time. |

New operational entities are in an unexposed schema, not customer-readable
profile columns. Their complete attributes are:

- `smart_bin_private.device`: `device_id`, `bin_id`, `label`, `secret_hash`,
  `created_at`, `revoked_at`, `last_seen_at`, `window_started_at`, `request_count`,
  `telemetry_sequence`, `telemetry_fill_level`, `telemetry_sampled_at`,
  `telemetry_distance_cm` (added by `smart_bin_station_distance_20261121.sql`).
- `smart_bin_private.session_secret`: `qr_session_id`, `token_hash`.
- `smart_bin_private.event`: `event_id`, `event_type`, `qr_session_id`,
  `device_id`, `actor_id`, `occurred_at`.

Only hashes of device and QR secrets are persisted. Public session metadata may
be subscribed to through RLS; secrets are never published through Realtime.
`session_status` keeps `active`, `used`, `expired`, `failed`. A `used` QR means
authorization consumed, not disposal completed. A separate device event creates
a `pending` disposal with non-null `item_type = 'unclassified'`; `disposed_at`
records server receipt time, not a measured hardware time. Following the owner's
5 November review, `disposal_record.qr_session_id` is tightened to NOT NULL:
this deliberately strengthens the report's nullable constraint; the attribute
and its name remain intact. Applying to existing null references fails rather
than inventing QR sessions or deleting records. Device telemetry sequence/fill/
UTC sample time are new operational attributes for freshness and replay checks.
The station's authenticated `telemetry` action accepts an optional numeric
`distance_cm` between 2 and 400 inclusive. The latest accepted sample stores
the measured HC-SR04 distance in this private device row and writes its
computed percentage to `public.smart_bin.fill_level` in the same transaction.
Distance participates in the sequence/replay check. A newer percentage-only
sample clears the device's previous distance. The customer App reads the
percentage from the existing bin record.
The statuses `accepted`, `rejected`, `reviewed` are reserved for future trusted
processing; this phase has no acceptance or reward endpoint. `verified_at` on a
disposal stays null until future evidence review accepts it.

Existing `bin_location`/`smart_bin` attributes, profile fields, Home Collection,
Marketplace and authentication functions are unchanged. No reward tables,
balances, rules or transactions are implemented or changed by Phase 2A.
`profiles.reward_points` remains untouched. The proposed one-wallet migration and
updated phase order are in [Shared Reward design proposal](shared_reward_design_proposal.md),
which requires approval before reward schema implementation. See the
[Phase 2A backend guide](smart_bin_phase2a.md) for API and deployment boundaries.

## Complete dictionary snapshot — 2 November 2026

The consolidated dictionary preserves all 20 original entities and 133 original
attributes, reconciles local SQL with the deployed Supabase schema, and identifies
planned and legacy definitions separately. The document below remains the
implementation contract and historical change log.

- [Complete editable Word dictionary](../artifacts/data-dictionary-2026-11-02/EcoCycle_Complete_Data_Dictionary.docx)
- [Searchable offline dictionary (local archive)](F:/StudioProjects1/EcoCycle_Local_Artifacts/data-dictionary-2026-11-02/index.html)
- [Structured dictionary and source inventory](../artifacts/data-dictionary-2026-11-02/EcoCycle_Complete_Data_Dictionary.json)

The searchable HTML preview, layout-check PNGs, contact sheets and rendered PDFs
are stored outside the Git project at
`F:/StudioProjects1/EcoCycle_Local_Artifacts/data-dictionary-2026-11-02/`.
Layout-check files are in the `qa` subfolder; final Word and structured JSON
documents remain under the project's `artifacts` directory.
Future Word rendering must use the `final-render` subfolder as the output directory.
`tool/qa/verify_complete_dictionary.py` reads the external folder by default and
accepts `--preview-dir` when a different local archive location is needed.

## Original baseline

Source: Chan Soon Kit_Project1.docx, section 4.2.2, tables 4.1-4.20.
Keep every listed attribute when implementing each entity. Additions must be
recorded separately and reported to the project owner.

| Entity | Required attributes |
| --- | --- |
| user | user_id, full_name, email, password_hash, phone_no, address, user_type, status, created_at |
| reward_account | reward_account_id, customer_id, total_points, tier_level, updated_at |
| reward_transaction | reward_transaction_id, reward_account_id, source_type, source_id, points, transaction_type, created_at |
| e_waste_item | item_id, customer_id, category, brand, model, condition_status, image_url, created_at |
| price_appraisal | appraisal_id, item_id, estimated_price, final_price, appraisal_status, appraised_at, admin_note |
| booking_appointment | booking_id, customer_id, item_id, pickup_address, pickup_date, pickup_time, booking_status, created_at |
| collector | collector_id, user_id, vehicle_no, availability_status, assigned_area |
| pickup_task | pickup_task_id, booking_id, collector_id, task_status, started_at, completed_at, proof_image_url |
| marketplace_product | product_id, item_id, refurbishment_id, product_name, price, product_status, stock_quantity, listed_at |
| orders | order_id, customer_id, total_amount, order_status, created_at |
| order_item | order_item_id, order_id, product_id, quantity, price, subtotal |
| payment | payment_id, order_id, payment_method, amount, payment_status, paid_at, transaction_ref |
| bin_location | location_id, location_name, address, latitude, longitude, operating_status |
| smart_bin | bin_id, location_id, bin_code, fill_level, status, last_updated |
| qr_code_session | qr_session_id, customer_id, bin_id, session_status, expired_at, created_at |
| disposal_record | disposal_id, customer_id, bin_id, qr_session_id, item_type, disposal_status, disposed_at |
| ai_recognition | recognition_id, disposal_id, detected_item, confidence_score, recognition_status, review_note, recognized_at |
| admin | admin_id, user_id, admin_role, permission_level, status |
| refurbishment_record | refurbishment_id, item_id, admin_id, condition_before, condition_after, repair_note, refurbishment_cost, refurbishment_status |
| customer | customer_id, user_id, default_address, preferred_contact, customer_status, created_at |

## Current Supabase mapping

The existing `public.profiles` table represents the dictionary's `user` entity:

| Dictionary `user` | Supabase location |
| --- | --- |
| user_id | `profiles.id` and `auth.users.id` (UUID) |
| full_name | `profiles.display_name` |
| email | `auth.users.email`, mirrored to `profiles.email` |
| password_hash | Supabase Auth-managed `auth.users.encrypted_password`; never exposed to the mobile app or `public` schema |
| phone_no | `profiles.phone` |
| address | `profiles.address` |
| user_type | `profiles.role` |
| status | `profiles.status` |
| created_at | `profiles.created_at` |

`public.customer` implements all six dictionary customer attributes. Its
`customer_id` and `user_id` use UUIDs to match Supabase Auth. The new
`pickup_lat` and `pickup_lng` attributes store the selected pickup point;
they are not in the Project 1 dictionary. The existing `profiles.reward_points`
is another implementation field outside the `user` dictionary. Address text
is saved to both dictionary attributes in a single database function, while
the selected coordinates belong to the customer record.

The profile photo feature adds `profiles.avatar_path` to `user`. It contains
the private Supabase Storage object path, not image bytes or a public URL.
All nine original `user` attributes remain in place. A short-lived signed
URL is derived when the app displays the photo.

### Collector work photos

`collector_work_photos_20261130.sql` extends the Section 4.2.2 Collector entity with a private, optional one-to-one record in `private.collector_work_photo`. Existing Collector and Pickup_Task attributes are retained. Work photos are immutable PNG files (up to 2 MiB) in the private `collector-work-photos` Storage bucket.

| Attribute | Type | Meaning |
|---|---|---|
| collector_id | uuid, PK/FK | References `collector.collector_id`. |
| approved_path | text, nullable, unique | Work photo approved for active customer pickups. |
| pending_path | text, nullable, unique | New submission visible to the owner and administrators during review. |
| submitted_at | timestamptz | Time of the most recent submission. |
| last_decision | text, nullable | Most recent decision, `approved` or `rejected`. |
| reviewed_at | timestamptz, nullable | Time of the most recent administrative decision. |
| reviewed_by | uuid, nullable FK | Administrator's `profiles.id` for that decision. |

The customer identity query joins the current pickup assignment to the approved photo, collector name and vehicle. A replacement awaiting review preserves the previously approved photo. The app downloads protected images with the current session.

`supabase/schema.sql` predates the Project 1 dictionary and is not a complete
implementation of these 20 entities. Reconcile each later module against this
contract before expanding that schema or its Flutter models.

## Appraisal implementation

`appraisal_setup.sql` implements all eight `e_waste_item` and all seven
`price_appraisal` attributes from Project 1 section 4.2.2, using the exact
dictionary names. `e_waste_item.customer_id` points to `customer.customer_id`,
not directly to `auth.users.id`. `price_appraisal.final_price` and `admin_note`
remain nullable until an administrator inspects the device. The customer-facing
estimate is `estimated_price`; `marketplace_product.price` is a separate,
later resale decision and is not calculated by this module.

Added `e_waste_item` attributes (not in Project 1): `capacity` and
`reference_id`. Added `price_appraisal` attributes: `grade`, `reference_price`,
`rule_version`, `condition_answers` and `calculation_breakdown`. No original
attribute is removed. Two new reference entities are
`appraisal_price_reference` (model/capacity trade-in reference catalog) and
`appraisal_rule_set` (versioned A-D factors). These additions should be added
to the FYP2 data dictionary and the ERD/class diagram when those documents are
updated.

`e_waste_item.image_url` stores an optional object path within the private
`ecocycle-appraisals` Storage bucket. It is not a permanent or public URL.
`condition_answers` records the customer's declared appearance, battery,
power, main-function and activation-lock answers. `calculation_breakdown`
records the source reference, reference month, condition factor, currency and
rule method so old quotes remain auditable if the catalog later changes.

Appraisal V2 adds no table columns. Its `condition_answers` JSON also keeps
the separate screen condition, body condition, biometric/camera checks,
activation-lock answer and selected serious issues. The prior normalized
cosmetic, battery, power and main-function answers remain present for pricing
compatibility. `calculation_breakdown.method` identifies `rule_based_v2`.

The quote correction in `appraisal_quote_fix.sql` adds no table columns and
retains all Project 1 attributes. Repairable faults use the existing D-grade
factor and are recorded as `estimated`; `calculation_breakdown.method` is
`rule_based_v3` and `repairable_fault_discount` marks the conservative quote.
Account locks, no power, swollen batteries, liquid damage and rooted software
remain `manual_review` without a numeric amount. Existing safe V2 review
records are updated by the migration; V1 records lacking detailed answers are
not changed.

`appraisal_all_estimates.sql` supersedes the V3 manual-review exception for
new guided quotes and reprices saved, unconfirmed V2 quotes, including previous
`manual_review` rows. It adds no attributes to `e_waste_item` or
`price_appraisal`, so all Project 1 section 4.2.2 attributes remain intact.
The new reference entity `appraisal_condition_rule` has `rule_version`,
`condition_key`, `answer_key` and `factor`; it belongs in the FYP2 data
dictionary and ERD. `price_appraisal.rule_version = 2` identifies this rule
table. `calculation_breakdown` stores the individual factors, total factor,
floor and method `condition_factors_v2`. `final_price` remains independent and
nullable until physical inspection; `marketplace_product.price` remains a
separate resale decision.

`appraisal_preview.sql` adds only an authenticated, read-only pricing RPC.
It introduces no table or column. A quote preview stays in app memory; the
existing `e_waste_item` and `price_appraisal` attributes are written only when
the customer continues to pickup details. Recent estimates and Activity
continue to read saved rows only.

## Booking and appointment implementation

`booking_setup.sql` implements all eight Project 1 `booking_appointment`
attributes with the same names and adds no columns. `customer_id` references
`customer.customer_id`, and `item_id` references the already appraised
`e_waste_item.item_id`. The selected `pickup_time` is one of four preferred
two-hour slots. `booking_status` starts as `pending`; the selected slot is not
confirmed until an administrator changes the status. An item can have only
one non-cancelled, non-rejected booking. Customers can read only their own
appointments and can cancel or reschedule a pending or confirmed booking
through authenticated RPCs. The app does not write booking rows directly.

`estimated_price` is still read from `price_appraisal`; the provisional quote
is not copied into `booking_appointment`. `final_price` remains a separate
inspection result. The previous prototype `bookings` table is not used by the
customer booking flow. `home_collection_setup.sql` adds staff dispatch and
pickup-task progress. `live_tracking_setup.sql` adds a nullable pickup-point
snapshot to the booking. Activity can then open a genuine Collector GPS map
for an assigned pickup; no simulated coordinates are used.

## Home collection implementation

`home_collection_setup.sql` creates `admin` (five attributes), `collector`
(five attributes) and `pickup_task` (seven attributes) with the exact Project
1 section 4.2.2 names. It adds **no columns** to these entities or to
`booking_appointment`. Their UUID relationships follow the ERD: Admin and
Collector each reference `profiles.id`; Pickup_Task references one Booking
and one Collector. Staff rows are created after a trusted role promotion.

The Collector controls `vehicle_no`, `assigned_area` and
`availability_status` through a guarded RPC; the Admin can assign only an
available Collector with vehicle and area set. `task_status` progresses from
assigned to en_route, arrived and completed in order. `started_at` and
`completed_at` are server timestamps. `proof_image_url` is a private Storage
object path, not a public URL; a completed task requires a proof photo. The
separate `price_appraisal.final_price` is set by an Admin after pickup. No
new data-dictionary attributes were required for this phase. A private
`ecocycle-pickup-proofs` Storage bucket is new infrastructure, not an entity
attribute. GPS coordinates and a location history table are **not** part of
this phase; realtime status should not be described as location tracking.

## Live tracking additions to the FYP2 dictionary

`live_tracking_setup.sql` leaves the original eight `booking_appointment`
attributes, seven `pickup_task` attributes and all other Project 1 fields
unchanged. Add these two optional fields to the FYP2 Booking_Appointment
dictionary and ERD:

| Added attribute | Type | Meaning |
| --- | --- | --- |
| `pickup_lat` | `double precision`, nullable | Latitude selected for this specific appointment. |
| `pickup_lng` | `double precision`, nullable | Longitude selected for this specific appointment. |

Add `Pickup_Tracking` as a new implementation entity linked one-to-one to
`Pickup_Task` and `Booking_Appointment`:

| Attribute | Type | Meaning |
| --- | --- | --- |
| `pickup_task_id` | UUID, PK/FK | Assigned pickup task. |
| `booking_id` | UUID, unique FK | Appointment being tracked. |
| `latitude` | `double precision`, nullable | Latest Collector GPS latitude. |
| `longitude` | `double precision`, nullable | Latest Collector GPS longitude. |
| `accuracy_m` | `double precision`, nullable | Device-reported accuracy in metres. |
| `sampled_at` | `timestamptz`, nullable | Time the device measured the point. |
| `updated_at` | `timestamptz` | Time Supabase accepted the latest point. |
| `sharing_active` | `boolean` | Whether a current point is shared. |

The table stores only the latest position, not a location history. The
original `customer.pickup_lat`/`pickup_lng` remain the default-address point;
the booking fields preserve the point chosen for that particular appointment.
On pause or completion, GPS coordinates are cleared. The FYP2 class diagram
should likewise add a `PickupTracking` class and associate it with one
`PickupTask` and one `BookingAppointment`.

## On-site collection additions to the FYP2 dictionary

`onsite_collection_setup.sql` retains every Project 1 section 4.2.2 field.
The seven original `pickup_task` attributes, eight `booking_appointment`
attributes and existing `price_appraisal` attributes remain present. The
booking and task status domains gain `awaiting_customer`; task status also
gains `cancelled`. The existing `pickup_task.proof_image_url` records the
inspection photo path before the customer decides. The existing
`price_appraisal.final_price` is written only if the customer accepts the
inspected offer; marketplace resale price remains independent.

Add `Pickup_Inspection` (one per `Pickup_Task` and `Booking_Appointment`):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `pickup_task_id` | UUID, PK/FK | Task inspected at the customer's location. |
| `booking_id` | UUID, unique FK | Appointment linked to the inspection. |
| `condition_answers` | JSONB | Same eight structured check categories used by AI appraisal: unlock, screen, body, battery, biometric, core functions, cameras and issues. |
| `battery_health_pct` | smallint, nullable | Measured battery-health percentage, if available. |
| `inspection_report` | text | Collector's written findings and offer rationale. |
| `proposed_price` | numeric(10,2) | RM buyback offer after physical inspection. |
| `proof_image_url` | text | Private Storage object path for the device photo. |
| `offer_status` | text | `pending_customer`, `accepted` or `declined`. |
| `decline_reason` | text, nullable | Customer's reason for declining. |
| `inspected_at` | timestamptz | Server time the report was submitted. |
| `responded_at` | timestamptz, nullable | Server time of the customer's decision. |

Add `Collection_Feedback` (at most one per `Booking_Appointment`):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `booking_id` | UUID, PK/FK | Visited appointment being rated. |
| `process_rating` | smallint | Customer's collection-process score, 1-5. |
| `collector_rating` | smallint | Customer's Collector score, 1-5. |
| `comment` | text, nullable | Optional customer feedback, at most 1000 characters. |
| `created_at` | timestamptz | Server time the feedback was submitted. |

Where the feedback is read back (no attribute is added, renamed or removed):
the two ratings appear in the customer's collection review, on the Collector's
task card and in the Admin booking detail ("Customer ratings"), and feed the
average ratings in Reports. `comment` appears in the customer's own review and
in the Admin booking detail ("Customer comment"), read from
`collection_feedback` under its existing admin read policy; it is not shown to
the Collector. Purpose: service-quality follow-up by the administrator.

The class diagram should add `PickupInspection` and `CollectionFeedback`
with one-to-one links to their booking/task, plus `submitInspection()`,
`respondToOffer()` and `rateVisit()` operations. The map route is computed
from a live Collector GPS point and the booked pickup point; road geometry
and ETA are **not** stored as new database attributes. Collector in-app
navigation also computes visual maneuver steps and route progress transiently;
no extra dictionary fields or SQL migration are required. Customer map pin
selection still cannot independently verify a typed street address: the
pin is a confirmed coordinate, not a proof of residence.

## Pre-inspection visit exception additions to the FYP2 dictionary

`pickup_exception_setup.sql` retains every Project 1 section 4.2.2
attribute. Add `exception_review` to Booking_Appointment and Pickup_Task
status domains. Add `pickup_task.arrived_at` (`timestamptz`, nullable), the
server time of marked arrival, and
`booking_appointment.rescheduled_from_booking_id` (UUID, nullable self-FK),
the old visit when a closed exception is rebooked. These are additions, not
replacements of the original fields.

Add `Pickup_Exception` (at most one per Booking_Appointment and Pickup_Task):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `exception_id` | UUID, PK | Exception record identifier. |
| `booking_id` | UUID, unique FK | Original appointment. |
| `pickup_task_id` | UUID, unique FK | Assigned collection task. |
| `reported_by` | UUID, FK | Profile that submitted the report or cancellation. |
| `reason_code` | text | Refusal, no answer, unreachable address, or customer cancellation. |
| `collector_note`, `customer_note` | text, nullable | Separate written accounts. |
| `reported_at` | timestamptz | Server report time. |
| `gps_lat`, `gps_lng`, `gps_accuracy_m`, `gps_sampled_at` | double precision / timestamptz, nullable | Fresh Collector GPS evidence for Collector reports. |
| `distance_to_pickup_m` | double precision, nullable | Server-computed distance to the booked pin. |
| `case_status` | text | Awaiting Customer, disputed, or closed. |
| `customer_response`, `customer_responded_at` | text / timestamptz, nullable | Customer decision and server time. |
| `resolution`, `admin_note`, `resolved_by`, `resolved_at` | text / UUID / timestamptz, nullable | Final finding, rationale, Admin profile and time. |
| `rebooked_booking_id` | UUID, unique FK, nullable | New appointment following closure. |

Add `Pickup_Contact_Attempt` (many per Pickup_Task):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `attempt_id` | UUID, PK | Contact log identifier. |
| `pickup_task_id` | UUID, FK | Arrived task. |
| `actor_user_id` | UUID, FK | Collector profile that logged the attempt. |
| `method` | text | Manually logged call, message or doorbell. |
| `attempted_at` | timestamptz | Server log time; not proof of actual delivery. |

The FYP2 ERD and class diagram should show Booking_Appointment 1-to-0..1
Pickup_Exception, Pickup_Task 1-to-0..1 Pickup_Exception, and Pickup_Task
1-to-many Pickup_Contact_Attempt. Customer and Admin actions are guarded
RPC operations; they do not require extra Project 1 entity attributes.

## Marketplace additions to the FYP2 dictionary

`marketplace_setup.sql` implements every Project 1 attribute of
`refurbishment_record`, `marketplace_product`, `orders`, `order_item` and
`payment` in the tables of the same names. The previously generated
`marketplace_demo_data.dart` is no longer used by the running app. These are
the *additional* attributes, not replacements for the Project 1 fields:

| Entity | Added attributes | Purpose |
| --- | --- | --- |
| `refurbishment_record` | `created_at` | Server time of the refurbishing record. |
| `marketplace_product` | `category`, `brand`, `model`, `capacity`, `grade`, `battery_health_pct`, `diagnostics`, `warranty_months`, `image_path`, `created_at`, `updated_at`, `reservation_checkout_id` | Inspected product detail, actual public listing photo path, and a one-unit reservation. |
| `orders` | `delivery_address`, `checkout_id`, `shipped_at`, `completed_at` | Fulfilment destination, unique checkout link and status timestamps. |

Add `Marketplace_Checkout` (`checkout_id` PK, `customer_id` FK,
`total_amount`, `delivery_address`, `checkout_status`, `stripe_session_id`,
`created_at`, `expires_at`) and `Marketplace_Checkout_Item` (`checkout_id`
and `product_id` composite PK/FK, `quantity`, `price`) to the FYP2 ERD/class
diagram. Both are temporary prepayment reservation records; they are not paid
orders. A Stripe-signed successful Checkout event, or an authenticated
server-side Stripe session verification after the customer returns, atomically
creates the
Project 1 `orders`, `order_item` and `payment` records and changes product
stock to sold. One `marketplace_product` represents one refurbished physical
device, so `stock_quantity` is 1 until sold and 0 afterward. Repeated
webhooks return the same `order_id` without duplicate rows.

Where each `refurbishment_record` attribute is read back
(`refurbishment_visibility_20261206.sql`; no attribute is added, renamed or
removed):

| Attribute | Shown or used in | Why it is recorded |
| --- | --- | --- |
| `condition_before` | Admin Marketplace, "Ready to refurbish" row and the listing form | The collector's inspection report, so the admin knows the starting state. |
| `condition_after`, `repair_note` | Customer product page ("Condition after refurbishment", "Repair work"); Admin listing form on relist and, read only, in "Edit listing"; resale margin CSV | Tells the buyer what was done to a second-hand device. |
| `refurbishment_cost` | Admin Marketplace listing row (buyback, refurbishment, margin) and, read only, in "Edit listing"; Reports "Resale margin"; resale margin CSV and PDF. Admin only, never sent to a customer. | Margin = sale price - buyback price - refurbishment cost. |
| `refurbishment_status`, `admin_id`, `item_id` | Listing and relist rules in `admin_publish_marketplace_product` | Links the record to the device and the admin who listed it. |

The buyback price in the margin is the accepted `pickup_inspection.proposed_price`
of the device's collection. A listing with no collection behind it (demo seed)
has none and counts as RM 0.00, which the report states.

`marketplace_product.price` is set by Admin after refurbishment and is not
copied from the earlier buyback `price_appraisal.final_price`. Product photos
are uploaded by Admin to the public `ecocycle-marketplace` bucket; this is
separate from the private pickup inspection proof. `payment.transaction_ref`
stores the Stripe PaymentIntent or Checkout Session ID, not a card number or
secret. `payment.payment_method = stripe_checkout` identifies the payment
channel without falsely claiming every eligible card, FPX or GrabPay payment
was a card. No new Project 1 payment attribute is needed. Update the FYP2
report/diagrams with the added fields and two checkout
entities; Project 1 diagrams are historical and remain unchanged.
## Reverse geocoding (FYP2 operations)

`reverse_geocode_cache` stores rounded coordinates, an optional suggested
address and its refresh time. The private throttle table stores the next
permitted upstream request time. Neither table replaces the Project 1
User/Customer address or saved pickup latitude/longitude fields.

QA05 switches the server-side lookup provider to Geoapify using the
`GEOAPIFY_API_KEY` Edge Function secret. No schema or Project 1 section 4.2.2
attribute changes are required. Suggested addresses are cached for 30 days;
empty results for 5 minutes; service errors are not cached. The exact selected
pin remains the saved pickup location even when the provider returns the
nearest mapped address. API keys are never stored in public tables.

## Precise tracking additions to the FYP2 dictionary

`precise_tracking_setup.sql` keeps every Project 1 section 4.2.2 attribute.
It restores the Table 4.9 attribute `marketplace_product.listed_at`
(`timestamptz`, not null, default `now()`), which earlier migrations had
omitted; existing rows are backfilled from `created_at`.

Add `Pickup_Tracking_Point` (many per Pickup_Task) to the FYP2 ERD:

| Attribute | Type | Meaning |
| --- | --- | --- |
| `point_id` | bigint identity, PK | Sample identifier. |
| `pickup_task_id` | UUID, FK | Task being tracked. |
| `booking_id` | UUID, FK | Appointment being tracked. |
| `latitude`, `longitude` | double precision | Collector GPS position. |
| `accuracy_m` | double precision | Device-reported accuracy in metres. |
| `sampled_at` | timestamptz | Time the device measured the point; unique per task. |
| `received_at` | timestamptz | Time Supabase stored the sample. |

Added `pickup_task` attributes (nullable):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `arrival_method` | text | `gps` (server-verified) or `demo` (demo switch). |
| `arrival_distance_m` | double precision | Server-computed distance to the booked pin at arrival. |
| `arrival_accuracy_m` | double precision | GPS accuracy of the arrival reading. |

Added `pickup_exception` attribute (nullable):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `report_method` | text | `gps` (server-checked) or `demo` for a Collector report; null for customer cancellations. |

`private.app_setting` is configuration, not a business entity.


## Service flow additions to the FYP2 dictionary

`service_flow_setup.sql` keeps every Project 1 section 4.2.2 attribute and
renames none. It adds no column to `booking_appointment`, `pickup_task`,
`price_appraisal`, `orders` or `payment`. Quote validity (7 days) is derived
from the existing `price_appraisal.appraised_at`; slot capacity is derived
from `collector` records. Project 1 tables 4.1-4.20 have no notification,
payout, handover or consent entity, so each table below is new.

Added `user` attributes (Supabase `profiles`):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `privacy_notice_version` | text, nullable | Version of the privacy notice the person agreed to. |
| `privacy_accepted_at` | timestamptz, nullable | Server time of that agreement. |

Add `Notification` (many per User):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `notification_id` | UUID, PK | Notification identifier. |
| `recipient_id` | UUID, FK to `profiles.id` | Person who receives it. |
| `subsystem` | text | `home_collection`, `smart_bin` or `general`. |
| `category` | text | `collection`, `market`, `reward` or `announcement` (filter chips). |
| `event_key` | text | Event that created it, e.g. `collector_assigned`. |
| `title`, `body` | text | Message shown in the notification center. |
| `related_type`, `related_id` | text / UUID, nullable | Booking, order or notice it refers to. |
| `announcement_id` | UUID, FK, nullable | Admin notice that created it (deleted with the notice). |
| `dedupe_key` | text, nullable | Prevents duplicate reminders per recipient. |
| `created_at` | timestamptz | Server creation time. |
| `read_at` | timestamptz, nullable | When the recipient read it. |

Add `Announcement` (an admin notice, one to many Notification):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `announcement_id` | UUID, PK | Notice identifier. |
| `subsystem` | text | Subsystem the notice is about. |
| `audience` | text | `everyone`, `customers`, `collectors` or `active_pickups`. |
| `title`, `body` | text | Notice content. |
| `recipient_count` | integer | Number of people it was delivered to. |
| `created_by` | UUID, FK to `profiles.id` | Admin who sent it. |
| `created_at` | timestamptz | Server send time. |

Add `Notification_Setting` (configuration):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `event_key` | text, PK | Automatic event. |
| `category`, `audience`, `label` | text | Filter category, recipient role and admin label. |
| `enabled` | boolean | Whether the event creates notifications. |
| `updated_at`, `updated_by` | timestamptz / UUID | Last change and admin. |

Add `Data_Wipe_Consent` (Project 1 Figure 4.8; zero or one per Booking):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `booking_id` | UUID, PK/FK | Appointment the consent belongs to. |
| `data_removal_confirmed` | boolean | Customer will remove photos, contacts, apps and accounts. |
| `factory_reset_allowed` | boolean | Customer allows EcoCycle to factory-reset the device. |
| `certificate_requested` | boolean | Customer asked for a wipe certificate. |
| `consented_at` | timestamptz | Server time of consent (kept when a visit is rebooked). |
| `certified_at`, `certified_by` | timestamptz / UUID, nullable | When and by which admin the certificate was issued. |

Add `Buyback_Payout` (zero or one per Booking; separate from the Project 1
marketplace `payment`, which records customers paying EcoCycle):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `payout_id` | UUID, PK | Payout identifier. |
| `booking_id` | UUID, unique FK | Collected appointment. |
| `customer_id` | UUID, FK | Customer being paid. |
| `payout_method` | text | `cash`, `duitnow` or `bank_transfer`. |
| `account_name`, `account_ref`, `bank_name` | text, nullable | Transfer details (admin and owner only). |
| `amount` | numeric(10,2), nullable | Accepted final price, set on acceptance. |
| `payout_status` | text | `awaiting_offer`, `pending`, `paid` or `cancelled`. |
| `payout_ref`, `paid_by`, `paid_at` | text / UUID / timestamptz, nullable | Cash receipt or transfer reference, payer and time. |
| `created_at`, `updated_at` | timestamptz | Server times. |

Add `Pickup_Handover` (Project 1 Figure 4.12; zero or one per Pickup_Task):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `pickup_task_id` | UUID, PK/FK | Task being handed over. |
| `booking_id` | UUID, unique FK | Appointment. |
| `handover_code` | text | 6-digit code readable only by the customer. |
| `code_issued_at` | timestamptz | When the current code was issued. |
| `failed_attempts` | smallint | Wrong codes entered (locked at 5). |
| `device_serial` | text, nullable | Serial number or IMEI recorded by the collector. |
| `verified_at`, `verified_by`, `verify_method` | timestamptz / UUID / text, nullable | Successful check (`code`, or `demo` with the demo switch). |

`pickup_inspection.condition_answers` (JSONB) also gains the key
`data_removal` (`customer_removed` or `reset_at_facility`); no column is added.
The FYP2 ERD should link User 1-to-many Notification, Announcement 1-to-many
Notification, and Booking_Appointment 1-to-0..1 Data_Wipe_Consent and
Buyback_Payout, and Pickup_Task 1-to-0..1 Pickup_Handover.

## Admin operations additions to the FYP2 dictionary

`admin_operations_setup.sql` keeps every Project 1 section 4.2.2 attribute and
renames none. Pricing edits change values in the existing appraisal tables;
reports and the security overview are computed and store nothing.

Added `user` attribute (Supabase `profiles`):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `deleted_at` | timestamptz, nullable | When the customer deleted their own account. Personal attributes are then cleared; `user_id`, `user_type`, `status` (`inactive`) and `created_at` remain for linked records. In Supabase Auth the email is replaced with a placeholder, phone, metadata and `password_hash` (`encrypted_password`) are cleared, and the login is banned. |

Added `orders` attributes and status value:

| Attribute | Type | Meaning |
| --- | --- | --- |
| `courier_name` | text, nullable | Courier that carries the shipment. |
| `tracking_no` | text, nullable | Courier tracking number (stored upper-case). |
| `order_status` value `refunded` | text | Order fully refunded after an approved cancellation or return. |

`payment.payment_status` already allowed `refunded`; it is now set by the
refund flow. `marketplace_product.product_status` `archived` is used for a
refunded device until an administrator explicitly relists the eligible inventory.
Returns require recorded receipt and a passed inspection before relisting.

Add `Return_Request` (Project 1 Figure 4.27; per Order at most one
cancellation and one return, so a declined cancellation still allows a return):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `return_id` | UUID, PK | Request identifier. |
| `order_id` | UUID, FK to `orders` (unique with `request_type`) | Order the request is for. |
| `customer_id` | UUID, FK to `customer` | Customer who asked. |
| `request_type` | text | `cancel` (before shipping) or `return` (within 7 days of delivery). |
| `reason_code` | text | `changed_mind`, `not_as_described`, `defective`, `damaged_in_delivery` or `other`. |
| `details` | text | Customer's description (10-1000 characters). |
| `status` | text | `requested`, `approved`, `rejected` or `refunded`. |
| `admin_note` | text, nullable | Reason given when declining, or a note on approval. |
| `decided_by`, `decided_at` | UUID / timestamptz, nullable | Admin decision. |
| `refund_amount`, `refund_ref`, `refunded_at` | numeric / text / timestamptz, nullable | Full refund amount, Stripe refund reference and time. |
| `requested_at` | timestamptz | Server time of the request. |

Add `Audit_Log` (system record; many per User as actor):

| Attribute | Type | Meaning |
| --- | --- | --- |
| `audit_id` | bigint, PK | Entry identifier. |
| `actor_id` | UUID, FK to `profiles.id`, nullable | Person who acted (null for system actions). |
| `actor_role` | text | Role at the time, or `system`. |
| `action` | text | Event, e.g. `user.role_changed`, `order.shipped`, `pricing.factor_changed`. |
| `target_type`, `target_id` | text | What changed (user, booking, order, product, setting, pricing rule, ...). |
| `summary` | text | Readable description shown to admins. |
| `details` | JSONB | Before and after values. |
| `created_at` | timestamptz | Server time. |

Storage: private bucket `ecocycle-documents` holds generated PDF receipts and
CSV exports under each person's own folder. The sign-in idle window (30 days, admins 7) is
stored on the device only and adds no database attribute.

The FYP2 ERD should link Orders 1-to-0..2 Return_Request, Customer 1-to-many
Return_Request, and User 1-to-many Audit_Log (as actor).

## Teammate feedback implementation — 2 November 2026

All original section 4.2.2 attributes remain. In particular,
`marketplace_product.stock_quantity` remains in the database and admin inventory;
only the customer product-detail Stock row is hidden. There is no shop/drop-off
entity. The subsequently approved collector timetable is documented separately
below under Collector timetable.

`admin.admin_role` and `admin.permission_level` add the value `owner`. The verified
account `ecocycle081@gmail.com` is appointed through the trusted SQL migration.
`profiles.role` remains `admin`; owner is not a fourth login role. Only the owner
can promote/demote or activate/deactivate other administrators. Owner and
self-management protection remain server-enforced.

Add these nullable attributes to `Data_Wipe_Consent`:

| Attribute | Type / relation | Purpose |
| --- | --- | --- |
| wipe_started_at | timestamptz | Actual facility erasure start time. |
| wipe_started_by | UUID FK profiles.id | Administrator starting erasure. |
| wipe_completed_at | timestamptz | Confirmed completion before certification. |
| wipe_note | text | Erasure progress/completion note. |

The existing `certificate_requested`, `certified_at` and `certified_by` remain.
Waiting/in-progress/issued are derived from timestamps; booking confirmation
does not imply a device was erased. Certificate email attachments are generated
from certified records, without a new public file URL or certificate table.

Add `Notification_Email_Delivery`:

| Attribute | Type / constraint | Purpose |
| --- | --- | --- |
| delivery_id | UUID PK | Email delivery identifier. |
| notification_id | UUID UNIQUE FK notification.notification_id | One delivery record per app notification. |
| recipient_id | UUID FK profiles.id | Recipient account. |
| recipient_email | text NOT NULL | Verified address used for delivery. |
| delivery_status | text NOT NULL | pending, sending, sent, failed, delivery_unknown, skipped. |
| attempt_count | integer NOT NULL, 0–5 | Attempts since creation/manual retry. |
| next_attempt_at | timestamptz NOT NULL | Earliest automatic retry time. |
| claimed_at | timestamptz nullable | Worker claim time. |
| claim_token | UUID nullable | Exclusive attempt identifier. |
| sent_at | timestamptz nullable | SMTP acceptance confirmation time. |
| provider_message_id | text nullable | Mail message identifier. |
| last_error | text nullable | Sanitized failure/uncertainty information. |
| created_at | timestamptz NOT NULL | Queue creation time. |
| updated_at | timestamptz NOT NULL | Last state change. |

ERD: Notification 1-to-0..1 Notification_Email_Delivery; User 1-to-many
Notification_Email_Delivery. SMTP credentials belong in Edge Function Secrets,
not this table. The scheduled-worker credential belongs in Secrets and Vault.
`sent` confirms SMTP acceptance; mailbox arrival/read status is not inferred.

Marketplace additions:

| Entity | New attribute | Type / purpose |
| --- | --- | --- |
| Order_Item | inventory_released_at | nullable timestamptz; release a refunded sale's inventory claim while retaining order history. |
| Order_Item | product_snapshot | nullable JSONB; product name/grade/capacity/warranty at purchase, so later relisting does not rewrite old receipts. |
| Marketplace_Product | return_state | text NOT NULL default none; none, awaiting_receipt, awaiting_inspection, passed, failed. |
| Return_Request | initiated_by | nullable UUID FK profiles.id; administrator starting a cancellation. |
| Return_Request | received_at | nullable timestamptz; physical return receipt. |
| Return_Request | received_by | nullable UUID FK profiles.id; receiving administrator. |
| Return_Request | inspected_at | nullable timestamptz; returned-device inspection time. |
| Return_Request | inspected_by | nullable UUID FK profiles.id; inspecting administrator. |
| Return_Request | inspection_note | nullable text; inspection findings. |
| Return_Request | inspection_passed | nullable boolean; resale eligibility. |
| Return_Request | refund_state | text NOT NULL default none; none, processing, pending, requires_action, succeeded, failed, canceled, error. |
| Return_Request | stripe_refund_id | nullable unique text; verified Stripe refund identifier. |
| Return_Request | stripe_payment_intent | nullable text; original Stripe payment being refunded. |
| Return_Request | refund_started_at | nullable timestamptz; refund request start time. |
| Return_Request | refund_error | nullable text; refund processing/reconciliation error. |

Order_Item retains its PK, order_id, product_id, quantity, price and subtotal.
The old lifetime UNIQUE(product_id) is replaced by a partial unique index for
unreleased inventory only. One device can therefore have several historical
order lines, but only one active sale. Refunds never delete previous order or
payment records. Return_Request.status keeps the existing four values;
asynchronous Stripe progress belongs in the new refund_state attribute.

Cart selection, refresh indicators, password visibility, six-digit OTP and RM
padding add no Data Dictionary attributes. Bank payout details remain the
existing account-number fields; card PAN/CVC are collected only by Stripe.

## Collector timetable — 2 November 2026

Add `Collector_Schedule` (implementation: `public.collector_schedule`). All
original section 4.2.2 fields remain; no original Collector field is replaced.

| Attribute | Type / constraint | Purpose |
| --- | --- | --- |
| schedule_id | UUID PK | Working-slot identifier. |
| collector_id | UUID NOT NULL FK collector.collector_id | Scheduled collector. |
| work_date | DATE NOT NULL | Service date in Asia/Kuala_Lumpur. |
| time_slot | VARCHAR(20) NOT NULL | 09:00-11:00, 11:00-13:00, 14:00-16:00, or 16:00-18:00. |
| schedule_status | VARCHAR(20) NOT NULL | working or off. Absence means not scheduled. |
| note | TEXT nullable, max 500 characters | Scheduling note. |
| created_by | UUID nullable FK profiles.id | Creating administrator; null for migration backfill. |
| updated_by | UUID nullable FK profiles.id | Most recent editing administrator. |
| created_at | TIMESTAMPTZ NOT NULL | Server creation time. |
| updated_at | TIMESTAMPTZ NOT NULL | Server update time. |

UNIQUE(collector_id, work_date, time_slot). Collector 1-to-many Collector_Schedule.
Add `Pickup_Task.schedule_id`: nullable UUID FK Collector_Schedule.schedule_id.
Null permits cancelled legacy tasks; every new assignment must link to a working
schedule. One slot can have historical cancelled tasks, but at most one valid
pickup at a time, enforced by the assignment transaction. Reassignment changes
the collector/schedule link and retains the booking/task history and audit log.

`Collector.availability_status` remains immediate readiness. Future assignments
use the working schedule; today's assignments and journey start also require
Available. `assigned_area` remains the collector's service-area description; this
update does not introduce geographic service polygons or an automatic area-match
algorithm. Each two-hour slot includes travel and inspection time.

Admin edits dates today through +30 days; Collector reads only own schedule.
Customers receive aggregate slot capacity only. The existing Notification and
Audit_Log tables record schedule changes; `collector_schedule` is an additional
notification event, not an added notification column. Slot edits do not move or
cancel customer bookings automatically. Reducing promised capacity is refused.

Migration: `collector_timetable_20261102.sql` after the teammate-feedback patches.
Existing assigned tasks are linked on migration; future working hours are not
invented. Admin must explicitly publish future working slots before new bookings.

## Device appearance preference — 2 November 2026

Light / Dark / System is a device-local UI preference stored with
SharedPreferences under `ecocycle.appearance.v1` (string: `light`, `dark`, or
`system`; default `system`). The setting applies to all roles on that device
and survives application restarts. No Supabase table, profile attribute, SQL
migration or report section 4.2.2 entity change is required. All existing
business attributes remain unchanged. Preference synchronisation across
different devices is not part of this change.

## Marketplace relisting (2026-11-05)

`marketplace_relist_20261105.sql` adds no table or column. The editor loads the
existing `marketplace_product` and `refurbishment_record` values, including the
stored photo path. Eligible archived inventory reuses the same product and
refurbishment IDs after refund/receipt/inspection checks; historical orders and
`order_item.product_snapshot` remain unchanged. Relisting updates the existing
`listed_at` timestamp and records `marketplace.relisted` in the existing audit log.
All Project 1 section 4.2.2 attributes are retained.

## Customer order photos and profile shortcuts (2026-11-05)

No table, column, policy or migration is added. Order queries also read the
existing linked `marketplace_product.image_path` and `category`, including
products purchased by the current customer under the existing order-owner RLS
policy. Dart `MarketplaceOrderItem.imagePath` and `category` project those fields;
`imageUrl` is derived from the public `ecocycle-marketplace` bucket and
`imageAsset` resolves the existing bundled demo photo by product ID.
Historical name, grade, capacity and warranty still use `product_snapshot`.
Older snapshots contain no photo, so the displayed photo follows the current
linked listing; displaying a photo does not freeze or rewrite the snapshot.
The profile shortcut reads the existing `profiles.reward_points` compatibility
value. The Smart Bin profile opens the existing shared reward wallet; the Home
Collection profile keeps its current placeholder until that subsystem integrates
the shared module. The shortcut adds no balance writes or new reward schema.

## Mobile appraisal image consistency (2026-11-06)

`appraisal_image_check.sql` adds `Appraisal_Image_Check` (implementation:
`public.appraisal_image_check`). All original section 4.2.2 attributes and
existing implementation attributes remain unchanged, including every
`e_waste_item` and `price_appraisal` field. This is separate from the original
Smart Bin `ai_recognition` entity; none of its attributes are replaced.

ERD/class diagram: Price_Appraisal 1-to-0..1 Appraisal_Image_Check. Each check
belongs to exactly one appraisal; `UNIQUE(appraisal_id)` prevents duplicates.
Deleting an appraisal cascades to its check. No historical rows are backfilled.

| Attribute | Type / constraint | Purpose |
| --- | --- | --- |
| `check_id` | UUID PK, NOT NULL, default `gen_random_uuid()` | Server-generated evidence identifier. |
| `appraisal_id` | UUID NOT NULL UNIQUE FK `price_appraisal.appraisal_id`, ON DELETE CASCADE | Appraisal returned by the original save RPC. |
| `photo_path` | text NOT NULL | Private `ecocycle-appraisals` object path taken only from `p_image_path`; original RPC validates the caller's path and Storage object. |
| `prediction` | text NOT NULL | Client-reported `cracked`, `scratches`, `no_obvious_crack` or `inconclusive`; not server-verified inference. |
| `confidence` | double precision, nullable, 0-1 inclusive | Client-reported model confidence; omitted or JSON-null input becomes SQL NULL. |
| `model_version` | text NOT NULL, 1-100 characters, not blank after trimming spaces | Client-reported on-device model version; not verified or allowlisted by the server. |
| `image_sha256` | text NOT NULL, exactly 64 ASCII hex characters (either case) | Client-claimed SHA-256 of the actual uploaded JPEG bytes, not the original/pre-conversion image or path. Server checks format only, not the bytes or model execution. |
| `declared_screen_condition` | text NOT NULL | Initial customer answer before the image advisory: `flawless`, `minor_scratches`, `heavy_scratches`, `cracked` or `not_working`. |
| `confirmed_screen_condition` | text NOT NULL, same five screen values | Final customer answer; wrapper requires exact equality with `p_screen_condition`, which the existing RPC uses for pricing. |
| `consistency_status` | text NOT NULL | Client-reported `consistent`, `possible_mismatch`, `inconclusive` or `not_applicable`; advisory, not a server finding. |
| `user_decision` | text NOT NULL | Client-reported `acknowledged`, `kept_answer`, `changed_answer` or `not_needed`. |
| `reason` | text NOT NULL, 0-500 characters | Client-reported advisory explanation; an empty string is allowed. |
| `created_at` | timestamptz NOT NULL, default `now()` | Server transaction time of persistence. |

New RPC (returns the existing appraisal UUID, not `check_id`):

```sql
public.create_customer_appraisal_with_image_check(
  p_reference_id integer,
  p_unlocked boolean,
  p_screen_condition text,
  p_body_condition text,
  p_battery text,
  p_biometric_ok boolean,
  p_core_functions_ok boolean,
  p_cameras_ok boolean,
  p_issues text[],
  p_image_path text default null,
  p_image_check jsonb default null
) returns uuid
```

The first ten arguments, their order/types and photo default match the latest
`public.create_customer_appraisal_v2` in `appraisal_all_estimates.sql`, with
`appraisal_answers_fix.sql` retaining the individual answers in its private
implementation. The new wrapper passes all ten unchanged to that public RPC,
then validates/inserts the evidence in the same transaction. Any evidence
failure rolls back both the item and appraisal. The original RPC remains
unchanged; catalog, pricing, customer status and Storage checks stay there.
The wrapper also explicitly checks the authenticated active customer through
`auth.uid()` and `current_app_role()` before calling it, including when evidence
is null. Its public entry point is SECURITY INVOKER, with a guarded private
SECURITY DEFINER implementation and exact 11-argument authenticated grants.

`p_image_check` is SQL NULL or an object whose `jsonb::text` representation is
at most 4096 bytes. It accepts only the nine client fields above (`prediction`
through `reason`); all except `confidence` are required JSON strings. No JSON
`photo_path`, ID or timestamp can override server values. JSON null (as the
whole payload), missing required fields, wrong types, unknown keys, invalid
enums/ranges/lengths or a different confirmed answer reject the entire save.
A non-null object requires an uploaded photo; SQL NULL still creates a normal
appraisal with or without a photo and adds no evidence row.

Integration contract: preview and on-device inference remain transient. Invoke
this save RPC only when the customer taps **Continue**; the SQL endpoint cannot
attest a UI tap. There is no separate evidence-create/update RPC. The server
does not infer consistency, verify the hash/model or price from the prediction,
confidence, status or reason. A changed customer answer is priced solely through
the existing `p_screen_condition` path. For a scratches prediction, both save functions validate the confirmed grade against the declared grade using the same mapping.

RLS permits SELECT only for the active customer owner, active admins and the
active Collector assigned through Appraisal -> Item -> Booking -> Pickup_Task
-> Collector, matching the existing staff-job relationship (including assigned
historical tasks). A private permission helper resolves that relationship without
granting collectors general access to appraisal/customer tables. Public/anon
have no access; authenticated clients have no direct INSERT/UPDATE/DELETE grants
or policies. Original customer Storage policies are unchanged; the additional
staff photo-read policy is described below.

### Staff evidence viewer

The same migration adds read-only
`public.staff_appraisal_evidence(p_item_id uuid) returns jsonb`. Its guarded
SECURITY DEFINER join admits only an active admin or active Collector assigned
to a booking for that item, using the same historical-task scope as staff jobs.
Customer/anonymous callers and unassigned/inactive staff cannot use this RPC.
The latest appraisal is selected by `appraised_at DESC, appraisal_id DESC`.
The response contains `item_id`, nullable `appraisal_id`, nullable `photo_path`,
nullable `declared_screen_condition`, nullable `confirmed_screen_condition`,
and nullable `image_check` (all 13 stored check attributes). These are projections
of existing data, not new attributes. An admin requesting a missing item receives
SQL NULL. Legacy items can return their existing `e_waste_item.image_url` and
saved screen answer without a check; the initial answer/model result are not
invented. If a check exists, its bound `photo_path` takes precedence.

The additive `Staff read linked appraisal photos` SELECT policy on
`storage.objects` allows active admins and assigned active Collectors to read
linked item/check photos in the private `ecocycle-appraisals` bucket. All original
customer upload/read/delete policies, including their original admin allowance,
are preserved. No staff upload/update/delete policy is added. The service creates
a 60-second signed URL using the authenticated Storage API; reassignment or
deactivation prevents new staff authorizations, while an already minted URL can
remain usable until it expires.

`AppraisalEvidenceButton(itemId: ...)` reads only after tapping, from the admin
job card, Collector job card or on-site inspection page. Its separate service
does not change collection models/stores or perform inference. Missing checks,
legacy answers, missing photos and read errors have distinct display states.
Displayed results are labelled client-reported/advisory, and model confidence is
explicitly not measured accuracy. This viewer adds no persistence attributes.

## PDF document assets (2026-11-17)

`pdf_document_assets_20261117.sql` adds the public Storage bucket
`ecocycle-document-assets` for OFL document fonts and their licenses only.
The bucket permits `font/ttf` and `text/plain`, up to 12 MiB per object.
No authenticated customer/staff upload or modification policy is added.
Existing public business entities and attributes are unchanged. PDF layouts
use existing payout receipt snapshots, order/payment fields, wipe timestamps,
device details and handover serials; no new personal information is stored.

`notification-email` reads versioned font paths from this project's Storage,
verifies the SHA-256 manifest and caches bytes for the worker lifetime. Flutter
bundles the same fonts for offline document generation. Generated receipts,
bank information, customer details and certificates must never be uploaded to
this public assets bucket. Existing document/proof buckets remain private.

### Marketplace fulfilment and recipient snapshots (24 November 2026)

The Project I Order and Payment identifiers and original attributes are retained. Apply `marketplace_logistics_20261124.sql` after `payment_review_20261124.sql`. No historical contact information or delivery evidence is inferred.

| Entity | Additional attribute | Type | Meaning |
|---|---|---|---|
| marketplace_checkout, orders | recipient_name | text, nullable for legacy records | Recipient confirmed at checkout, 2–100 characters. Copied into the paid order on insertion. |
| marketplace_checkout, orders | recipient_phone | text, nullable for legacy records | Delivery contact number, 8–15 digits with optional leading plus. |
| marketplace_checkout, orders | delivery_postcode | text, nullable for legacy records | Five-digit Malaysian postcode, preserving any leading zero. |
| orders | delivery_basis | text, nullable | Delivery evidence source, `courier` or `customer`. |
| orders | delivery_recorded_at | timestamptz, nullable | Server timestamp when the administrator recorded delivery. |
| orders | delivery_recorded_by | uuid, nullable | Administrator's authenticated user ID at confirmation. |

Existing `orders.completed_at` stores the actual delivery time for newly confirmed deliveries. Return and reward windows use that time. The existing audit log records previous and corrected tracking details, the reason, duplicate-reference acknowledgements and confirmation evidence. Corrections reuse the order shipment notification preference.

### Marketplace return parcel (24 November 2026)

The existing Return_Request ID, order and customer relationship, decision, physical receipt, inspection and refund fields from the return contract are retained. The following nullable attributes on `public.return_request` describe the return journey; outbound shipping remains on `orders`.

| Additional attribute | Type | Meaning |
|---|---|---|
| return_address | text | Admin-provided recipient and mailing address for this approved physical return. |
| ship_by | timestamptz | Posting deadline, seven days from issue or renewal of instructions. Independent of the original delivery-to-request window. |
| return_courier | text | Courier recorded by the customer for the return parcel. |
| return_tracking_no | text | Normalized return waybill. Editable by its owner until receipt; changes are audited. |
| return_sent_at | timestamptz | Server time of the first customer shipment submission. |
| shipping_proof_path | text | Optional private JPEG/PNG postage receipt in `ecocycle-return-proofs`, up to 5 MB. |

`admin_note` may include packing instructions. The existing `received_at`, `inspected_at`, `inspection_passed`, `refund_started_at` and `refunded_at` record later stages. Return shipment does not mark the item physically received. Outbound progress and return history use recorded timestamps. Legacy rows have no inferred return address or posting date.

### Marketplace listing gallery (24 November 2026)

| Entity | Attribute | Type | Meaning |
| --- | --- | --- | --- |
| marketplace_product | extra_image_paths | text[], nullable | Ordered additional photos, up to five per device. The existing image_path remains the cover used in catalogues, carts and order snapshots. Uploaded photos use paths in ecocycle-marketplace. The seeded iPhone can also use two bundled reference photos. NULL uses the listing default and an empty array explicitly clears all additional photos. |

The gallery-aware admin publish and edit functions save changes with the listing in one transaction and check for concurrent photo edits. Demo camera and titanium design images are credited to [Apple Newsroom](https://www.apple.com/newsroom/2023/09/apple-unveils-iphone-15-pro-and-iphone-15-pro-max/).

## Measured battery health in home collection

For iPhone and iPad estimates, `price_appraisal.condition_answers.battery_health_pct`
is an optional integer from 0 to 100. The measured-battery RPC stores the percentage
and computes the existing `battery` pricing category atomically (90–100 healthy,
80–89 reduced, 0–79 weak). Unavailable readings and Android estimates use the
declared category alone. The collector's independent reading uses the existing
`pickup_inspection.battery_health_pct` column. Existing records require no backfill.
Install `appraisal_battery_health_20261124.sql` after the image-check migration.

### Marketplace customer receipt and return withdrawal (25 November 2026)

| Entity | Attribute | Type | Meaning |
| --- | --- | --- | --- |
| Orders | customer_received_at | timestamptz, nullable | First acknowledgement by the purchasing customer after recorded delivery. The existing completed_at continues to determine the return deadline. |
| Return_Request | withdrawn_at | timestamptz, nullable | Time the owner withdrew a physical return while it was awaiting review. The status is withdrawn. |

The original request, details and ID remain available for audit. A customer may submit a fresh return within the original seven-day window after withdrawing. One non-withdrawn request of each type is allowed per order. Acknowledgement and withdrawal do not issue refunds, spend a voucher or award points. Both RPCs require an active customer and check order ownership.

### Customer may keep a declared cracked screen (5 December 2026)

`appraisal_keep_cracked_20261205.sql` changes one validation rule in the
customer appraisal save function. When the photo check reports `scratches` and
the customer declared `cracked`, `appraisal_image_check.confirmed_screen_condition`
may now stay `cracked` with the existing `user_decision` value `kept_answer`.
All other declared grades keep the scratch mapping. No entity, attribute or
allowed value is added, renamed or removed.
