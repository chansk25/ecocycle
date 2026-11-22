# Marketplace purchase points — 22 November 2026

Status: applied to live Supabase on 22 November 2026 after separate owner
approval. Only the approved Marketplace purchase rewards SQL was executed,
with its reviewed SHA256 checked first. The owner chose crediting after the
seven-day return window. One new active purchase rule and the scheduled worker
are installed; existing business records remain unchanged.

## Behavior

Future paid Marketplace orders snapshot the active purchase rule, initially
1 point for each complete RM10 of product spending after voucher discounts.
RM9.99 earns 0, RM10 earns 1, RM19.99 earns 1, and RM800 less a RM5 voucher
earns 79. Delivery or other extra charges do not increase qualifying spend.
Existing orders/payments are not enrolled or rewarded retroactively.

The order starts with pending points. Once delivered, its release time is
delivery plus seven days. Points are credited only after that time, while the
payment and checkout remain paid, the customer is eligible, and there is no
unresolved return/refund. An approved return stays on hold even if the refund
takes longer than seven days. Rejected returns release the hold; cancelled or
refunded orders cancel pending points. The inclusive seven-day boundary still
allows a return. A return insert is serialized against settlement and cannot
arrive behind a credit after its window closed.

Credits enter the existing wallet/immutable ledger as `marketplace_order` with
the order ID and one stable idempotency key. They count toward Basic/Silver/Gold
qualifying earnings and use the existing points-earned notification trigger.
No client can award points or submit its own amount. Repeated payment callbacks,
delivery updates and monitor runs cannot create another receipt or credit.
The normal checkout, Stripe payment, voucher restoration, return and refund
functions are not replaced. No new refund debit is needed in the supported
workflow because refundable purchases cannot release their pending points.

## Testing the seven-day release without waiting

There is currently no customer/admin UI action to fast-forward this return
window. Changing the laptop clock cannot advance the server's time. The normal
site test is to deliver the paid order, check its release date, then inspect its
wallet/history after the return window has passed and the scheduled worker runs.

For an immediate backend check, `tool/qa/reward_phase3_test.mjs` uses a disposable
local database and fixture delivery timestamps. Additional RM698.90 cases verify
that 69 points remain pending one second before and exactly at the inclusive
seven-day boundary, then credit after it. The actual settlement worker runs twice;
the test checks the balance, receipt state and customer history to ensure one
credit only. All 118 reward database scenarios passed on 22 November 2026.
These checks do not time-travel or credit an actual website order and do not
constitute a browser-based end-to-end test of a week-long live process.

A read-only check of ORD-B380529D found it processing with 69 pending points,
no delivery/release time and no unresolved return. The live every-minute job is
active and the three runs observed at 20:51, 20:52 and 20:53 Malaysia time on
22 November succeeded. No actual order, timestamp, wallet or ledger was changed.

## Customer and admin UI

Customer order details show pending, on-hold, earned, cancelled or no-points
states using the server receipt. They show the captured rate and release date,
with refresh/retry and account-change protection. Historical orders without a
receipt show no invented earning. The level explanation mentions both Smart Bin
and Marketplace earning. Pending points are not added to the available wallet.

Admin Rewards retains Voucher catalogue → Level benefits → Customer wallets →
Reward rules. The Marketplace purchases rule appears in Reward rules, with a
shopping icon, points per RM10 and Active/Inactive state. The pencil opens a
simple rate field. Activate/Deactivate lives in the card's three-dot menu,
matching the voucher catalogue; edit status is read-only. Deactivate
stops future purchase enrollment. Pending purchases retain their captured rate
and entitlement, even after rate changes or deactivation. Previously credited
points remain unchanged. The fixed purchase program uses deactivation rather
than a Delete menu; New rule continues to create Smart Bin item rules.

## Proposed SQL scope

Only `supabase/marketplace_purchase_rewards_20261121.sql` is proposed. It:

- Adds one active `reward_rule` (`marketplace_purchase` / `marketplace_order` /
  `purchase`) with 1 base point per RM10 and all existing rule attributes.
  The initial `created_by` records the first active administrator by creation
  order as installation metadata. Future edits use the authenticated admin and
  existing audited/revision-checked rule APIs.
- Adds one private receipt table, five private functions, one protected read RPC
  and three additive triggers on payments, order state and new return requests.
- Adds `ecocycle-marketplace-purchase-points`, an every-minute pg_cron job,
  processing up to 200 eligible receipts per run. Held/inactive purchases are
  skipped. Failed credits roll back individually, remain pending and retry;
  an attempt timestamp rotates failures behind untouched work.
- Checks the expected existing seven-day return function and stops on an
  unexpected definition, existing program/job/object names or absent scheduler.
  Installation changes no existing rows and copies no historical purchases.
  No Edge Function is deployed and no existing function is replaced.

