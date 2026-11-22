# Reward level benefits — 21 November 2026

Status: applied to live Supabase on 21 November 2026 after separate owner
approval. Only `supabase/reward_tier_benefits_20261121.sql` was applied, with
the approved SHA256 checked before execution. The new settings row starts at
Silver 5% and Gold 10%; no existing business records were changed.

## Customer behavior

Basic uses the standard voucher point cost. The proposed starting rates are
Silver 5% fewer points and Gold 10% fewer points. For a 300-point voucher,
the respective costs are 300, 285 and 270 points. The voucher's RM discount,
minimum order, validity and terms remain the same. Costs round up to whole
points and never fall below one point. For example, Gold pays 271 for a
301-point voucher. A small cost may therefore receive no whole-point reduction.

The existing lifetime qualifying-earned thresholds remain Basic 0–499,
Silver 500–1,999 and Gold 2,000+. Spending does not lower the level; reversed
qualifying earnings can lower it under the existing tier calculation. Disposal
earning rates are unchanged. The customer level explanation shows the current
policy, and voucher cards/confirmation show the server-quoted cost and saving.

## Admin behavior

Rewards displays Voucher catalogue, Level benefits, Customer wallets and Reward
rules in that order. The Level benefits pencil opens Silver and Gold percentage
fields. Each accepts a whole percentage from 0 to 50; Gold must be at least
Silver. Basic stays at 0%. One confirmation is shown before saving. Edits are
admin-only, audited, revision-checked and apply to future redemptions. An older
editor cannot overwrite a newer policy without refreshing. Existing customer
vouchers retain their original values and terms.

## Data contract and reported additions

Project 1 section 4.2.2 reward account/transaction attributes and the approved
shared reward/voucher mappings were rechecked. Every original entity/model
attribute remains, including all 18 current RewardOffer attributes. No original
attribute is renamed or removed. This proposal adds one private singleton
entity with six attributes, reported for the owner's approval:

| Database attribute | Dart mapping | Purpose |
|---|---|---|
| `reward_private.tier_benefit_policy.policy_id` boolean PK | `AdminRewardTierBenefits.policyId` | Always true; one global policy. |
| `silver_percent` smallint | inherited `silverPercent` | Silver percentage, 0–50. |
| `gold_percent` smallint | inherited `goldPercent` | Gold percentage, Silver–50. |
| `revision` bigint | inherited `revision` | Optimistic edit and price confirmation revision, initially 1. |
| `updated_at` timestamptz | `updatedAt` DateTime | Policy creation/latest edit timestamp. |
| `updated_by` nullable uuid | `updatedBy` nullable String | Auth user responsible for an edit; initially null. Audit metadata, without a new FK restricting account deletion. |

The customer `RewardTierBenefits` read projection exposes only the two rates
and revision. Computed `RewardBenefitQuote` exposes `base_points_cost` →
`basePointsCost`, `points_cost` → `pointsCost`, `tier_level` → `tierLevel`,
`discount_percent` → `discountPercent`, and `policy_revision` → `policyRevision`.
These are not new offer columns. `RewardOffer.benefitQuote` is optional;
`toMap()` retains exactly the original offer snapshot attributes. The existing
ledger `calculation_breakdown` JSON stores the quote used for each new debit.
No ledger column, original dictionary entity or password mapping is changed.

## Database and compatibility

The migration creates the private policy table and its one default row, three
protected public settings RPCs, two private helpers and a new quote-checked
redemption RPC. It updates only the existing catalogue and redemption functions;
exact expected source guards prevent overwriting unexpected teammate changes.
It does not alter base offer prices, earning rules, existing ledger records,
balances, entitlements, checkout functions or Edge Functions.

The server derives the customer's tier from their own wallet and computes the
price. Catalogue quotes are checked again under the existing transaction lock
at redemption. A changed cost, tier or policy revision fails without a debit
and asks the customer to refresh and confirm again. Insufficient balance,
stock limits and account eligibility remain enforced. Private table/helper
access is denied to API roles; public functions enforce active admin/customer
roles. Public customer rates never expose the editing admin's identity.

Existing clients can still use the legacy redemption RPC. They consented to
the base price and receive the current server discount, which cannot cost more
than the base price. Both APIs share the original retry key/receipt lookup.
A retry returns the same entitlement even after prices, policy, offer state or
stock have changed, without another debit. Original issued vouchers retain
their original offer versions and cash discount terms.

## Validation

- Local reward database runner: 84 scenarios passed, including existing flows,
  tier boundaries, rounding, exact-balance redemption, policy validation/audit,
  stale/forged quotes, retries, reversal, permissions and Marketplace checkout.
- Final full Flutter suite: all 980 tests passed. The wallet-search test
  explicitly reveals its clear icon after search-result shrinkage changes
  the scroll extent. Flutter analysis reports no issues; whitespace checks pass.
- New widget/transport tests cover server quotes, unchanged model snapshots,
  admin edit/cancel/confirmation, stale revisions, account changes and narrow
  dark-mode layouts with enlarged text.
- Read-only live preflight passed expected dependency, unused-name and tier
  calculator checks. `tool/qa/reward_tier_benefits_verify.sql` is prepared for
  exact installed-definition, privilege and six-attribute checks after approval.

All 13 live installed-definition, security-definer/search-path, permission,
RLS and six-attribute checks passed. API schema reload was requested. Complete-row
before/after fingerprints matched for all existing data:

| Entity | Rows | Unchanged MD5 |
|---|---:|---|
| Rules | 8 | `afca84f5fe334185461342236410a6bb` |
| Wallets | 2 | `27ae953661549796213b7f77e7d3d61e` |
| Ledger | 5 | `0a0bab7efe385a6721818421e21d36c2` |
| Disposals | 4 | `18fd0a181871fcfcdd721bcd3574b808` |
| Offers | 4 | `7a15139159dae491f10fc747db6df1ef` |
| Customer vouchers | 2 | `9bd6a4e27a3f0b9a79f5aa38a5c380d4` |

Refresh the app to load the updated UI and settings. An authenticated live
customer redemption has not been performed: deployment verification does not
create vouchers, award earnings or debit a customer's wallet. Its behavior was
verified in the local database scenarios and client tests.

Prepared migration SHA256:
`B58DC9CF3EC997ACBAE8A9549B8F154A5782A4A5BD3E61E186D900B4AABDE7E2`.
