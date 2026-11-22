# Customer accepted items from active rules — 21 November 2026

Status: applied to the existing EcoCycle Supabase project on 21 November 2026
after separate owner approval. Only the approved accepted-items SQL was executed.

Accepted items is removed from every Smart Bin detail page. The Dispose page
keeps its guidance popup, backed by the global accepted item list shared by all
bins. Different bin locations still have their own operational status and
connection checks; item availability is not configured per bin.

The former popup always displayed four fixed report categories, regardless of
admin rule changes. The replacement reads item keys from
`get_smart_bin_accepted_items()` and displays only supported Smart Bin categories
with an active, non-deleted reward rule effective now. Inactive, deleted, future,
expired, unsupported and other-source rules do not enable an item. Activation
and deactivation are reflected on the next read. The live read-only preflight
found three currently available types, explaining the old four-item discrepancy.

The popup loads on opening, offers Refresh, polls every ten seconds while open
and foregrounded, and refreshes on resume. Loading, empty and failed reads have
explicit states. Failed reads clear stale chips instead of falling back to the
fixed list. Account changes close the popup; request identity and timeout checks
prevent a late response from replacing newer data. The remaining local label/icon
map formats server-returned keys only and does not control accepted membership.

The popup does not create QR sessions, dispose of items or award points. Trusted
acceptance/verification still determines disposal results, and AI/hardware
integration remains separate. Existing backend acceptance requires an active rule
for an accepted demo result; this change adds customer visibility without
modifying that process.

The rule creation confirmation button also changes from Confirm creation to
Create rule. The existing inactive creation policy and confirmation count remain.

## Applied database scope

Only `supabase/smart_bin_customer_accepted_items_20261121.sql` was applied. It adds
one protected, stable, security-definer customer read function with no parameters,
returning only existing `reward_rule.item_category` values. Access requires an
active customer account. Anonymous, service-role and non-customer callers are
denied. It uses the installed private supported-item and active-customer checks;
no helper grants are widened. Admin rule keys, rates and snapshots are not exposed.

Installation changes no records, tables, columns, rates, balances, existing
functions, hardware checks or Edge Functions. Every original dictionary entity
and all existing attributes remain. Bin details never stored a per-bin accepted
item list; removing the informational section omits no entity attribute.

## Verification

All 104 affected Flutter tests, 364 local database scenarios and Flutter analysis
passed. The local installation verifier passed all four definition/access checks.

The read-only live preflight confirmed the expected installed support helper,
active customer eligibility check and unused new RPC name. Local PostgreSQL
checks cover active filtering, deactivation/reactivation, empty results, effective
dates, deletion, source isolation, read-only behavior and denied/inactive users.
The broader harness verifies unchanged rule, wallet and ledger snapshots during
installation. PGlite serializes requests; hosted concurrent connections are not
exercised by this local harness.

Flutter checks cover server-provided chips, polling/manual refresh, empty and
failed reads, retry and late-response handling, account changes, narrow themed
layouts, removal from bin details, parameter-free authenticated RPC calls,
malformed responses, disposal navigation and Create rule confirmation wording.
No preview or screenshot build is generated in the repository.

## Deployment verification

Approved SQL SHA-256:
`86A494C5CB2135F7555794524235B085ADBA905874F6AAF6C4983F77D0F88C59`.
All four live read-only checks passed: exact approved function body,
security-definer/stable/search-path/no-argument settings, authenticated access
and blocked anonymous/service-role execution. The function also retains its
server-side active-customer eligibility check. SQL requested an API schema reload.

Before/after complete-row fingerprints and counts matched for all 8 rules,
2 wallets, 5 ledger entries, 4 disposals, 4 offers and 2 customer vouchers.
No QR session, disposal or reward was created for verification. No other
migration, Edge Function, commit or push was included.
