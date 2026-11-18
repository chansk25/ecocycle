# Shared Reward foundation: design proposal, not implemented

**17 November scope revision:** Smart Bin rewards use the item type's configured
points, without weighing. See the current
[item-type implementation](../docs/smart_bin_item_type_rewards_20261117.md).
Shared weight fields described historically below remain for other modules.

**5 November 2026 update:** Phase 3A read-only audit is complete. The detailed
[Phase 3 approval design](shared_reward_phase3_design.md) and
[audit/requirement review](reward_phase3a_review_20261105.md) supersede the broad
proposal below where they add specificity. No shared reward schema is implemented.

Prepared for owner approval before Phase 3. This document does not authorize SQL,
deployment, commits, or changes to shared reward structures.

## Updated delivery order

1. Phase 1: Smart Bin location/monitoring application integration (completed;
   physical telemetry remains Phase 4).
2. Phase 2: secure QR verification and disposal management; Phase 2A is the local
   backend, followed by the Flutter QR/history interface.
3. Phase 3: shared wallet, configurable rules, immutable transaction ledger and
   history. Initial source adapter is Smart Bin; no production awards yet.
4. Phase 4: ESP32/scanner/actuator and telemetry integration.
5. Phase 5: camera item-type recognition and acceptance/rejection review.
6. Phase 6: connect eligible, verified disposals to automatic reward allocation.
7. Phase 7: administration, notifications, reporting and operational policies.
8. Future: teammate integrates eligible Home Collection/Marketplace activities
   into the same reward engine, wallet and transaction history.

## Proposed shared contract

Preserve all attributes of Project 1 section 4.2.2 `reward_account` and
`reward_transaction` in both reports. Use UUID relationships to `customer`, not
directly to Auth IDs. Proposed additions must be individually approved and added
to the dictionary before implementation.

- Exactly one `reward_account` per customer, enforced by `unique(customer_id)`.
  `total_points` is the authoritative current balance; `tier_level` has shared
  configured thresholds. No subsystem-specific wallets or mutable balance copies.
- One append-only `reward_transaction` ledger for earn/redeem/adjust movements.
  Corrections use attributable compensating entries, never edits/deletes of
  historical transactions. Define signed points consistently and keep balances
  nonnegative, with each mutation locking the wallet and updating ledger/balance
  in the same database transaction.
- Proposed source names: `smart_bin_disposal`, `home_collection`,
  `marketplace_order`; each `source_id` identifies the authoritative activity.
  Add a documented opening-balance source for legacy migration only. Do not use
  client-provided customer/source IDs as proof that an activity belongs to a user.
- Each source has a trusted server adapter that loads its own record, resolves
  ownership, and checks completion/eligibility. Initially only the Smart Bin
  adapter is implemented. Future sources remain disabled until their adapters and
  rules pass tests with the teammate. A generic caller must not be able to claim
  rewards by submitting arbitrary source/amount/verification values.
- A unique earning constraint on `(source_type, source_id)` for `earn` prevents
  a source from earning twice, even across customer wallets or rule changes.
  Aggregate base/weight/campaign components into one earning movement with a
  calculation breakdown. Redemption and compensating entries need their own
  persistent idempotency keys and links to the original transaction.
- Proposed rule storage: a versioned rule entity with source, supported category,
  base points, optional weight-bonus method/units, campaign eligibility/window,
  active flag and effective dates. Save the applied rule/version and calculation
  breakdown with each award. Editing rules must not silently reprice past awards.
- The Smart Bin report Figure 4.45 describes category base points plus optional
  weight and campaign bonuses. Numeric point values, rounding, caps, weight units,
  tier rules and campaign precedence require approval; prototype numbers are not
  automatically production rules. Only measured, validated weight qualifies.
- Customers read their wallet/history; trusted functions alone mutate points.
  Admin adjustments require permission, reason, audit and an idempotency key.
  Rule management is admin-only. Include retry/concurrent award/redemption tests.

## Existing profiles.reward_points: investigation and proposed compatibility

The supplied Database.txt defines a nonnegative integer with default zero.
`auth_service.dart`, `account_store.dart`, `UserProfile` and `UserAccountData` read
it. The current Smart Bin wallet shows prototype constants, not a ledger. Local
SQL protects changes through profile privileges and `prevent_profile_role_escalation`.
No implemented reward-account/transaction schema or award engine was found. These
findings concern local code and the supplied snapshot, not live balances or grants.

Proposed safe migration, subject to approval:

1. Inspect current live balances, profile/customer relationships and all writers
   in an approved read-only audit. Report orphan/multiple customer mappings and
   unexplained balances; never reset balances or assume they are all zero.
2. Within a controlled transaction, create one wallet per eligible existing
   customer. Preserve the verified existing amount as an explicitly labelled
   opening balance, backed by a uniquely keyed migration ledger entry. This is
   historical imported balance, not proof of a verified disposal. A rerun must
   neither add it again nor overwrite subsequent wallet activity.
3. Retain `profiles.reward_points` temporarily as a **server-maintained read
   compatibility projection** of the authoritative wallet, so teammate readers
   continue to work. No independent balance-writing path remains. Any sync must
   update in the same transaction and work with the existing profile protection
   trigger without broadly relaxing that guard. Test customer redemption, admin
   adjustments and server awards under their actual caller identities.
4. Switch owned Flutter readers to the shared wallet store during Phase 3. Agree
   with the teammate before switching their readers or removing the legacy
   column. Reconcile wallet totals to ledger sums and the compatibility projection.
5. Keep the current column and authentication/profile code unchanged in Phase 2A.

## Disposal integration

Phase 2A creates a pending disposal only on an authenticated device deposit event.
QR verification alone creates no disposal and no points. Pending rows use
`item_type=unclassified` and `verified_at=NULL`; no Phase 2A API can accept them.
Future AI/admin validation determines the supported category, evidence quality
and outcome, followed by an eligible award through the shared engine in Phase 6.

Acceptance and reward posting must be reliably coordinated: either finalize the
accepted record and award atomically in one database transaction, or atomically
enqueue a durable award job whose consumer uses the same unique source key.
Never rely on a Flutter callback or a best-effort HTTP call to issue the reward.
Manual-review/rejected/abandoned activities receive no actual points. Approval of
a review must still pass the same eligibility and duplicate checks.

Phase 3 can test the engine with isolated fixture activities while production
award entry points remain disabled. This is a functioning foundation before
hardware integration, not fabricated customer earning history.

## Decisions reserved for approval

Approve the exact new rule/ledger fields, source names, opening-balance procedure,
profile compatibility synchronization, points/rounding/limits and correction
policy before creating reward migrations. Reward redemption/catalogue storage and
Marketplace voucher settlement also need a shared design with the teammate;
do not independently alter checkout totals, payouts, refunds, or reward eligibility
for their subsystem.
