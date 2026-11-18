# Smart Bin management: one permanent bin code

## Deployment boundary

**The main migration and separately approved directory RLS correction are deployed
and verified.** See [deployment results](smart_bin_deployment_20261110.md).
The owner requested
one place per bin, one directory table, removal of `location_id`, one permanent
readable identifier and one status field. The current migration replaces the earlier
undeployed UUID-based admin proposals. Review the current file only:
`supabase/smart_bin_admin_management_20261110.sql`.

The main file was applied after explicit approval. Additional SQL changes still
need approval. Use a verified backup and a
maintenance window with a coordinated Flutter release. New clients need the
merged columns and code-based RPC; old clients still send UUID parameters and
will not work with the new schema. Do not rerun `schema.sql`, the original
Phase 2A migration or the old demo seed after applying this migration.

No Edge Function code or configuration changes are required. The deployed
`smart-bin-device` handler accepts device/session UUIDs and a device secret;
its device RPC names and parameters are unchanged. Database implementations are
updated inside the migration. Provisioning and customer QR issuance now accept
`p_bin_code text` instead of `p_bin_id uuid`. Device credentials, session UUIDs,
request/event UUIDs, QR token format, replay protection and rate limits remain.

The subsequent [Connected/Disconnected indicator](smart_bin_connections_20261111.md)
adds an admin-only read projection over existing private device contact.
Its separate SQL file was installed and verified after owner approval on
11 November 2026; it changes no tables, columns or existing bin/device data.

## Final directory and report mapping

The current merged `smart_bin` table has eight columns:

| Column | Type | Meaning |
| --- | --- | --- |
| `bin_code` | varchar, primary key | Sole permanent readable identifier, e.g. SB-JHR-001 |
| `location_name` | varchar | Place name |
| `address` | text | Full address |
| `latitude` | numeric | Map latitude |
| `longitude` | numeric | Map longitude |
| `fill_level` | numeric | Reported percentage |
| `status` | varchar | Only normal, almost_full, full or unavailable |
| `last_updated` | timestamptz | Latest monitoring timestamp |

There is no `operating_status`, `is_active` or other stored availability flag.
`status=unavailable` is the administrator-controlled disable. The other three
stored values are fill conditions derived from authenticated telemetry for an
enabled bin. Offline and Maintenance are no longer distinct stored values.

Customer and administrator pages display the saved `status` directly. An old
`last_updated` no longer changes its label to Unavailable. Customer bin details
and the selected bin on Dispose show the last update time separately. The status
describes the saved condition; QR eligibility remains authoritative on the server
and can reject a bin whose saved status is Normal if its readings or device
connection are too old. The owner approved this simpler display on 10 November.

Section 4.2.2, Tables 4.13-4.16 of the Smart Bin report, requires these explicit
owner-approved deviations:

| Original attribute | Current mapping |
| --- | --- |
| `smart_bin.bin_id` | Removed; existing `smart_bin.bin_code` becomes the sole primary key |
| Both original `location_id` attributes | Removed after location backfill |
| Four descriptive location attributes | Same names/values, stored on `smart_bin` |
| `bin_location.operating_status` | Retired; inactive/maintenance map into `smart_bin.status=unavailable` |
| Legacy `smart_bin.status` values offline/maintenance | Map to unavailable; normal/almost_full/full remain |
| `qr_code_session.bin_id` | Renamed to `bin_code`, UUID changed to varchar through the existing bin-code mapping |
| `disposal_record.bin_id` | Renamed/mapped to `bin_code` the same way |
| Private `device.bin_id` | Renamed/mapped to `bin_code` the same way |

Other original and Phase 2A attributes are retained. The report ERD and data
dictionary need the corresponding revision; the original PDF was not edited.

```mermaid
erDiagram
    SMART_BIN ||--o{ QR_CODE_SESSION : bin_code
    SMART_BIN ||--o{ DISPOSAL_RECORD : bin_code
    SMART_BIN ||--o{ DEVICE : bin_code
    QR_CODE_SESSION ||--o| DISPOSAL_RECORD : originates
```

The composite QR/customer/bin link is rebuilt using the same code, preserving
session/disposal attribution. Customer and device identities remain UUIDs;
only the bin identifier changes. `DisposalBin`, `DisposalQrSession` and
`SmartBinDisposal` now expose `binCode` only. `DisposalBinLocation` is a value
projection of the same flat row, with no identifier or separate table.
The existing generic `SmartBinRecord.id` and UI navigation/selection IDs are
transient aliases containing the identical bin code, not a second stored key.
The old ID-to-code lookup and activity-directory joins have been removed.

