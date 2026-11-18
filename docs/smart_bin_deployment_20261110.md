# Smart Bin deployment - 10 November 2026

## Applied and verified

The owner approved the exact tab correction and main migration after reviewing
the preflight. Target: linked ecoCycle `knhzluuoldxpvipzdmdr`.

The main `supabase/smart_bin_admin_management_20261110.sql` was executed using
Supabase CLI `db query --remote --file ... --yes`. Before execution, the project,
source hash, public-directory snapshot hash, live bin/location data, empty
sensitive-table counts and unrelated function metadata all matched the review.

Applied SHA-256:
`B1C732AAAF2CE956DE425185BC43912FB7F3E11CCAE8170A191ACDC4C8427095`.

Live read-only verification confirms:

- Eight columns: `bin_code, fill_level, status, last_updated, location_name,
  address, latitude, longitude`.
- Primary key `bin_code`; no legacy ID/operating-status columns or location table.
- The one leading TAB is removed from `SB-JHR-001`.
- All five bins retain exact location information, coordinates, fill values and
  full monitoring timestamps. Old inactive/offline/maintenance states map to
  Unavailable; Bukit Siput retains its stored Normal/50% reading.
- Code-based customer/admin RPCs are present and old UUID overloads are removed.
- Direct app table/column writes are denied; private helper EXECUTE grants to
  app/service roles are zero; device RPCs remain service-role only.
- All relevant RLS flags are enabled. The competing legacy read policy found
  during effective-role verification is now constrained by the separately
  approved restrictive policy described below.
- QR sessions, disposals and devices remain zero. No rewards were generated.
- The existing device HTTP endpoint rejects a credential-free request with 401.

Unchanged fingerprints:

| Data/metadata | MD5 |
| --- | --- |
| Wallet rows | `62477a35aede34590ca39cabc2ecff0a` |
| Reward ledger | `d751713988987e9331980363e24189ce` |
| Profile point projection | `d9aa1fb7a43aacd94d13dfed1b35d640` |
| Unrelated function bodies/EXECUTE ACLs | `57d76c12253693fa05dd452e4bdfec51` |

The public recovery snapshot remains in the external artifacts directory linked
from [the preflight](smart_bin_deployment_preflight_20261110.md). It is public
directory recovery material, not a full database backup. Sensitive tables were
empty before and after the approved migration.

## Applied: effective directory RLS correction

The existing Phase 1 policy `smart_bin_read_authenticated` is PERMISSIVE and
uses `true`. PostgreSQL combines it with the new permissive `sb_directory_read`
using OR. Consequently, the new active-role check does not exclude inactive or
missing identities that already have the authenticated database role.

Live effective-role results before and after the correction, in server-enforced
READ ONLY transactions followed by ROLLBACK:

| Account context | Expected directory rows | Before | After |
| --- | --- | --- | --- |
| Active admin | 5 | 5 | 5 |
| Active customer | 5 | 5 | 5 |
| Active collector | 5 | 5 | 5 |
| Inactive identity | 0 | 5 | 0 |
| Missing identity with authenticated role | 0 | 5 | 0 |

The affected access is public collection-point metadata. Admin mutations and
customer/device actions still have separate server-side guards. This discovery
does not imply reward/profile/session data is publicly readable.

The applied [correction](../supabase/smart_bin_directory_rls_fix_20261110.sql)
adds an AND-style restrictive active-role read policy on `smart_bin` and removes
anonymous/PUBLIC table SELECT grants. It keeps the legacy policies and changes
no data, other tables, rewards or Edge Functions. The local regression recreates
the legacy `true` policy and proves the correction denies inactive reads.

Applied correction SHA-256:
`67563B70974FB9B4FDC81EDCB493536914AE6A0232088A44D7881E905FF00EAD`.

**The owner separately approved this correction, and it was applied successfully.**
The linked project and exact SQL hash were checked before execution. An earlier
automatic approval rejection was respected until that separate approval arrived.
The restrictive policy is installed, and all five effective-role checks now pass.
All five bin records, counts, public RPC grants, reward fingerprints and unrelated
database function fingerprints match the immediate pre-correction baseline.
Anonymous table SELECT is denied. Final public/aggregate evidence is saved as
`approved-rls-verification.json` and `approved-rls-role-checks.json` under
`F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-deployment-2026-11-10/`.

## Verification method and remaining work

The CLI's `--read-only` endpoint restricts statement types and does not permit
impersonating the authenticated role. Role tests therefore used the authorized
admin connection with SQL `SET TRANSACTION READ ONLY` and `ROLLBACK` and only
SELECT/transaction-local context operations. The returned result confirmed
`transaction_read_only=on`; no user IDs or private records were returned.

Local migration suite: 57 passed, including the RLS fix and read-only
verification script. Earlier Flutter validation: 665 full-suite tests, 24 final
controller/stream tests and clean analysis. This deployment/preflight turn made
no Dart changes. No Edge Functions were deployed, no credentials changed and
nothing was committed or pushed.

Next: restart the current Flutter build and test the customer/admin pages.
Old builds still sending UUID bin parameters need
updating. No hardware/AI test or browser login was performed here. All readings
are old and there are no devices, so QR availability should remain blocked until
real telemetry/device setup and appropriate admin enabling are completed.

## Owner-requested demo statuses after deployment

The owner explicitly requested status examples in the existing database. Only
the three bins whose location names contain DEMO were changed:

| Bin code | Previous status | New status | Existing fill level |
| --- | --- | --- | --- |
| SB-ABC-003 | unavailable | almost_full | 80% |
| SB-ALI-004 | unavailable | full | 95% |
| SB-MM-005 | unavailable | normal | 25% |

The guarded transaction required the expected demo names, fill levels and
previous statuses, with no linked devices, QR sessions or disposals. It checked
every directory field before commit. Read-only verification confirmed exactly
these three status changes; fill readings, update times, other bins, reward
fingerprints, policies and unrelated function fingerprints are unchanged.
No recent readings or device connections were simulated. Customer availability
still expires when a bin has not sent a recent update, so these stored examples
do not make the customer pages or QR flow show a live, ready bin.

## Later owner-approved customer display change

The earlier notes about automatically displaying old readings as Unavailable
describe the behaviour at deployment. The owner subsequently requested displaying
the saved status directly, matching admin, with the last update time shown
separately. That Flutter change does not modify these deployed SQL transactions:
recent-reading and device-connection checks remain mandatory when requesting QR
authorization. Saved demo statuses can now be previewed in customer pages but
do not establish that hardware is connected or QR issuance is permitted.
