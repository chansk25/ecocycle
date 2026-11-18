# Restore archived Smart Bins — applied 11 November 2026

Latest UI refinement: the owner requested removal of the extra confirmation.
Archive, Delete and Restore now each have one short confirmation window; Cancel
closes it without sending a request. Result messages are centered, with explicit
“Archived successfully!”, “Deleted successfully!” or “Restored successfully!” titles.
Failures use the existing result design with “Could not archive/delete/restore”
and the actual reason. Restore retains its red Unavailable status row. The
shared AppNotice now centers success/error result messages by default, while
informational messages retain their existing alignment and explicit overrides
remain supported. Generic success notices say “Successful!”. Registration and
editing use “Registered successfully!” / “Updated successfully!” with the same
check icon and Got it button. Restore now includes that check icon alongside its
red Unavailable status. This UI change passed 46 admin/appearance tests and Flutter analysis;
no SQL changed.

The owner requested removal of “unused” from the delete confirmation's first
sentence and the ability to restore archived bins. The first sentence is now
**“Permanently delete this bin?”**. Eligibility rules and the remainder of the
delete explanation stay unchanged. Archive copy now explains that a bin can be
restored later as Unavailable, instead of claiming it cannot return to service.

## Behavior

In admin Smart Bins, choose **Archived → ⋮ → Restore bin**. A confirmation
explains that the bin returns to the current/customer directory as **Unavailable**,
history remains, and old ESP32 credentials stay revoked. After confirmation,
the same Archived filter refreshes and the restored row disappears from that
view. The success dialog uses the title “Bin restored”, a red Unavailable status
row, and a short reminder to connect an ESP32 before enabling the bin. Archived
card badges are red and the redundant “History preserved” footer was removed.

Admin must register/connect an ESP32 through the established device setup before
enabling the restored bin. Restore does not provision devices, generate secrets,
unrevoke old credentials, change fill readings/timestamps, or award points.
Current bins retain Edit/Archive and conditional Delete actions. Archived bins
offer Restore only. Deleted bin records cannot be restored by this feature.

The dialog reuses the existing EcoDialog style, with a shared action enum for
Archive, Delete and Restore. Cancellation changes nothing. Pending actions block
duplicate submissions/dismissal; account changes mask details and suppress late
success. Errors remain visible and do not remove a row or imply success.

## Approved SQL and data contract

After separate explicit owner approval, **only
`supabase/smart_bin_restore_20261111.sql` was applied** to the linked ecoCycle
project `knhzluuoldxpvipzdmdr`. The approved file hash and expected deployed
archive version were verified first. The original archive/delete SQL was not
rerun. No devices were provisioned, no Edge Functions deployed, and nothing
committed or pushed. Installation restored no bins and changed no device rows.

The report section 4.2.2 mapping and all nine current attributes remain. There
are no new columns/tables/statuses. `archived_at` is reused: NULL means current,
and a timestamp means archived. Restore clears it; historical archive timestamps
and actor identities remain in the existing audit before/after snapshots.

The migration replaces only `smart_bin_private.preserve_archived_bin()` and adds
`public.admin_restore_smart_bin(text,jsonb,timestamptz)`, plus the archive-column
comment and required execute permissions. Guard fingerprints require the reviewed
deployed archive function and old/new reviewed trigger; unknown versions abort.
The original archive/delete/list, QR, enable, reward, teammate and device
registration function bodies stay unchanged.

The restore RPC requires an active administrator, validates the bin snapshot and
the exact displayed archive timestamp, uses the existing advisory/device-before-
bin lock order, checks active-session protection, clears only `archived_at`, and
records `smart_bin.restored` transactionally. An unexpected active old device
causes a rejection rather than silently restoring access. Failure of the audit or
unexpected trigger changes rolls back the operation. A confirmation from an old
archive cycle cannot restore a later archive of the same bin.

