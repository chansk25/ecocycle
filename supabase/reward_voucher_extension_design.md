# Reward levels and voucher redemption — approved local design, 5 November 2026

## Implemented UI and approved levels

The wallet now uses a compact Reward History preview (latest three entries),
View all opens a separately filtered/paginated history, and the account banner
shows the actual server `tier_level`. No sample points, disposal counts or
voucher ownership are displayed. Item/bin descriptions are not invented where
the current customer ledger response contains only the source identifier.

The owner approved Basic <500, Silver >=500, Gold >=2,000 lifetime verified earned
points. Spending does not lower the level. Reversals of earned movements reduce
qualifying earnings; imports and unrelated adjustments do not qualify.
`reward_tiers_20261105.sql` implements this locally using existing attributes and
private functions plus a ledger AFTER INSERT trigger. No public tier-setting
RPC or new entity/column is introduced. It was subsequently approved and applied
to shared Supabase. Current zero-point accounts correctly remain Basic.
See [deployment verification](reward_voucher_deployment_20261105.md).

## Voucher scope — local implementation authorized

After reviewing this proposal, the owner instructed continuing. Implementation
starts with marketplace discounts (reference RM5/500 points and RM10/950 points);
free delivery remains deferred because shipping is currently RM0. The
backend/UI is complete; the migrations and checkout update were subsequently
approved and deployed. No offers were published. See `reward_voucher_implementation.md` for validation and
activation steps. Admins explicitly review and publish their catalogue terms.

Marketplace currently reserves a checkout, validates its server-calculated
total, creates a payment-provider session, and verifies the paid amount before
creating an order. A voucher must participate in those existing paths, not only
subtract points in the Reward page. Free delivery additionally requires an
agreed delivery-fee calculation; it is not presently a configurable discount
in the existing checkout contract. The teammate's payment/refund behavior must
be preserved and regression-tested.

## Approved entities implemented locally (not deployed)

All existing Project 1 section 4.2.2 attributes remain. The owner approved local
implementation of these additions. The implementation currently restricts
reward_kind to marketplace_discount and requires discount_cents; free delivery
is reserved for a later design. Minimum spend must leave RM2 payable.

| Entity | Complete proposed attributes |
| --- | --- |
| `reward_offer` | `offer_id` UUID PK; `offer_key` text; `version` positive integer, unique with key; `title` text; `reward_kind` (`marketplace_discount`, future `free_delivery`); `points_cost` positive integer; `discount_cents` integer nullable for delivery; `minimum_spend_cents` nonnegative integer; `validity_days` positive integer; `stock_limit` nullable nonnegative integer; `redeemed_count` integer default 0; `is_active` boolean default false; `available_from`, `available_to` timestamptz; `terms` text; `created_by` UUID profiles FK; `created_at` timestamptz. Published price/benefit/terms immutable; changes create versions. |
| `reward_redemption` | `redemption_id` UUID PK; `reward_account_id` FK; `offer_id` FK; `reward_transaction_id` UNIQUE FK; `idempotency_key` UNIQUE text; `redemption_status` (`issued`, `reserved`, `used`, `expired`, `cancelled`); `issued_at`, `expires_at`, nullable `used_at` timestamptz. Benefit/price remain available through the immutable offer version; entitlement belongs to exactly one wallet. |
| `reward_voucher_reservation` | `reservation_id` UUID PK; `redemption_id` FK; `checkout_id` FK; `reservation_status` (`held`, `used`, `released`); `reserved_at`, `hold_until`, nullable `released_at` timestamptz. Partial uniqueness allows only one held reservation per entitlement and one voucher per live checkout. Preserve historical reservations. |

Proposed added checkout/order attributes:

| Existing entity | Proposed additions |
| --- | --- |
| `marketplace_checkout` | `subtotal_cents` integer; `discount_cents` integer default 0; nullable `voucher_reservation_id` FK. Existing `total_amount` retains the amount payable in RM. |
| `orders` | `subtotal_cents` integer; `discount_cents` integer default 0; nullable `redemption_id` FK. Preserve original paid/order-item amounts and show discount separately on receipt. |

Backfill legacy rows from their existing totals with zero discount, without
changing amounts previously charged. The original fields remain intact.

## Atomic redemption and settlement

1. Authenticated redeem RPC accepts only an offer UUID and persisted operation
   key. The server resolves the active customer and current authoritative wallet.
2. Lock offer and profile/customer/wallet in the agreed consistent order. Validate
   publication dates, stock and available balance; repeated requests return the
   same entitlement only for the same owner/offer/key.
3. In one transaction create the entitlement, post a negative `redeem` ledger
   entry whose `source_type='reward_redemption'` and `source_id=redemption_id`,
   and update stock. Any failure rolls all of it back. A UI callback never changes
   points or claims a voucher was issued before the server commits.
4. At Marketplace checkout, the server verifies owner, validity, minimum spend,
   stock/eligibility and unreserved entitlement. Reserve the voucher with the
   checkout; calculate discount and payment amount on the server. Enforce the
   payment provider's supported minimum payable amount; do not invent a free-order
   path or trust client totals. Prevent simultaneous checkout reuse.
5. Payment completion marks the reservation and voucher used in the same DB
   transaction as the verified order/payment. Duplicate/out-of-order webhooks
   remain idempotent. Session creation errors and expiry release the reservation
   only after canonical payment state is known, never while payment is uncertain.
6. Proposed refund policy: unpaid cancellation releases the entitlement; a
   verified full paid refund reinstates it if its original expiry has not passed.
   Partial refunds do not automatically restore it. No automatic point refund
   as well as a restored voucher. This policy requires owner/teammate approval.

No customer-generated voucher code is authority. Redemption identifiers/codes
must not allow claiming another wallet's entitlement. Customer RLS/RPCs read only
their offers/entitlements; admin management uses role checks and audit logs.
No public arbitrary point-deduction endpoint is introduced.

## Decisions still needed before voucher implementation

- Which reference offers to launch and confirmation of their point costs.
- Minimum eligible order values and voucher validity (suggested 30 days).
- One voucher per order, no stacking (recommended), stock and publication policy.
- Agreement to extend teammate checkout/receipt/cancellation/refund integration.
- Approval of the listed entities/attributes and the refund/restoration policy.
- Separate approval to execute any new live SQL or deploy changed Edge Functions.

Required tests include duplicate redemption/double-clicks, insufficient funds,
concurrent redemption/spending, stock races, cross-account access, expired and
already-used vouchers, concurrent checkout reuse, tampered client totals,
payment mismatch, webhook retries, cancellation/payment races and full-refund
restoration. Re-run shared Marketplace and native database concurrency tests.
