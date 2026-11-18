# Smart Bin deployment preflight - 10 November 2026

## Result: review ready; no live writes performed

The local link targets the same ecoCycle project as the prior approved reward
deployments: `knhzluuoldxpvipzdmdr`. The installed Supabase CLI 3.0.0 ran the
schema/data checks using **`db query --remote --read-only`**. No migration,
repair, Edge Function deployment, commit or push was executed.

## Live findings

| Check | Result |
| --- | --- |
| Existing bins / locations | 5 / 5 |
| QR sessions / disposals / devices | 0 / 0 / 0 |
| Open QR/deposit operations | 0 |
| Unused / shared / unmatched locations | 0 / 0 / 0 |
| Duplicate normalized addresses / map points | 0 / 0 |
| Custom triggers on affected tables | None |
| Unexpected bin-reference functions/tables | None found |
| Known Phase 2A function bodies | All 11 inventoried bodies match local originals after whitespace normalization |
| Invalid existing permanent codes | One: `\tSB-JHR-001` |

The first bin code contains a real leading TAB character. The exact proposed
correction is **TAB + `SB-JHR-001` -> `SB-JHR-001`**. It changes only that code;
other fields must remain identical. If the clean code is already occupied, the
transaction stops. No general trimming, renumbering or unrelated cleanup occurs.

The correction is now explicitly included in the local migration for owner
approval, before UUID references are mapped to their final readable codes. It
has **not** been applied to Supabase. The rest of the migration still produces
the agreed eight-column, one-code, four-status table and preserves linked data.

All live monitoring readings are old and there are no registered devices.
After deployment, customer availability will remain Unavailable until real
hardware supplies fresh readings and the required admin enable is performed.
No heartbeat, fill update, accepted disposal or reward transaction is fabricated.

## Public-directory recovery material

An initial broader backup request was rejected by automatic approval review
because downloading device/session/disposal contents had not been specifically
authorized. That command did not execute and produced no encrypted backup.

A safer read-only export subsequently saved **only the two public collection-point
tables** plus schema metadata and function fingerprints. Device, QR-session,
disposal and customer records, credential/hash values and raw function bodies
are excluded. The excluded-table counts were verified as zero at capture time.
This is public-directory recovery material, **not a full-project backup**.

External files:

- [Original public directory snapshot](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-deployment-2026-11-10/public-bin-directory-before-migration.json)
- [Schema metadata](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-deployment-2026-11-10/schema-read-only-review.json)
- [Public-data preflight](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-deployment-2026-11-10/public-bin-read-only-review.json)

Snapshot SHA-256:
`4D248FB10C673A177D72FFE57EB655EFE23613C0813D7D3DC0EF5B5D27E3B364`.

The archive was checked against its original temporary copy by SHA-256.
The original source SQL is retained in Git/the workspace; the live function
fingerprints match those originals. Before any later deployment, repeat the
read-only counts and dependency checks. New sensitive records would require
an explicitly approved broader backup and another rehearsal.

## Offline rehearsal

The public export was loaded into disposable local PGlite with the original
column types/defaults/constraints. The current migration was then applied only
to that local fixture. The rehearsal passed for all five bins:

- Exactly eight final columns; no legacy ID or operating-status columns.
- The one leading tab is removed; all other codes remain unchanged.
- Location names/addresses, exact coordinates, fill values and full-precision
  monitoring timestamps are preserved.
- Legacy closures map to Unavailable; remaining stored fill states are retained.
- No devices, disposals or reward transactions are generated.
- Existing teammate function bodies remain unchanged in the local fixture.

The rehearsal revealed a PostgreSQL deparser variation in equivalent enum
constraints. The migration now recognizes both exact known representations,
while still stopping for custom status constraints. No live constraint changed.

Validation: **55 local migration scenarios passed**, plus the five-bin offline
rehearsal. The prior Flutter implementation checks remain valid: 665 full-suite
tests, 24 final controller/stream tests and clean analysis; this preflight made
no Dart changes. Hosted concurrency and hardware/AI remain untested.

Reproduce locally:

```powershell
node tool/qa/smart_bin_admin_management_test.mjs
node tool/qa/smart_bin_admin_live_snapshot_test.mjs "F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-deployment-2026-11-10/public-bin-directory-before-migration.json"
```

## Approval scope

The current reviewed file is
[smart_bin_admin_management_20261110.sql](../supabase/smart_bin_admin_management_20261110.sql).

SHA-256:
`B1C732AAAF2CE956DE425185BC43912FB7F3E11CCAE8170A191ACDC4C8427095`.

Before live execution, obtain explicit approval for the exact code correction
and this migration together. Recheck the target, snapshot/counts and migration
hash. Execute only this transaction, coordinate the matching Flutter release,
and verify schema/RLS/fingerprints before allowing writes. Do not use db push,
rerun old migrations, deploy other functions or change reward data.