The updated trigger allows only an exact archive-to-current update with status
Unavailable, all other row attributes unchanged, and an active admin identity.
It trusts no client-supplied bypass flag. Direct application table/column writes
remain revoked. The RPC has an empty search path, is SECURITY DEFINER and grants
execute only to authenticated, with server-side administrator verification.
Private trigger execute remains revoked from clients and service_role.

On a repeated successful restore request the server reports “already current”;
it does not insert another audit. After a lost response, refresh the directory
before retrying. The existing RLS and map reconciliation make restored current
bins visible again while preserving historical customer disposal access.

Before SQL approval/installation, a Restore attempt received a clear “Restore is
not available yet” message from the missing-function response. It never fakes a
successful restoration.

## Files and verification

Validation completed: **87 Flutter administrator tests passed**, **137 local
PostgreSQL scenarios passed**, Flutter analysis found no issues, and the Git
whitespace check passed. These include existing archive/delete/enable regression
checks. Approved-review candidate SQL SHA-256:
`2B64C224DFF33E54A35937B1F80C9D4DC282E42051DAF019B7D42B3FB8581E3B`.

- Admin page and shared lifecycle dialog:
  `lib/src/screens/admin/admin_smart_bins_page.dart`,
  `lib/src/screens/admin/admin_smart_bin_removal_dialog.dart`.
- Service contract/implementation: `lib/src/services/smart_bin_admin_store.dart`.
- Database: `supabase/smart_bin_restore_20261111.sql`.
- Regression tests: `test/smart_bin_admin_page_test.dart`,
  `test/smart_bin_admin_store_test.dart`, `test/support/smart_bin_admin_fixtures.dart`,
  `tool/qa/smart_bin_admin_management_test.mjs`,
  `tool/qa/smart_bin_restore_scenarios.mjs`.
- This guide, the data dictionary contract and the archive/delete guide.
- `tool/qa/smart_bin_restore_verify.sql` for non-sensitive read-only deployment
  comparison (added during approved installation).

Local SQL scenarios cover restore of used bins, preserved history/credentials,
new-device enablement, stale archive confirmations, unauthorized/inactive users,
missing rows/parameters, audit rollback, unexpected triggers, immutable archived
fields, repeat installation and unchanged other functions. Flutter tests cover
the wording, Restore-only menu, confirmation, cancellation, success/error,
missing deployment, account changes and precise archive timestamp parameters.
Physical ESP32 behavior and hosted simultaneous connections are not tested.

```
node tool/qa/smart_bin_admin_management_test.mjs
flutter test --no-pub test/smart_bin_admin_page_test.dart test/smart_bin_admin_store_test.dart test/smart_bin_admin_controller_test.dart
flutter analyze --no-pub
```

## Hosted verification

The installed restore RPC matches normalized source fingerprint
`3d45856dc0c7d281ccc5408664bcda78`; the archive guard matches
`ea87c9a7c89c9119ab3996811c231c14`. Both match the exact approved SQL. The
public RPC has SECURITY DEFINER, an empty search path, authenticated-only execute
and the tested active-administrator guard. Private trigger execute stays denied
to application/service roles. No live restore mutation was invoked.

Before/after fingerprints match for the complete bin rows including archive
timestamps, devices, sessions, disposals, audits, wallet rows, reward ledger,
profile points, other function sources/permissions, other table columns, policies
and foreign keys. Existing archive/delete/list/device-registration and connected-
only save functions, constraints, triggers and RLS remain unchanged. There are
six current bins, zero archived bins and zero devices/sessions/disposals.

Read-only evidence is stored outside the repository:
[verification summary](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-restore-deployment-2026-11-11/verification-summary.json),
[verified metadata](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-restore-deployment-2026-11-11/verified-deployment-public-metadata.json).

Use a Flutter hot restart if the running app still has the old widget fields.
To restore an archived bin, choose **Smart Bins → Status: Archived → ⋮ → Restore
bin**, confirm, then choose **All** to see it as Unavailable. The archive view is
currently empty because no live bin has been archived. Hardware connection and
explicit enabling remain separate steps.
