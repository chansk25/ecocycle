# Voucher catalogue actions — 18 November 2026

Applied to the linked ecoCycle Supabase project on 18 November 2026 after
separate owner approval of the exact SQL file.

The voucher card has a pencil and three-dot menu at the top. Edit loads the
existing offer, with Publish/Deactivate inside the form. Delete is in the menu.
Published edits, publication changes and deletion each use one shared
confirmation with an explicit Confirm action. Success/error popups use the
shared design and successful titles end in an exclamation mark. Status actions
discard unsaved edits only after their confirmation. Account changes close
the editor and invalidate pending saves/confirmations.

The current catalogue displays only the latest nondeleted version per offer
key, filtering before UUID pagination. Edits keep the logical key unchanged
and write a new immutable stored version; old entitlements keep their original
offer, price, discount, terms and expiry. New offers start inactive. Published
edits preserve publication and availability dates. Redeemed count carries to
the new version, so its total stock limit cannot drop below already redeemed
vouchers and an edit cannot replenish used stock. Deleted offers cannot be
republished or replaced under the same key through the legacy APIs.

## Contract and SQL scope

Checked Project 1 section 4.2.2 reward dictionary extraction (archived tables
12–13) against the contract and approved voucher extension. All account,
transaction, redemption, reservation and existing 17 offer attributes remain.
Additional field reported to the owner: nullable `reward_offer.deleted_at`
TIMESTAMPTZ, mapping to `RewardOffer.deletedAt`. Dart serializes all 18 offer
attributes for typed optimistic checks; missing older deletion fields are null.
UI action/discard markers are transient and never persisted.

Only `supabase/reward_offer_admin_actions_20261118.sql` was applied to the live
database. It adds one nullable column/CHECK, three admin RPCs and a private
snapshot helper. Four existing functions are updated: create, publication,
offer immutability guard and catalogue reads. Exact original body hashes are
required before installation to avoid overwriting an unexpected teammate change.
App mutations require an active admin and an exact current snapshot; app roles
cannot call the private helper or write tables directly. Existing publication
and creation endpoints cannot resurrect deleted or superseded offers.

Operations lock reward/redemption (735031) before catalogue (735033), matching
the existing redemption order. Row locks and snapshots reject stale stock or
offer data. PGlite serializes statements; separate-connection concurrency is
not proven by the local checks. Installation marks no offers, creates no
redemptions, changes no balances or point rules, alters no checkout/refund
functions and deploys no Edge Functions.

## Validation

- 63 Flutter/widget/render checks passed, including edit, cancellation,
  status changes, deletion, failure notices, account changes, form validation,
  complete RPC snapshots, Rewards integration and customer voucher regressions.
- Flutter analysis passed with no issues.
- 49 local reward database scenarios passed, including 15 new admin-action
  scenarios, preservation of owned vouchers and balances, carried stock,
  stale/forged snapshots, role grants and filtered pagination. Existing checkout,
  payment and refund cases also passed. An additional end-to-end fixture confirms
  that an owned voucher still applies its original discount at payment and is
  restored on refund after the catalogue offer has been edited and deleted.
- Production widgets rendered in light/dark desktop, mobile and enlarged-text
  layouts, including Edit, status, menu, delete confirmation and success notice.
  Screenshots contain isolated fixtures; no live offer was changed.

[Card preview](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-offer-actions-2026-11-18/voucher-dark.png)
and [delete confirmation](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-offer-actions-2026-11-18/voucher-mobile-delete.png).

## Approved live installation

The linked project (`knhzluuoldxpvipzdmdr`) and approved file SHA256 were checked
before execution. Backend-enforced read-only preflight confirmed the expected
four predecessor function hashes, 17 original offer columns and no deletion
markers. The CLI applied only the approved file in its transaction; no other
migrations or Edge Functions were deployed.

Read-only postchecks confirm all eight function bodies match the approved
source, all grants and search paths match, and the nullable eighteenth attribute
is installed with all original attributes unchanged. Pre/post fingerprints for
offers (excluding the new null metadata), redemptions, reservations, wallets,
ledger, reward rules, orders, checkouts, audits and unrelated functions all match.
No real offer was created, edited, published, deactivated or deleted for testing.
Authenticated browser actions and independent concurrent database connections
were not exercised during installation.

Applied SQL SHA256:
`B67BFF6E2AC2471E8C70B87B6E050AA60232C91A04509AF07880D19DD0C9F595`.

[Deployment verification](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-offer-actions-deployment-2026-11-18/verification-summary.json).
