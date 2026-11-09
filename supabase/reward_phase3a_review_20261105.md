# Phase 3A reward audit and approval brief

Reviewed 5 November 2026, Asia/Kuala_Lumpur. Scope: report/code review, hosted
read-only queries, and a proposed design. No wallet schema, application code,
balances, rules, reward transactions, or backend deployments were changed.

The complete proposed contract is in [Shared Reward design](shared_reward_phase3_design.md).

## Verified live findings

Project: linked ecoCycle, `knhzluuoldxpvipzdmdr`. Aggregate-only evidence is in
[audit snapshot](../artifacts/reward_phase3a_audit_20261105.json); the reproducible
[read-only query](../tool/qa/reward_phase3a_audit.sql) contains SELECT statements
only. The query was executed with `db query --remote --read-only`.

| Check | Observed result |
| --- | --- |
| `reward_account`, `reward_transaction` | Neither exists |
| Reward, voucher, redemption or campaign tables in `public`/`private` | None found |
| Profile reward balances | All 6 are zero; no negative/null balances |
| Current customer-role profiles | 3: 2 active and 1 inactive |
| Deleted customer profiles / initial non-deleted wallet candidates | 1 / 2 |
| Customer records | 6; 3 belong to profiles currently in staff roles |
| Duplicate `customer.user_id` groups | 0; a unique constraint also exists |
| Customer records without a profile | 0 |
| Customer-role profiles without a customer record | 0 |
| Nonzero balances without a customer record | 0 |
| Customer status vs profile status for current customers | 2 active/active; 1 inactive/inactive |
| Authenticated direct UPDATE of `profiles.reward_points` | Not granted |
| Anonymous SELECT/INSERT/UPDATE of that column | Not granted |
| Service-role INSERT/UPDATE of that column | Granted; privileged backend remains trusted |
| Database functions referencing reward storage | Existing profile guard only; no award engine found |

The three staff-linked customer records are consistent with retained records
after role changes. They are not proven corrupt and must not be deleted or
rewritten for the reward migration. The existing customer-creation trigger
creates a record on entry to the customer role and retains existing records.

Recommended initial wallet population: the two non-deleted customer-role
profiles. A non-deleted inactive customer would still get a frozen wallet, but
the one currently inactive customer profile is deleted and has zero points;
it is excluded from initial provisioning. Staff-linked records are not
automatically given a new customer wallet. Existing wallets, once created,
survive later role changes or anonymization. At this snapshot that means two
zero-balance wallets and no fabricated earning or zero-value opening
transactions. The migration must repeat all checks under
locks at execution time; today's zero balances are not a future assumption.

## Requirements checked in both reports

Paths reviewed:

- `C:/Users/user/Downloads/FYP/(M)GohJiaZhe_Project I Portfolio.pdf`
- `C:/Users/user/Downloads/Chan Soon Kit_Project1.pdf`

Page numbers below are PDF viewer page numbers; printed page numbers differ.

| Requirement | Smart Bin report | Home Collection report | Design consequence |
| --- | --- | --- | --- |
| Completed disposal, configured rules, update balance, failure leaves balance unchanged | pp.60-61, Table 3.7; p.63 | pp.69-70, Table 3.9; p.79 | Trusted source verification and atomic posting |
| Shared reward wallet/history | p.91, Fig.4.27 | p.123, Fig.4.46 | One wallet and one ledger for both subsystems |
| Redemption and balance validation | p.92, Fig.4.28; p.118, Fig.4.39 | p.166, Fig.4.59 | Redemption remains required; fulfilment must be designed with the teammate |
| Admin rules/history and auditing | p.92, Fig.4.29 | p.124, Fig.4.47 | Permissioned, versioned rule management and immutable transaction history |
| Exact original reward entities | pp.95-96, Tables 4.2-4.3 | pp.129-131, Tables 4.2-4.3 | Retain all 5 account and 7 transaction attributes |
| Category base points, optional weight/campaign bonuses, verified activity | p.125, Fig.4.45 | Shared workflow p.166 | Configurable rule versions; measured/validated weight only; no award from QR scan |
| Reporting across sources | pp.109-110 | p.156 | Preserve source and adjustment/reversal attribution |