The background job owns issuance; the read RPC has no side effects. Private
table/function access is revoked from API roles. The read RPC permits only the
active buyer or active administrator and never returns another buyer's record.

## Project 1 section 4.2.2 mapping and reported additions

Rechecked the original orders, order_item, payment, reward_account and
reward_transaction attributes against `data_dictionary_contract.md`. Every
original attribute remains. The existing `orders`/item/payment models retain
all attributes; the product-line subtotal, order discount, paid amount,
completion time, customer and order identities remain their existing mappings.
No public table column, password field or original entity is renamed or omitted.

One additional private entity is reported for the owner's approval:

| `reward_private.marketplace_purchase_reward` attribute | Type | `MarketplacePurchasePoints` mapping |
|---|---|---|
| `order_id` | uuid PK, FK orders | `orderId` |
| `rule_id` | uuid required, FK reward_rule | `ruleId` |
| `points` | integer ≥0 | `points` |
| `eligible_spend_cents` | bigint ≥0 | `eligibleSpendCents` |
| `points_per_rm10` | integer ≥0 | `pointsPerRm10` |
| `created_at` | finite timestamptz | `createdAt` |
| `eligible_at` | nullable finite timestamptz | `eligibleAt` |
| `state` | pending / credited / cancelled / no_points | `state` |
| `transaction_id` | nullable uuid, FK reward_transaction | `transactionId` |
| `processed_at` | nullable finite timestamptz | `processedAt` |

`processed_at` records final processing or the latest failed settlement attempt
for retry ordering. The read-only computed `hold_for_return` → `holdForReturn`
flag is not a column. The new Dart projection retains all ten receipt fields.
All 18 existing rule attributes and all original ledger attributes remain.
The existing ledger `calculation_breakdown` JSON snapshots product spend, rate,
seven-day hold and credited points; it adds no ledger column. No weight is used.

## Validation and rollout

Local PostgreSQL scenarios cover installation without backfill, actual payment
completion, exact-once credit, RM10 boundaries, voucher discounts, the inclusive
seven-day boundary, held/rejected returns, canonical verified refunds and voucher
restoration, rate edits/deactivation, wallet failures and permissions. Widget and
transport tests cover all states, refresh/retry, order integration, a simple admin
editor, account changes and narrow dark screens with enlarged text.

Read-only live preflight passed all nine readiness checks. After deployment,
all 15 installed-definition/access/schema/trigger/schedule checks passed. The
initial purchase rule is active at one point per RM10; the receipt table is
empty. The scheduled job is active, its executor can call the private worker,
and its first observed live run succeeded. API schema reload was requested.
No production checkout, payment, customer earning or time bypass was performed
to test installation. Refresh the app to load the new UI.

Final local results: all 995 Flutter tests, 115 reward database scenarios,
Flutter analysis and whitespace checks passed. The read-only post-install
verification script has 15 definition, access, schema, trigger and schedule
checks, also exercised against the local installation. PostgreSQL behavior
scenarios use a serialized PGlite fixture; they verify lock-dependent outcomes
without claiming a separate-connection concurrency run or a live timed credit.

Prepared migration SHA256:
`1C3259B9549A8D39925A22D567FAD6BF47493AB0C8F251502A78B1844A2B97C6`.

All existing complete-row fingerprints matched before/after. The rules group
excludes only the approved new `marketplace_purchase` rule; every old rule stays
included. User changes made before deployment are retained in these baselines.

| Existing data group | Rows | Unchanged MD5 |
|---|---:|---|
| benefits | 1 | `13e953aa6e98d56409c77ef60e2c6d89` |
| checkouts | 9 | `c632c3e7233facb21205d39af5c54e3e` |
| disposals | 7 | `dc5845efebea4ab71aa39ef56a8545d8` |
| ledger | 8 | `880e484e5103a484aa6811a7fc0c1b22` |
| offers | 4 | `7a15139159dae491f10fc747db6df1ef` |
| order_items | 7 | `f3f7d831f45460a025d5fd72bd322d6a` |
| orders | 6 | `5b7d603e20afe64f33fabfebd13c5453` |
| payments | 6 | `a8df4ddd3584fa56384c9b63b980af35` |
| products | 8 | `66043379eefbe4faa3e7ed539e590f6a` |
| returns | 5 | `05e8f76514594971a9f831128c421da8` |
| rules | 9 | `e540a00ffd36f440a48f7103f673da4a` |
| vouchers | 2 | `9bd6a4e27a3f0b9a79f5aa38a5c380d4` |
| wallets | 2 | `e3062180d16fee9a8590714a7c85afb4` |
