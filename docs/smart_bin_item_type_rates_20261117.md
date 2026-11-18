# Smart Bin item rates — published 17 November 2026

The owner delegated choosing the initial amounts, then explicitly instructed
saving/publishing the four stated rates. Configured in linked ecoCycle Supabase:

| Item category | Points per accepted item | Maximum per disposal |
| --- | ---: | ---: |
| `usb_cable` | 10 | 10 |
| `wired_earphones` | 15 | 15 |
| `phone_charger` | 20 | 20 |
| `computer_mouse` | 20 | 20 |

All four are published version 1, effective immediately from installation, with
no end date, zero weight rate and zero campaign bonus. Pending/rejected items
do not earn points. Previously saved disposals are not automatically credited.
The normal wallet can receive credits from future accepted demo results under
the already approved connected-demo workflow. Admin → Rewards shows these rules
and supports copying them to new versions for later policy changes.

`supabase/smart_bin_item_type_rates_20261117.sql` is a data configuration script,
not a schema migration. It calls the existing audited admin create/publication
functions through the maintenance connection, with attribution to the unique
active administrator. It restores its transaction-local auth context afterward.
It creates no functions, columns, devices, approvals, QR/disposal records or
earnings. Existing differing canonical rules or overlapping active rules cause
the whole transaction to abort. Matching published rules are safe to rerun
without duplicate versions or audit entries. No inactive/other-source rules are
removed or modified.

Validation passed **246 disposable local database scenarios**, including nine
new rate-configuration cases: exact amounts, no financial side effects,
idempotency, overlap rollback, conflicting-rule protection, Home Collection
preservation and actual customer demo earning for every configured item type.
Live read-only postchecks confirmed four correct active rules and eight standard
create/publication audit entries. Wallets, ledger/profile points, QR/disposal
history, bins/devices, demo approvals/workspaces, functions and columns match
their pre-publication fingerprints. No live test disposal or points were created.

[Verification evidence](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-item-type-rates-2026-11-17/verification-summary.json).

Applied data-script SHA256:
`43243FC84ECEF45C5ECBCACBA91549FAE10148143E0E58CA2C262A9B41634C7D`.