The seven rendered UI/algorithm/workflow pages were inspected in the external
[review folder](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-phase3a-review-2026-11-05/).
The diagrams/prototypes are design evidence, not commands to execute. Their sample
balances, cash conversions, voucher prices, and point rates are not approved
production rules. In particular the Smart Bin prototype shows 500 points for an
RM5 voucher, while the teammate's wallet sample displays 1,240 points as RM12.40.
These examples do not establish one consistent conversion policy.

## Existing code and compatibility

- `customer_shell.dart` still contains the illustrative 1,860-point wallet,
  customer name/tier, 12 disposals, sample reward movements and voucher card.
  These are not live balances, actual earnings or a functioning redemption flow.
- `auth_service.dart` and `account_store.dart` select `profiles.reward_points`.
  `UserProfile` and `UserAccountData` parse it. Retaining that column as an
  atomic compatibility projection avoids breaking these readers.
- Existing Auth/session/account identity, active-role helpers, UI cards,
  theme/loading/dialog components, and Supabase integration can be reused.
- No direct Flutter reward write was found. Marketplace Edge Functions and
  payment/return/payout logic must remain unchanged until teammate integration
  is explicitly agreed.
- Customer account deletion currently anonymizes/deactivates profile and
  customer records; it retains transaction relationships. Reward history should
  likewise remain linked without storing customer names/emails in ledger JSON.
- Admin Smart Bins/Rewards/Disposal AI are still placeholders. This audit does
  not implement an administrator module.

## Important compatibility constraint

The live `prevent_profile_role_escalation()` is SECURITY DEFINER and rejects a
customer-context change to reward points. A SECURITY DEFINER award/redemption
function does not clear `auth.uid()`, so simply adding a wallet-to-profile
UPDATE can fail for customer-context operations.

The proposed solution preserves direct-write column restrictions and the role/
status/owner protections. Permit only the nested, database-owned projection
trigger to copy a wallet balance, and verify that it exactly matches that
customer's authoritative wallet. Details and required adversarial tests are in
the design. Do not use a client-settable session flag or disable the guard.

## Proposed approval boundary

Approve the design before preparing the shared reward migration. Recommended
foundation decisions are:

1. One customer wallet, signed append-only movements, immutable versioned rules,
   and separate per-source earning adapters.
2. Preserve and mirror legacy balances; two initial customer wallets based on
   today's audit, with a fresh transactional preflight at migration time.
3. Keep real earning, redemption fulfilment, manual balance adjustments, expiry,
   and future subsystem source adapters disabled until their policies and
   activation are approved. Phase 3 still implements and tests the foundation.
4. Use `basic` as the initial tier; do not invent tier thresholds, numeric point
   rates, voucher conversions or an expiry policy from prototype screenshots.

Separate approval is needed for applying live SQL, deploying backend functions,
or changing checkout/teammate earning eligibility. Approval of this design alone
does not perform those actions.

## Validation performed

- The aggregate audit query ran successfully against the linked project in a
  read-only transaction; the final snapshot includes deleted-profile eligibility.
- Six local validation groups passed: both original entity field sets, aggregate
  findings, SELECT-only audit SQL, document links, and snapshot privacy.
- `git diff --check` passed. Work remains on `master`; earlier uncommitted work
  is preserved. No Flutter source, model or persistence file changed in this task,
  so Flutter analysis/tests were not rerun for this documentation-only phase.
- No reward DDL, DML, deployment, commit or push was performed. Database reads
  and design checks do not prove the proposed migration/engine; those require
  implementation and permission/concurrency/regression tests after approval.