## Permanent code rules and administration

The existing codes are preserved, with one explicit correction now proposed:
the read-only hosted review found a leading TAB on `SB-JHR-001`. The current
migration removes only that exact tab, subject to owner approval, and refuses a
collision. See the [hosted preflight and offline rehearsal](smart_bin_deployment_preflight_20261110.md).
Other codes are never trimmed or renumbered. Codes must match
`^[A-Z0-9][A-Z0-9_-]{0,49}$`: 1-50 uppercase letters, digits, hyphens or
underscores, beginning with a letter/digit. Registration normalizes entered
codes to uppercase before sending. The server rejects invalid stored codes
rather than silently changing them during migration.

Register bin has one code plus location name, address and coordinates. Edit bin locks the code; location details and the Enable bin switch remain editable. A database trigger also forbids renaming a registered code, including
privileged direct updates. Moving the bin does not change its code. There is no
delete, automatic numbering, device provisioning or reward action in the form.

`admin_save_smart_bin(p_bin_code text, p_location_name text, p_address text,
p_latitude numeric, p_longitude numeric, p_accepting_disposals boolean,
p_expected jsonb default null)` returns the saved code.

The single code is the stable retry key. An identical registration/save retry
returns the existing row without another audit. Reusing a code for different
metadata without an edit snapshot is rejected. The editor freezes a submitted
code after an uncertain network/timeout result, so retry uses the same identifier.
Only a definite SQL transaction rejection permits changing a new entered code.
Refresh/check the directory before abandoning an uncertain save and starting over.

`p_accepting_disposals` is a transient enable/disable request, not a column.
The owner subsequently requested manual enablement without hardware-update
prerequisites. The [separate correction](smart_bin_manual_enable_20261111.md)
was installed and verified after explicit approval on 11 November 2026.
The owner subsequently clarified the final rule: require a connected ESP32,
without a recent fill-reading requirement. The
[connected-only correction](smart_bin_connected_enable_20261111.md) was installed
and verified after separate explicit approval, superseding the manual rule.
The backend writes the one `status` field. Admins cannot choose sensor-derived
Normal/Almost full/Full independently of the actual reading.

`p_expected` contains the code, location fields and derived `is_unavailable`;
sensor values/timestamps are excluded. Conflicting edits require
refresh. Active QR sessions block metadata edits; an authorized deposit window
also blocks disable/enable changes. Readings/timestamps are not admin editable.
Private device heartbeat remains private.

- New bins are registered Unavailable. The create form cannot enable them during
  registration; an admin can enable them in a subsequent edit.
- Changing coordinates sets Unavailable and preserves the code and last readings.
- Telemetry still records fill, sequence and timestamps while disabled, but
  leaves status Unavailable.
- Enabling an Unavailable bin requires Connected ESP32, but no recent fill reading.
  It derives Normal below 70%, Almost full from 70% to below 90%, or Full at 90%
  and above from the saved fill level. Readings/timestamps are preserved. QR
  creation still checks actual device/readiness evidence independently.
- Legacy Offline/Maintenance/non-active-site bins migrate to Unavailable and
  require an explicit admin enable.

Customer map projection forwards Realtime data without a timer that overrides
status labels. Dispose retains its QR expiry timer and background data updates;
old bin readings do not trigger a status change or reset selection/session.
The Smart Bin sort icon follows Marketplace's popup-menu design: Default,
Distance (nearest/furthest first), and Fill level (low/high first). Distance
uses driving routes from the saved pickup pin, with missing routes last.
Distance options are disabled without a profile map pin. Unavailable bins hide
their fill reading and sort last for either fill direction. Sorting retains
the search, status filter, selected map marker and map position. Home's View bins
still opens Smart Bins with nearest-first sorting.

Active admin role checks, fixed search paths, consistent row locks, a management
advisory lock, atomic before/after audits and client DML revocations remain.
Customer/collector roles cannot call admin mutations. Device/provisioning RPCs
are service-role only; Flutter has no service credential. Knowing a bin code
does not authorize scanning or disposal. QR scans still award no points.

