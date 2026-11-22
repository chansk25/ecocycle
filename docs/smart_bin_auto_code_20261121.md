# Automatic Smart Bin codes and directory layout

Status: local implementation; live SQL awaits separate owner approval.

## Admin workflow

The directory action is **Add bin**. On desktop it sits at the right of the
Status/Sort row; on narrow screens it wraps below the filters, aligned right.
**Smart Bin clearances** follows the bin list and its Previous/Next controls,
under a distinct **Collection management** heading.
Search, sorting, lifecycle actions and clearance routing retain their behavior.

The Add Smart Bin form omits the code field. Admin enters the location name and chooses a map
point/address, then presses Save. The database assigns **SB-0001**, **SB-0002**,
etc., skipping existing codes. The success popup displays the assigned code.
Existing bin codes remain unchanged and read-only in Edit. New bins still start
Unavailable and require a connected ESP32 before enablement.

## Retry and permanence

A UUID is generated once per open Add form. The server stores a private receipt
with the actor, generated code and submitted location details, atomically with
the existing bin/audit write. A retry with the same actor/details returns the
same code; changed-details or other-admin replays are refused. The existing
management lock serializes allocation with other admin mutations, and the
counter is a PostgreSQL sequence. Same-code collisions and archived codes are
skipped; padding grows beyond four digits without truncation.

If the response cannot be confirmed, submitted fields stay locked and Save
retries the same UUID/details. The user can instead close and refresh the list.
A definite SQL rejection allows correcting fields. No fallback silently creates
a manually coded bin. Late responses after logout/closing are discarded.

Receipt metadata survives physical bin deletion, so automatic allocation will
not reuse its code and retry cannot resurrect the deleted bin. The existing
manual save RPC remains unchanged for compatibility; this does not claim that
privileged/legacy manual APIs cannot explicitly supply an old deleted code.
Receipts have no FK that could add a deletion restriction to bins or profiles.
Ordinary new-form retries are covered; the client UUID is not persisted across
application restarts. Existing address/coordinate uniqueness and the instruction
to refresh after uncertainty remain relevant when reopening a form.

Sequence values may have gaps after rollback. Reinstallation preserves the
sequence and receipts rather than resetting numbering. No bin is created by
installing the migration.

## Proposed SQL scope

Only `supabase/smart_bin_auto_code_20261121.sql`: one private sequence, one private
five-column receipt table with RLS, and one admin-only registration function.
No public columns, existing codes/functions, rewards, QR/device logic or Edge
Functions are changed. The data dictionary contract records every private field
and the retained public mapping. This is an additional operational object, not
a replacement dictionary model.

## Checks

Focused Flutter checks cover read-only/generated code presentation, request
payload, missing backend, safe retries, permission/account changes, unchanged
edit snapshots, map integration and desktop/mobile button placement.
The local PostgreSQL harness includes allocation, replay, malformed input,
legacy-code collision, 9999-to-10000 formatting, uniqueness rollback, failure of
receipt insertion and reinstall. It uses a disposable local database; simultaneous
independent database connections are not exercised by the PGlite harness.

### Separate pre-existing finding

After the notification migration, its private `bin_state` FK cascades on bin
deletion. The existing `admin_delete_smart_bin` guard rejects any cascading
reference, even that operational checkpoint. This was reproduced locally before
any deletion-policy change. The auto-code migration adds no FK to smart_bin and
leaves the Delete function unchanged. Receipt retention after row removal is
therefore checked using an explicitly privileged test fixture, not claimed as
a passing end-to-end Delete RPC check. Resolving this guard is separate work.

Read-only live preflight confirmed the original Delete function body and the
`smart_bin_notification_private.bin_state` cascade reference. No live deletion
was attempted and the proposed installation does not change that function.

### Completed validation

- Full Flutter suite: **943 tests passed**; focused bin/store/map tests: **117**.
- Flutter analysis: **no issues found**; Git whitespace check passed.
- Disposable local PostgreSQL: **326 scenarios passed**, including 11 new
  automatic-code cases. The nine metadata/body/grant checks in
  `tool/qa/smart_bin_auto_code_verify.sql` also passed against the installed
  local migration. No simultaneous independent DB connections were tested.
- Read-only hosted preflight: existing role/save/management-lock prerequisites
  are present; the new RPC, sequence and receipt table names are unused.
  No hosted bin, counter, receipt or reward record was created.

Proposed migration SHA256:
`5FF5690B0FAB7FA5AC43A8DDF7F7940E0460E1B1993C27BE6FFAB5C1879B65D4`.

The migration is **not yet applied to shared Supabase**. No Edge Function
deployment, Git commit or push is part of this update. The new registration
form reports a clear unavailable message until the SQL is separately approved
and installed; it does not fall back to manually supplying codes.
