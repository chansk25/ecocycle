# Smart Bin archive and delete — applied 11 November 2026

**Owner revision, applied after separate approval:** the owner subsequently requested Restore
for archived bins and removal of “unused” from the delete confirmation. The
Flutter changes and separate restore migration were tested; the restore SQL was
separately approved, applied and verified on 11 November 2026. See [restore update](smart_bin_restore_20261111.md).
The permanent-retirement behavior below describes the original deployed backend.

After explicit owner approval, **only**
`supabase/smart_bin_archive_delete_20261111.sql` was applied to the linked
ecoCycle project `knhzluuoldxpvipzdmdr`. The exact approved SQL hash, current
schema and existing save function were verified before installation. No Edge
Functions were deployed, no devices provisioned, and nothing committed or pushed.
All six existing bins remain current; none was archived or deleted.

## Administrator behavior

The existing Edit button remains. A separate **⋮ Bin actions** menu provides:

- **Archive bin** for permanently retiring a current bin. A confirmation explains
  that customers will no longer see it, ESP32 credentials will be revoked, history
  stays intact, and the bin cannot be enabled again. Archive waits for active QR
  authorizations/deposit windows to end rather than interrupting them.
- **Delete bin** only when the server reports no disposal records, QR sessions
  (including expired/cancelled ones), or private devices (including revoked ones).
  Confirmation explains permanent removal. The server rechecks eligibility at
  execution time, so a stale menu cannot bypass these rules.

The Status selector includes **Archived** as a directory view. This is not an
additional stored status. Archived cards show retirement time and retain record
details, but offer no edit, enable, delete or restore action. The existing Enable
switch continues to manage temporary availability for current bins.

Dialogs use the existing EcoDialog layout, prevent duplicate submissions, retain
visible errors, and block action/success messages after an account change.
Successful actions refresh the current search/filter. No optimistic removal or
fake success occurs. If a response is lost, refresh before retrying deletion;
archive retries preserve the original retirement timestamp and single audit.

## Database and security

Rechecked Project 1 section 4.2.2 (Smart Bin report PDF pages 101–102).
The eight existing columns stay unchanged. One extra nullable timestamp,
`smart_bin.archived_at`, records permanent retirement. All existing rows start
with NULL; installing the SQL archives/deletes/revokes nothing.

The migration adds these functions:

| Function | Purpose |
| --- | --- |
| `admin_list_smart_bins(text,text,integer)` | Admin-only literal substring search, current/archived/status filtering, 25-row pagination plus one lookahead, and deletion eligibility |
| `admin_archive_smart_bin(text,jsonb)` | Snapshot-checked retirement, device revocation and audit in one transaction |
| `admin_delete_smart_bin(text,jsonb)` | Snapshot-checked removal of an unused current bin and audit in one transaction |

Every public function requires an active administrator through the existing role
helpers. Execute is revoked from PUBLIC/anon/service_role and granted only to
authenticated, with server-side role checking. Private trigger functions expose
no callable client interface. Function search paths are empty and schema names
are explicit. No secret, device identifier, customer identifier or token appears
in directory eligibility metadata or the management audit.

Archive/delete use the provisioner's existing advisory key and lock devices
before bins, matching hardware operations. Active QR/deposit guards and the
existing restrictive foreign keys are preserved. No cascading history deletion
is introduced. Existing admin save, QR, device, reward and teammate function
bodies/grants are unchanged. A bin update trigger prevents modification or
unarchiving after retirement. A device registration trigger rejects archived or
missing bins through the existing provisioner. Retired-device credentials are
revoked, so existing hardware authentication rejects them.

A restrictive SELECT policy hides archived bins from customers/collectors, while
the existing active-role policy still rejects missing/inactive identities. It
does not change disposal/session history RLS. History queries do not depend on
customer access to the directory row. No reward balance or ledger write occurs.

Customer map streams re-read authoritative snapshots on Realtime updates and at
30-second intervals, without resetting the loading state. This is necessary
because RLS may hide the archived row's UPDATE from the old customer's stream.
Periodic reconciliation removes that cached row even without an event; stale
stream snapshots cannot add it back. The Dispose selector already re-reads bins
in its existing background updates. Server QR guards reject the unavailable bin
immediately, including during the brief display reconciliation interval.

## Compatibility and deployment

Requires the deployed combined directory, Phase 2A, and the connected-only admin
enable correction. The migration checks that exact reviewed admin-save function
body before making changes. Unexpected versions abort; review rather than
bypassing that guard. Review custom Smart Bin/device triggers before installation.

Until approved/installed, Flutter catches only the missing-function response for
the new list RPC and uses its original eight-column query. Existing register,
view and edit behavior remains. It shows an installation notice and does not
offer archive/delete actions. Archived reads fail with a clear setup message.
Other permission/network/malformed-response errors are not treated as success.