The administrator directory search matches bin code, location name or address,
case-insensitively, before applying its existing 25-row pagination. The status
filter remains combined with the search. Search values are quoted for PostgREST
and LIKE wildcard characters are escaped, so address punctuation is handled as
search text. The 80-character limit, active-admin checks, and customer-ID filters
for disposal/QR views remain unchanged. This is a Flutter query/UI change; no
database schema or backend deployment is required.

## Migration preservation and blockers

Requires the deployed Phase 2A, existing directory, active-role helper and audit
setup. It backfills location metadata and verifies original monitoring values,
then builds a temporary UUID-to-existing-code mapping within the transaction.
It converts the three known referencing tables, rebuilds foreign keys and the
bin primary key, removes the legacy ID/operating columns, normalizes the four
status values, replaces the affected backend
functions and removes old UUID RPC overloads. The temporary mapping is dropped
at commit; there is no persistent alternate ID or compatibility lookup.

Every linked row is compared with its expected mapped before-image. Timestamps,
classification/status, QR authorization evidence, device secret hashes, device
UUIDs, counters and history must remain unchanged except for the bin reference.
Unexpected trigger changes abort everything. Existing audit logs remain immutable
historical snapshots, including any UUID strings recorded before conversion.
Reward balances/ledger, users and teammate function bodies are untouched.

The entire transaction stops for unused/shared/unmatched locations, unknown
location attributes, conflicting metadata, duplicate places, invalid codes,
unknown referencing tables/functions/views/policies/types, custom FK semantics,
or unexpected monitoring/history changes. DROP uses RESTRICT, never CASCADE.
Catalog checks cannot discover every external client or dynamically constructed
SQL reference; review hosted dependencies and deployed functions before applying.

The historical demo seed gives three bins the same placeholder address. If those
rows remain, the duplicate-address check stops deployment. The owner must
explicitly reconcile test data/history first; no shared rows are changed locally.
Place uniqueness uses exact coordinates and a normalized-address checksum, not
proof of physical uniqueness. Address aliases/different pins still need admin
review. MD5 here is an immutable uniqueness-index checksum, not credential
hashing; a collision rejects a distinct address rather than allowing duplicates.

## Validation and next deployment step

```powershell
node tool/qa/smart_bin_admin_management_test.mjs
node tool/qa/smart_bin_device_http_test.mjs
node tool/qa/smart_bin_phase2a_test.mjs
flutter analyze --no-pub
flutter test --no-pub
```

The management suite tests the new code-based schema, two-bin history mapping,
legacy active-QR/device continuity, cross-bin denial, RLS, permanent codes,
idempotent writes, audit rollback, telemetry and pending disposal. The original
Phase 2A suite retains coverage of its historical UUID migration. Both database
suites use disposable local PGlite, never the shared project. HTTP tests use
mocked RPCs. Hosted Realtime, true concurrent connections, hardware and AI are
not proven by these fixtures.

Latest single-status checks:

- Flutter analysis: no issues.
- Focused customer/admin/controller suites: 103 passed before removing one
  redundant legacy-status case.
- Current management/migration SQL suite: 55 passed, including the exact tab
  correction and equivalent enum-constraint representations.
- Offline rehearsal of the read-only public snapshot: all five bins passed.
- Complete Flutter suite: 665 passed.
- Final controller/stream tests, including an additional active-QR freshness
  boundary case: 24 passed.
- Device HTTP contract tests: 9 passed.
- Git whitespace check: passed.
- No live SQL, Edge deployment, commit or push.

These are local/mock results, not hosted deployment or hardware validation.

After approval: verify backup; review live dependencies and reconcile preflight
conflicts; apply only the current migration during maintenance; release the
matching app; restart old sessions; test customer QR/history/map and admin edit
with real roles. Existing stored QR tokens are designed to remain valid, though
old clients need refresh/update. Coordinate a full database/client restore if
rollback is required; reverting only the client cannot restore the UUID schema.

## Changed source groups

- Admin shell, Smart Bins page/editor, admin store/controller.
- Combined bin/QR/disposal models and customer repository/disposal store/controller.
- Customer Dispose and Home code-based routing projections.
- Dictionary contract, migration and these administrator guides.
- Admin/customer/navigation test suites, fixtures and local SQL harness.

No other Edge Function, shared reward implementation, Home Collection workflow
or Marketplace workflow was edited. No live SQL, deployment, commit or push.
