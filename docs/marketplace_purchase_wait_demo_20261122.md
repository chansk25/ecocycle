# Marketplace purchase wait demo — 22 November 2026

## Behavior

The customer Order Detail purchase-points card gains **Skip 7 days (demo)**.
It is visible only for an eligible demo buyer with pending positive purchase
points. Complete delivery first; the processing-order button explains this
prerequisite and stays disabled. Refresh purchase points after completing
delivery through the existing order workflow. No laptop date change is needed.

The confirmation explains that this credits the **normal Rewards wallet now**
and closes the return window for that demo order. Confirmation calls the existing
purchase settlement, including the normal ledger, wallet projection, lifetime
level refresh and reward notification triggers. The resulting earned entry is
visible in reward history. Repeating the request uses the original per-order
idempotency key; it cannot earn the same purchase twice. The UI refreshes from
the returned server receipt without changing a local wallet balance.

This demonstrates reward release without waiting on the wall clock. It does not
prove that a scheduled job has waited seven real days. Ordinary purchases still
use server time, delivery completion and the original seven-day boundary. The
normal every-minute monitor remains installed and unchanged.

## Demo gates and consequences

The server requires all of these, regardless of client flags:

- The signed-in, active, eligible customer owns the order.
- The existing global **Demo shortcuts** switch is on.
- The customer already has enabled access in the existing private approved
  demo-account list (`smart_bin_demo_private.access`). This reuses existing
  controls; installation does not approve accounts or enable the switch.
- Every product in the order has a name beginning `[DEMO]`, ignoring leading
  spaces and case. The product label alone does not authorize a release.
- Delivery is completed; the original paid checkout and matching paid payment
  remain valid; pending points are positive; no requested/approved/refunded
  return exists. Cancelled, refunded and zero-point receipts cannot use it.

The schema currently does not persist Stripe's `livemode` flag. This is a
shortcut for explicitly approved demo accounts and demo-labelled orders; it
does **not** claim to verify Stripe sandbox mode. Use the existing sandbox
checkout for demonstrations. The mutation rechecks server-side eligibility,
takes the same advisory/order/receipt locks as normal settlement, and locks the
demo control rows while applying the release.

The normal wallet is genuinely credited. This is not a separate pretend balance.
The existing credited-purchase return guard then rejects future returns for that
order, and Order Detail hides its return action. The confirmation describes this
before any change. No recorded delivery/completion date or original scheduled
`eligible_at` date is backdated. A private marker records when waiting was skipped.
The existing ledger calculation JSON identifies the demo credit and timestamp.
A mandatory `marketplace.purchase_wait_skipped` audit event records actor, order,
points and ledger identity. Wallet or audit failure rolls the marker and credit
back together. A lost response can be refreshed/retried using the same order ID.

## Data dictionary mapping and installation scope

Project 1 section 4.2.2 and `supabase/data_dictionary_contract.md` were checked.
Every original orders/item/payment/wallet/transaction field and all ten existing
private receipt fields remain. The only additional stored attribute, reported
for the owner's approval, is:

| Private receipt attribute | Type | Dart mapping |
|---|---|---|
| `demo_wait_skipped_at` | nullable finite timestamptz, no default | `demoWaitSkippedAt` |

The two computed read flags (`demo_skip_available` / `can_skip_demo_wait`) map
to `demoSkipAvailable` / `canSkipDemoWait`; they add no stored attribute.
Missing legacy flags default false, so an app refreshed before migration will
continue working without a demo button.

Exact approved and applied migration:
`supabase/marketplace_purchase_wait_demo_20261122.sql`.
It adds the one nullable column, creates a private eligibility helper and a
protected public demo action, and replaces the purchase read and settlement
functions. Original function-body hashes are checked before replacement. The
transaction uses finite lock/statement timeouts and requests API schema reload.
It adds no table, scheduler or Edge Function. Installation credits no points and
changes no existing receipt values, order dates, balances, rules, rates, vouchers,
product names, demo settings or approved accounts. The owner gave separate live
SQL approval, and only the exact hash-guarded migration was applied. No live demo
purchase has been released by this work.

## Validation

All 1,032 Flutter tests passed. The 18 new feature tests cover legacy parsing,
hidden/disabled actions, confirmation/cancel, server-authoritative success,
duplicate submission protection, failures and refresh, stale account/order
responses, invalid result identity, return-action hiding, missing RPC handling,
transport parameters and narrow dark layouts with enlarged text.
Flutter analysis reports no issues. The final feature/render recheck also passed.

All 134 local reward database scenarios passed, including 16 demo scenarios:
unchanged installation data, exact function/schema/access verification, owner
authorization, switch/account gates, ordinary seven-day boundaries, valid paid
state, completed delivery, held/rejected returns, cancellations/refunds, zero
points, exact-once wallet/history/audit credit, unchanged recorded dates and
atomic rollback on wallet/audit failure. The isolated PGlite fixture serializes
queries; this is not a separate-connection concurrency test or a live timed credit.

Native light/dark action and confirmation renders are stored outside Git at
`F:/StudioProjects1/EcoCycle_Local_Artifacts/purchase-wait-demo-2026-11-22/`.
The source generator is `tool/qa/marketplace_purchase_wait_demo_preview_test.dart`.
The read-only preflight, installed-definition verification and complete-row
snapshot queries are next to it. The approved live deployment is complete.

All 11 read-only live readiness checks passed. Order `ORD-B380529D` currently has
69 pending points, is still Processing, already uses an approved demo account
with the demo switch on, contains only demo-labelled products, and has no
unresolved return. Delivery must be completed before the shortcut can be used.
No live points, order dates or settings were changed for this check.

Prepared migration SHA256:
`E096B41F7C3DF784668DE6687B07EDA178ABB5396628FF16D8842B3D5595A5AC`.

## Live installation verified

The owner approved the exact file. The linked project ID and SHA256 were checked
again before execution; all 11 fresh readiness checks passed. All 16 post-install
definition, schema, permission and unchanged infrastructure checks passed.

Complete-row fingerprints matched for every existing row in all 16 groups:
benefits (1), checkouts (11), approved demo accounts (1), disposals (7), ledger
(8), offers (4), order items (8), orders (7), payments (7), products (8), receipts
(1), returns (5), rules (10), demo settings (1), customer vouchers (2) and wallets
(2). The receipt comparison retains all original ten fields and excludes only
the approved new nullable timestamp. A separate read-only check confirms zero
non-null demo timestamps and zero demo release audit events.

Order `ORD-B380529D` remains Processing with 69 pending points, no completion or
release date and no reward transaction. The normal scheduler remains active.
No demo action was invoked as part of installation. Restart the app to load the
new UI if needed; complete the order's normal delivery workflow before trying
**Skip 7 days (demo)** and confirming the wallet/return-window consequence.
