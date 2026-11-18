# Shared Reward foundation — local implementation

**17 November scope revision:** Smart Bin rewards now use item type without
weighing. The [item-type correction](../docs/smart_bin_item_type_rewards_20261117.md)
was applied after separate SQL approval on 17 November 2026. Historical weight
details below remain applicable to shared fields and other reward sources only.

Prepared 5 November 2026 after approval of the Phase 3A design.
**Applied to shared Supabase on 5 November 2026 after separate owner approval.**
See the [deployment record](shared_reward_phase3_deployment_20261105.md) for live
verification and completed native concurrency checks. No Edge Function deployment
was required: the new backend interfaces are PostgreSQL RPCs. The procedure and
original local validation details below are retained as the implementation record.

## Delivered scope

- One authoritative `reward_account` per customer, append-only
  `reward_transaction` ledger and configurable `reward_rule` versions.
- All 5 original account fields and 7 original transaction fields retained.
  The seven approved ledger additions and complete rule entity follow
  [the design](shared_reward_phase3_design.md). No disposal, booking, Marketplace,
  device, payment or redemption entity is changed.
- Private fixed-point calculation/posting and full-reversal routines, available
  only to the database owner. No customer, admin, service-role or ESP endpoint
  can call them. There is **no production earning adapter** in Phase 3.
- Ledger insertion, locked wallet update and `profiles.reward_points` projection
  commit together. Failed validation/projection rolls everything back.
- Global operation-key uniqueness, earned-source uniqueness, one full reversal
  per movement and conflict checks. Reversal does not allow re-earning.
- Zero-wallet provisioning for customer records/role changes; retained wallets
  survive staff-role transitions and account anonymization.
- Customer page replaces the sample name, points, disposal count, transactions
  and voucher with the authenticated wallet/name/tier, paginated history,
  source/type/date filters and transaction details. Redemption is unavailable.
- Admin Rewards opens real wallet/history reads and rule-version management.
  New versions are inactive. Publication checks conflicting periods and writes
  an audit record. No rates or caps are seeded; approve values before publishing.
- Shared loading/dialog styles. Auth changes clear old data and invalidate late
  results. Silent customer reads run every 30 seconds only while the page is
  active and the app resumed. Loaded history pages stay intact; new arrivals
  offer explicit refresh. Existing Smart Bin Realtime remains unchanged.

## Security and compatibility

New tables have RLS enabled and **no direct app table privileges**. Read RPCs
use SECURITY DEFINER with an empty search path and explicit identity/role checks.
This is a stricter implementation of the design's read-only access: customer
responses omit internal actor, reason and calculation evidence. Models retain
those fields as nullable when omitted. Admins receive them only through an
authorized wallet-history RPC. New tables are not published through Realtime;
bounded RPC polling avoids exposing internal evidence through table subscriptions.

History cursors use `(created_at, reward_transaction_id)` descending, 20 visible
rows plus one look-ahead, capped server-side at 50. Filters are server-side.
Admin wallets/rules also use bounded cursor pagination.

The migration patches the installed `prevent_profile_role_escalation()` body
while preserving its owner/admin/profile checks. It refuses an unknown guard
shape. Points change only in the nested ledger → wallet → profile trigger path,
with all other profile fields unchanged (except update time), and exact equality
to the authoritative wallet. Direct edits, client-set `self_delete` GUCs and
shallow wallet updates fail. No trigger is disabled or JWT identity cleared.
Do not reapply old migrations that redefine this guard after this migration.

The private calculation takes trusted source/category/completion-time/weight
inputs; it **does not itself prove activity eligibility**. A future source
adapter must lock its canonical activity and independently verify ownership,
acceptance; Smart Bin no longer requires weight. Other sources may supply
validated weight. Until an adapter is installed, the core is owner-only, used in
isolated tests. A conservative 0–1,000 kg numerical bound is not a substitute for
Phase 5 device-specific plausibility/calibration checks. Calculation uses fixed
numeric arithmetic, `floor` once, a required cap, and no zero-value ledger rows.
Postings use a transaction advisory lock before profile/customer/wallet locks;
rule publication has its own serialized lock and overlap check.

## Deployment requirements — separate approval required

Migration: [shared_reward_phase3_20261105.sql](shared_reward_phase3_20261105.sql).
It is transaction-wrapped and rerunnable, including after a populated ledger.

