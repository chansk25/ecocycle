# Manual item rules and duplicate prevention — 21 November 2026

Status: applied to the existing EcoCycle Supabase project on 21 November 2026
after separate owner approval. Only the approved SQL file was executed.

Later policy update: [inactive creation and supported activation](reward_rule_activation_support_20261121.md)
now creates new rules as Inactive and checks item support on activation. The
automatic-publication behavior below describes the earlier implementation;
normalization, duplicate prevention and preserved history remain in use.

New rule now has an empty Item type text field and Points per accepted item.
The source stays Smart Bin disposal. Publish opens one confirmation and calls
one protected transaction that creates the rule and makes it active immediately.
Success is reported only after that transaction succeeds. Existing rules still
use Edit to change points and Activate/Deactivate to change availability.

Item names are normalized to lowercase keys: spaces, underscores and hyphens
are equivalent, including repeated separators. `USB cable`, `USB-CABLE` and
`usb_cable` identify the same item. A key must start with an English letter and
contain at most 100 letters, digits or underscores. This reuses the existing
`item_category` attribute; no new name field is introduced. Smart Bin item names
remain read-only during Edit so history is not reassigned to another item.

The form rejects duplicates present in its loaded rules. The database checks
the complete latest, non-deleted rule list under the existing rule advisory
lock, so pagination, inactive rules and another administrator cannot bypass
the duplicate restriction. A before-insert guard also protects legacy rule
creation/save APIs. Revisions of the same logical rule remain available for
editing and preserve existing reward references. Deleting a logical rule permits
a replacement under a fresh key. Existing duplicate rows are not automatically
deleted, hidden, repriced or deactivated. An earlier read-only check found one
duplicated item type; the later pre-application check found none. This migration
does not perform duplicate cleanup. Administrators can use the existing actions
to review their rules.

The publishing request carries a UUID generated once per form. Its existing
rule key stores that request identity; no receipt table or column is added.
Repeating the same request returns the saved rule, without creating duplicates
or reactivating it after a later deactivation. Changed requests and deleted
request identities are rejected. Creation, activation and their audit entries
roll back together if publication fails.

## Database scope

Only `supabase/reward_rule_publish_unique_20261121.sql` was applied:

- Adds an admin-only `admin_publish_smart_bin_reward_rule(text,integer,uuid)`.
- Adds two private helpers and one before-insert rule trigger.
- Updates the two protected edit/state functions to accept valid manually named
  Smart Bin categories, retaining all snapshot and authorization checks.
- Preserves all 18 rule attributes and all original dictionary entities.
- Changes no tables, columns, existing records, reward balances or rates during
  installation. No Edge Functions are deployed.

A manually named rule does not train AI or enable a new disposal type. Hardware
verification and the existing demo item allowlist remain unchanged. Recognition
and acceptance must supply the matching normalized category before such a new
rule can award points. Home Collection and Marketplace behavior is unchanged.

The read-only live preflight confirmed the exact expected installed edit/state
bodies, dependencies and unused new object names. The migration itself also
checks these installed function bodies before making transactional changes.

## Deployment verification

Approved SQL SHA-256:
`4EFAD1E463A5CB68BB56805A2ACE260BAFD19635E5E0ADC9F8C71208446BF42F`.
The installed read-only verifier passed all eight checks: exact approved public
function bodies, security-definer/search-path settings, authenticated RPC access,
denied anonymous/service-role access, enabled duplicate insert guard and private
helpers. The SQL also requested the API schema cache reload.

Before/after read-only counts and complete-row fingerprints matched for all
6 rules, 2 wallets, 5 ledger entries, 4 disposals, 4 offers and 2 customer
vouchers. No attempt was created and no points were awarded for verification.
No other migration, Edge Function, commit or push was included.

## Validation

The local PostgreSQL harness passes 341 scenarios, including publication,
normalization, inactive/active duplicates, legacy API bypass, retries, changed
requests, edit/state snapshots, deletion/replacement, invalid inputs, access
controls, zero-point rules and rollback of rule/audit creation on failure.
Existing business-data fingerprints are unchanged during local installation.
PGlite serializes requests; concurrent hosted connections were not exercised.
The shared rule lock serializes all guarded creation paths.

Flutter checks cover blank manual input, automatic source, normalized submission,
duplicate validation, cancellation, server duplicate rejection, protected RPC
parameters, editing and unchanged wallet behavior. Logs are kept in the local
temporary directory, outside the repository.

The full Flutter run covered 948 tests: 943 initially passed; four outdated
Smart Bin heading checks and one new error-message count assertion were then
corrected. All 64 affected Rewards/store/wallet/admin-layout tests passed on
the final rerun. No production behavior was changed to satisfy those assertions.