After explicit owner approval, apply **only this SQL file** using the established
reviewed connection method. Do not rerun older directory migrations, use db push,
deploy functions, or change rewards. Reload the Flutter app, confirm the menu and
Archived filter, then test with an owner-selected unused bin and an explicitly
approved bin to retire. Read-only checks should confirm archived customer
visibility, retained disposal history, audit entry and revoked device credentials.
Do not retire or delete real bins solely to demonstrate the feature.

## Local validation

Completed: **173 Flutter tests passed**, **123 disposable PostgreSQL scenarios
passed**, `flutter analyze --no-pub` found no issues, and `git diff --check`
passed. Migration SHA-256:
`004C54C32F948A49A78BF90F5D7D4CE0A5DEF9136DB833FF07D2530DD39F670D`.

Files added/updated for this change:

- `lib/src/screens/admin/admin_smart_bins_page.dart`
- `lib/src/screens/admin/admin_smart_bin_removal_dialog.dart` (new)
- `lib/src/services/smart_bin_admin_store.dart`
- `lib/src/services/smart_bin_admin_controller.dart`
- `lib/src/services/eco_repository.dart`
- `lib/src/models/smart_bin_disposal_data.dart`
- `supabase/smart_bin_archive_delete_20261111.sql` (new)
- `supabase/data_dictionary_contract.md`
- `test/smart_bin_admin_page_test.dart`
- `test/smart_bin_admin_store_test.dart`
- `test/support/smart_bin_admin_fixtures.dart`
- `test/smart_bin_directory_stream_test.dart`
- `tool/qa/smart_bin_admin_management_test.mjs`
- `tool/qa/smart_bin_archive_delete_scenarios.mjs` (new)
- `tool/qa/smart_bin_archive_delete_verify.sql` (read-only deployment checks)
- `tool/qa/smart_bin_archive_delete_roles.sql` (read-only role checks)
- this implementation guide (new).

The disposable PostgreSQL harness runs the existing regression scenarios plus
archive/delete security, RLS, optimistic confirmation, active-session, rollback,
history-preservation, literal-search, stale-eligibility and idempotent-archive
scenarios. It verifies existing function bodies/permissions and bin rows are
unchanged by installation (apart from adding the nullable archive attribute).
Flutter tests cover menu eligibility, confirmations, cancellation, archived view,
server errors, duplicate submission prevention, account changes, service
contracts, missing deployment and customer stream reconciliation.

Commands:

```
node tool/qa/smart_bin_admin_management_test.mjs
flutter test --no-pub test/smart_bin_admin_page_test.dart test/smart_bin_admin_store_test.dart test/smart_bin_admin_controller_test.dart test/smart_bin_directory_stream_test.dart
flutter analyze --no-pub
```

Tests use disposable local PostgreSQL and mocked Flutter services. Simultaneous
hosted database connections, hosted Realtime delivery, actual archived-row
visibility, live device revocation and physical hardware are not tested. No
hardware/AI success is claimed.

## Hosted deployment verification

The installed five function bodies match the approved SQL exactly. Public
management functions have empty search paths, active-admin guards and the
expected authenticated-only execute grants. Private trigger functions expose
no client execute grants. The new archive timestamp, constraint, restrictive
visibility policy and retirement/device-registration triggers are installed.

Before/after fingerprints match for all eight original bin attributes, devices,
QR sessions, disposals, wallet rows, reward ledger, profile points, audit history,
existing function bodies/permissions, other table columns, other policies and
Smart Bin foreign keys. The connected-only save function is unchanged. There
are six current bins, zero archived bins, and zero devices/sessions/disposals.

Enforced read-only role checks passed using existing identities: an active admin
can list six current bins and the empty archive view; customers, collectors,
inactive identities, missing identities, anonymous and service-role callers are
denied the new list RPC. Archive/delete mutations were not invoked live. The CLI
rejects DO blocks with its `--read-only` parser, so the tested role script was
wrapped in `BEGIN; SET TRANSACTION READ ONLY; ... ROLLBACK;`; its returned
`transaction_read_only` value was `on`.

Non-sensitive evidence is stored outside the repository:
[deployment summary](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-archive-delete-deployment-2026-11-11/verification-summary.json),
[verified metadata](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-archive-delete-deployment-2026-11-11/verified-deployment-public-metadata.json),
[role checks](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-archive-delete-deployment-2026-11-11/verified-read-only-roles.json).

Refresh the admin Smart Bins page to load the capability metadata. The **⋮ Bin
actions** menu appears on current bins, with Delete only when eligible. Select
**Archived** in the filter to see retired bins. Until a bin is explicitly
archived, that view is correctly empty.