1. Repeat the read-only audit. The last audit found two nondeleted customer-role
   profiles eligible for zero wallets; counts may change and are not hardcoded.
2. Confirm current guard, grants, mappings and prerequisite migrations match.
3. Run separate-connection PostgreSQL tests in a disposable database for source
   retry races, simultaneous postings/spends and concurrent rule publication.
   PGlite serializes requests and cannot prove these concurrency cases.
4. Review any new nonzero legacy balances. This migration **aborts** on unbacked
   nonzero profile balances, including deleted/staff profiles. It never resets
   or silently imports them. Legitimate nonzero balances require an explicitly
   approved one-time `legacy_opening_balance` import with verified amounts.
5. After live SQL approval, apply only this reviewed migration; check role-specific
   hosted RPC access and `wallet total = SUM(ledger points) = profiles.reward_points`.

During the initial local implementation, no live SQL or deployment was performed.
The subsequent approved migration is recorded above. No physical devices, actual
reward transactions, commit or push were involved in either stage.

## RPC contract

All parameter names use the `p_` prefix in SQL/PostgREST.

| RPC | Caller / purpose |
| --- | --- |
| `get_reward_wallet()` | Active customer; authenticated ownership and safe zero provisioning. |
| `get_reward_history(account_id, before_at, before_id, source, type, from, to, limit)` | Own active customer wallet or active admin; `{rows: [...]}` with look-ahead. Dates inclusive-from/exclusive-to. |
| `admin_reward_accounts(after, limit)` | Active admin; wallet/name/current-profile metadata page. |
| `get_reward_rules(before, before_id, limit)` | Active admin; immutable version page. |
| `admin_create_reward_rule(rule)` | Active admin; server assigns version/actor/time and forces inactive state. |
| `admin_set_reward_rule_active(rule_id, active)` | Active admin; overlap validation and audited publication/deactivation. |

No public earning, redemption, correction or source-acceptance RPC is installed.

## Validation and remaining work

`tool/qa/reward_phase3_test.mjs` covers dictionary fields, preflight/rollback/rerun,
permissions, provisioning, immutable rules, overlap checks, rounding/caps,
retries/reversals, integer limits, atomic projection, owner safeguards, retained
anonymized history, and real Phase 2A fixture QR/pending disposal without points.

Flutter tests cover RPC contracts/auth changes, unavailable versus real zero,
paging/filtering, silent refresh, preserved loaded pages, narrow/dark layouts,
transaction details and admin confirmation. Existing security, Marketplace and
collector scheduling regressions also run against disposable fixtures.

At initial implementation, pending validation included hosted migration/PostgREST, simultaneous PostgreSQL connections,
physical devices, AI recognition or calibrated weight. Automatic earning remains
Phase 6. Teammate source adapters, numeric policies, tier progression, expiry,
manual corrections and redemption fulfilment remain separately agreed work.
Hosted migration and native concurrency checks are now complete; hosted browser/
PostgREST confirmation remains as described in the deployment record.

## Files in this implementation

New application files: `lib/src/models/reward_data.dart`,
`lib/src/services/reward_store.dart`, `lib/src/services/reward_controller.dart`,
`lib/src/screens/customer/rewards_page.dart` and
`lib/src/screens/admin/admin_rewards_page.dart`.
The customer/admin shell files import and route to these pages; the customer
shell's obsolete reward-only prototype widgets were removed. Earlier unrelated
uncommitted UI changes were preserved.

New validation files: `test/reward_controller_test.dart`,
`test/reward_store_test.dart`, `test/rewards_page_test.dart`,
`test/support/reward_fixtures.dart` and `tool/qa/reward_phase3_test.mjs`.

Database/docs: `supabase/shared_reward_phase3_20261105.sql`, this implementation
guide, updated `shared_reward_phase3_design.md`, `data_dictionary_contract.md`
and `README.md`. No dependency changes or Edge Function source changes.

Validation on 5 November 2026: Flutter analysis has no issues; full Flutter suite
381 passed; reward database suite 22 passed; existing security suite 42 passed,
Marketplace suite 9 passed, collector scheduling suite 12 passed. Whitespace
check passed. These are local/fixture results, not hosted or hardware results.
