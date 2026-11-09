# Lifetime earned points and Smart Bin accepted items

The owner approved deployment on 6 November 2026. Only
`reward_lifetime_earned_20261106.sql` was applied to the linked ecoCycle Supabase
project. Live verification passed; balances and reward transactions were unchanged.
See [deployment evidence](reward_lifetime_earned_deployment_20261106.md).

The existing `get_reward_wallet()` JSON response gains `lifetime_earned_points`.
It aggregates every ledger entry for the authenticated customer's wallet using
the approved tier policy: positive `earn` movements plus full reversals of those
earnings. Opening balances, standalone adjustments, redemptions and refunds of
redemptions are excluded. All supported activity sources share this same total.
The balance and aggregate are returned in one SQL statement's MVCC snapshot.
There is no new stored column or second balance, and no earning source is enabled.

The additive response retains every existing wallet attribute and authorization
check. Existing consumers can ignore the extra key. The migration checks the
known function body before replacing it; if a teammate has edited that RPC, it
stops for a manual merge. Reapplying the reviewed migration is supported.
Grants remain authenticated-only; no table policies or other functions change.

Flutter keeps `lifetimeEarnedPoints` nullable to support older backend responses.
Reward Wallet shows **Not available yet** on a backend without this update;
zero is displayed only when the server returns zero. The
value is never summed from paginated history. Home keeps showing available points.

Shared UI guidance lists **USB cables, phone chargers, wired earphones and
computer mice**, from Goh Jia Zhe's Smart Bin Project I report section 2.1.5,
PDF p.22 (printed p.20). Users can open it from Smart Bins or Dispose; bin details
also show the same list. This is common collection-scope information, not per-bin
configuration, tested AI support, device validation or a reward-rate promise.

Validation uses Flutter tests and the isolated in-memory PostgreSQL harness
`tool/qa/reward_phase3_test.mjs`; that harness never connects to hosted Supabase.
After approval, separate CLI checks verified the live RPC under authenticated
customer, missing-identity and anonymous contexts, then rolled back. No browser
customer session was generated for this verification.
