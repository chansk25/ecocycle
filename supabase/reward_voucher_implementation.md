# Voucher redemption — deployed foundation

5 November 2026. The owner authorized continuing with the reviewed shared design.
This implementation starts with Marketplace money-off vouchers. Free delivery is
deferred because the existing checkout currently charges RM0 shipping.

Both migrations were subsequently approved and applied; `marketplace-checkout`
version 9 is active with JWT verification. See the
[deployment record](reward_voucher_deployment_20261105.md) for hosted verification.
No offers were published. The original rollout procedure below is retained for
reference; authenticated browser and Stripe test-mode verification remain pending.

## Delivered behavior

- Reward Wallet → Browse rewards loads the real catalogue, available balance and
  owned vouchers. Selection shows point cost, minimum spend, terms and validity.
  Redemption requires confirmation, sufficient points and a successful server
  response. No sample balance, fake entitlement or artificial earned points.
- An operation key is saved in SharedPreferences before requesting redemption,
  namespaced by authenticated user and offer UUID. Unknown/network/timeout
  outcomes reuse it across retries/restarts. A confirmed response clears it.
- The server resolves the customer, locks the shared wallet/offer, checks dates,
  balance and stock, creates an entitlement and negative ledger movement, updates
  the compatibility profile balance and stock in one transaction. Conflicting
  request-key reuse fails. Published offer terms/benefits are immutable versions.
- Admin Rewards → Voucher catalogue creates inactive versions and explicitly
  publishes/deactivates them. Reference values: RM5/500 points and RM10/950 points.
  No offers are seeded or automatically published. The form proposes 30-day
  validity; the administrator reviews/configures all terms before publication.
- Marketplace order review can select an owned voucher. The server independently
  verifies ownership, expiry, minimum spend and the reviewed payable total before
  payment setup. One voucher per order, no stacking or cash change. Stripe line
  amounts are discounted deterministically; original item prices remain on orders.
- New receipt fields show original subtotal, voucher discount and actual paid
  total. Legacy orders remain readable before the new migration through nullable
  Dart fields/default zero discounts; the order query retains all existing fields.
- Verified payment marks the voucher used atomically with the order. Unpaid
  canonical cancellation/expiry releases it. Verified full refunds restore it
  only within its original expiry; points are not additionally refunded. Paid
  webhook retries and duplicate refunds do not restore it twice.
- Reservation expiry metadata never releases a voucher just because a timer
  elapsed while payment is uncertain. Existing reconciliation remains authority.
- Account changes clear wallet/catalogue/owned lists and invalidate late results;
  the voucher picker also clears an old account's contents.

## Compatibility and security

No existing database business function is replaced. New triggers hook checkout
amount snapshots/status transitions and order snapshots/refund completion.
The existing reservation, payment, stock, refund and tracking functions remain.
`marketplace-checkout/index.ts` has an optional voucher branch; ordinary checkout
does not call the new RPC and sends the same original payment line amounts.
Server-side secret retrieval and authentication remain unchanged.

New voucher tables have RLS enabled, with no direct app/service-role table grants.
Customer/admin reads and writes use explicitly authorized RPCs. Only service role
may call `marketplace_apply_reward_voucher`; the Edge handler supplies the user ID
from verified authentication, never a customer-authored owner ID. Money is stored
as integer cents. Minimum spend must leave at least RM2 payable, matching the
[documented Stripe MYR minimum](https://docs.stripe.com/currencies#minimum-and-maximum-charge-amounts).

Offer creation defaults inactive; caller-supplied version/creator/publication state
cannot override server assignment. Offers are retained, including deactivated
versions backing issued vouchers. Existing entitlements keep their original terms.
Ledger history remains immutable; qualifying tier earnings exclude redemption,
imports and unrelated adjustments. No hardware/source earning adapter is enabled.

## Deployment order — separate approval still required

During initial local implementation nothing was applied or deployed. The later
approved deployment is recorded above. No points, vouchers, offers or payments
were generated in either stage. Credentials were unchanged; no commit or push.

1. Review `reward_tiers_20261105.sql`, then `reward_vouchers_20261105.sql` against
   the deployed foundation and fresh shared schema. They are transaction-wrapped,
   rerunnable and tested together. The voucher migration preserves all original
   attributes and adds only the approved entities/fields in the data contract.
2. With live SQL approval, apply those two files in that order. No `db push` and
   no replay of earlier teammate SQL migrations. No active offer exists yet.
3. With deployment approval, deploy **only the updated `marketplace-checkout`**
   and its shared discount helper. This is a teammate function: review the optional
   change before deployment. No other Edge Function needs deployment.
4. Verify hosted authentication/RPC responses and no-voucher checkout first;
   then use a payment-provider test environment to verify voucher payment, unknown
   outcomes, cancellation and full refund. Do not manufacture customer points.
5. Only after the checkout path is confirmed, create/review/publish real offers
   through Admin Rewards. Suggested reference minimums are RM7 for RM5 off and
   RM12 for RM10 off, leaving RM2 payable; choose any higher approved minimum.
   Stock and validity are administrator-configurable. No expiring-points balance
   or cash-equivalent wallet value is invented.

Until deployment the voucher page displays a missing-backend message. A zero-point
customer cannot redeem a paid-point offer even after the catalogue is published.
The older deployed checkout would reject a discounted reviewed total rather than
charge a full-price order; deploy the optional handler before activating offers.

## Files

- Models: `lib/src/models/reward_voucher_data.dart`; three optional order fields
  in `marketplace_order.dart` (subtotal, discount, redemption reference).
- Services: `reward_voucher_store.dart`, scoped optional checkout argument in
  `marketplace_store.dart`, safe voucher error messages in `reward_store.dart`.
- Customer UI: `redeem_rewards_page.dart`, `voucher_picker_page.dart`, wiring in
  `rewards_page.dart`, selection/discount in `marketplace_page.dart`, receipt and
  order summaries in `order_detail_page.dart`.
- Admin UI: `admin_reward_offers_page.dart`, route in `admin_rewards_page.dart`.
- Backend: local voucher SQL, tier SQL, optional checkout handler change and
  `_shared/reward_discount.ts`. No other Edge Function source was edited.
- Validation: reward database and native concurrency suites; voucher page/store
  fixtures/tests; optional checkout widget test; `reward_checkout_http_test.mjs`.
- Documentation: this guide, reviewed voucher design, dictionary and README.

## Validation limits

Local SQL scenarios cover deduplication, insufficient balance/stock, role isolation,
immutable versions, rollback, expiry/ownership, discounted payment validation,
cancellation and canonical full-refund restoration. Native PostgreSQL uses real
independent sessions for retry, stock and overspending races. The temporary
loopback-only server is stopped after checks. Node tests execute the actual
checkout handler with mocked Supabase/Stripe APIs, including no-voucher payment,
discount allocation and payment uncertainty. They are not deployed Deno tests.

Hosted voucher migrations, actual PostgREST/Deno execution and Stripe test-mode
end-to-end payment/refund remain pending. Physical hardware/AI/weight remain
outside this task. No automatic earning has been activated.

Final local results on 5 November 2026: Flutter analysis clean; full Flutter suite
397 passed; reward/tier/voucher database suite 31 passed; native multi-connection
suite 11 passed; checkout handler/discount tests 6 passed; existing security 42,
Marketplace 9 and collector timetable 12 scenarios passed. Git whitespace check
passed. All tests used fixtures/mocked payment APIs; no live customer was charged.
