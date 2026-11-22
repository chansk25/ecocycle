# Inactive rules and supported activation — 21 November 2026

Status: applied to live Supabase on 21 November 2026 after separate owner
approval. This supersedes automatic publication of newly created rules. Only
the approved new SQL file was executed; the prior migration file is unchanged.

## Admin flow

- New rule retains manual Item type entry, points and duplicate validation.
- Create rule opens one confirmation and saves the new rule as Inactive.
- Both supported and unsupported item types start inactive, including Laptop.
- Edit can change the points of an inactive unsupported rule without activating
  it. Item identity and previous rewards remain unchanged.
- Activate checks the Smart Bin's configured supported-item catalogue on the
  server. Unsupported activation fails with a clear message and leaves the rule
  inactive, without creating a revision or audit entry.
- Existing Activate/Deactivate behavior for supported items remains. Creation
  and activation are separate actions; retrying creation never activates a rule.

The current configured catalogue is USB cable, phone charger, wired earphones
and computer mouse, matching the current accepted item allowlist in the demo
backend. This is the software acceptance catalogue; AI/hardware integration is
still separate work. Creating a rule does not train a model or expand acceptance.
When support is added, update recognition, acceptance and the private support
check together. Future hardware recognition must report the matching item key.

## Applied database scope

Only `supabase/reward_rule_activation_support_20261121.sql` was applied:

- Adds `admin_create_smart_bin_reward_rule(text,integer,uuid)`, preserving the
  existing normalized item keys, duplicate guard and request retry identity.
- Changes the previous Publish RPC into a compatibility wrapper that also
  creates inactive rules. Stale clients cannot create active rules through it.
- Updates the protected state-change RPC to check support before activation.
- Adds a private supported-item helper and activation trigger. The trigger also
  covers legacy activation APIs and direct active inserts/updates.
- Preserves every existing rule attribute, table, column and dictionary entity.
  No record, rate, balance, disposal or voucher is changed during installation.
  No Edge Function is deployed; other reward sources are unaffected.

The migration takes a short table lock, verifies the expected installed function
bodies and stops if an existing unsupported rule is active. It performs no
automatic deactivation or cleanup. The read-only live preflight found no active
unsupported rules, confirmed the expected bodies and unused new object names.
Refresh the running app after installation to use the new Create rule flow.

## Validation

All 73 affected Flutter tests passed, including inactive Laptop creation,
normalization, duplicate rejection, confirmation cancellation, unsupported
activation errors, supported activation, store RPC parameters and voucher/wallet
regressions. Flutter analysis found no issues.

All 354 local PostgreSQL scenarios passed. New scenarios cover inactive creation
for every item category, separate activation, rejected unsupported activation
without mutations, legacy/direct-write bypass prevention, compatibility calls,
retries, inactive edits, active supported edits, catalogue matching, other reward
sources and administrator access. Local installation preserved rule, wallet and
ledger snapshots; installed-body/grant/trigger checks passed locally.
PGlite serializes requests; hosted concurrent connections were not exercised.

Read-only live preflight and installation verification scripts are in
`tool/qa/reward_rule_activation_support_preflight.sql` and
`tool/qa/reward_rule_activation_support_verify.sql`. The existing
`reward_rule_publish_unique_snapshot.sql` can compare business-data fingerprints
before and after the separately approved installation.

## Deployment verification

Approved SQL SHA-256:
`7BBCEB801A8135713F37351EDC71F9FE8D368CDC5A55C048206809135C401611`.
All 11 live read-only checks passed: exact public and private function bodies,
security-definer/search-path settings, protected creation access, private helper
permissions, enabled activation guard and absence of active unsupported rules.
The read-only CLI role cannot invoke private helpers, so the verifier reads
their definitions from metadata and compares active items to the same catalogue;
no helper grants were widened.

Complete-row fingerprints and counts were unchanged for 6 rules, 2 wallets,
5 ledger entries, 4 disposals, 4 voucher offers and 2 customer vouchers. No rule
was created or activated for verification. No other migration, Edge Function,
commit or push was included. The API schema cache reload was requested by SQL.
