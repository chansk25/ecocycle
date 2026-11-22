# Reward level thresholds — 21 November 2026

Status: applied to live Supabase on 21 November 2026 after separate owner
approval. Only the approved threshold migration was executed, with its SHA256
checked before installation.
This supersedes the original Basic 0–499, Silver 500–1,999 and Gold 2,000+
thresholds. The requested levels use lifetime qualifying earned points:

| Level | Qualifying earned points | Default voucher points benefit |
|---|---|---|
| Basic | 0–99 | Standard cost |
| Silver | 100–199 | 5% fewer points |
| Gold | 200 or more | 10% fewer points |

The benefit percentages remain the separate admin-editable Level benefits
policy. This change does not reset them or change the admin editor. Spending
does not lower a level. Opening balances and manual balance adjustments do not
qualify. Reversals of eligible earnings can lower a level under the existing
policy. The explanation, next milestone labels and spending example use the
new thresholds; levels displayed on customer/admin wallets still come from
the authoritative server value.

## Database scope

Only `supabase/reward_tier_thresholds_20261121.sql` is proposed. It changes the
two thresholds in `reward_private.refresh_tier(uuid)`, retains its signature,
eligibility calculation, locking and permissions, and recalculates all existing
wallet tiers in the same transaction. Wallet `updated_at` changes only when
the stored tier changes. Exact old-source guards abort unexpected teammate
edits; short lock/statement timeouts bound installation. The existing ledger
insert trigger continues to call this function for subsequent earning,
redemption and reversal activity.

No table, column, Dart model attribute, rate or API is added or removed.
No points are awarded or deducted. Existing balances, ledger history, rules,
voucher offers, issued vouchers and stored redemption benefit snapshots remain.
New voucher quotes use the recalculated tier; a previously confirmed quote
for another tier is rejected for refresh/reconfirmation before any debit.
The installed level-benefits RPCs and checkout functions are untouched.
No Edge Function is deployed. Earlier applied migration files remain unchanged.

## Data contract

Rechecked Project 1 section 4.2.2 and `data_dictionary_contract.md`. All five
original reward account attributes remain; `tier_level` is recalculated from
the existing ledger while `total_points` remains the spendable balance.
Existing transaction attributes and the derived `lifetime_earned_points`
projection are retained. There are no additional entity attributes to report.

## Verification

The reward database runner includes all prior scenarios plus the new boundary,
existing-wallet recalculation, unchanged business-data snapshot, excluded
adjustments, spending, stale quote, reversal and private-function cases.
Affected Flutter tests cover the displayed ranges, next milestone text,
server Silver with zero available points, Gold, benefits and redemption.
Read-only live preflight checks the original function and the number of wallet
tiers that would change. Live installation and authenticated customer testing
must not be claimed before owner approval and post-install verification.

Results: 66 affected Flutter tests and 97 local database scenarios passed.
Flutter analysis and whitespace checks passed. The read-only live preflight
confirmed the expected old function, the existing benefit policy and two
wallets, with zero currently stored tiers needing a change under this policy.
The approved migration recalculated both wallets atomically. All three live
installed-definition, permission and derived-tier checks passed. Complete-row
fingerprints matched before and after for all eight rules, two wallets, five
ledger entries, four disposals, four offers and two customer vouchers. No
customer test redemption was made. The API schema reload was requested.

Prepared migration SHA256:
`CB642B4DF841D28C0122062BF8B602FC78FB62F7F1C7D024AA7133C383D7E94E`.
