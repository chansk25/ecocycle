# Smart Bin collection review — 22 November 2026

Read-only review of the linked Supabase project and current checkout. No live
assignment, shift, bin reading, device credential, photo or task was changed.

## What exists

`supabase/bin_dispatch_20261118.sql`, `bin_clearance_store.dart` and the shared
`bin_clearance_page.dart` implement the feature. The live table, staff RPCs,
queue trigger and private proof-photo bucket are installed. Admins assign a
free working collector shift in the bin's service area. The collector starts
the trip, marks arrival, uploads an empty-bin photo and submits a report.
The task completes only with qualifying authenticated device telemetry below
70%, sampled after arrival (or after the report for the newer RFID mode).
Changing the displayed `smart_bin.fill_level` alone does not verify emptying.

## Findings

1. Queueing starts at 90% inclusive. The system calls 70–89% `almost_full`, but
   this range does not automatically create a clearance task. This is a gap
   relative to the description that nearly full bins can also be dispatched.
   No threshold policy was changed during this review.
2. Fixed locally: the live list API supplies `clearance_anytime`, but the Start
   button previously enabled only on the shift date. It now also honors a true
   server-provided flag. Normal bins retain the date check. The server still
   authorizes each action. This introduces no client-controlled bypass.
3. Live schema is newer than the checked-in clearance migration. It adds
   `bin_clearance.rfid_managed` (required boolean, default false), the derived
   `clearance_anytime` list field, a private per-bin anytime setting and RFID/
   door-related RPCs. These source migrations are absent from this checkout.
   Their extra attribute is reported here rather than silently omitted. The
   existing Dart row projection retains complete returned rows. The UI fix reads
   the derived anytime flag; it adds no table/model/persistence attribute.
   Reconcile the newer migration source before changing or reinstalling the
   original dispatch SQL. Do not overwrite the live RFID functions with it.
4. Live readiness at review: no working shifts for today, 96 working shifts over
   today through day 30, and one open task. `Kampung Ali - DEMO` (`SB-ALI-004`)
   is already `awaiting_reading` with a 19 November shift. There is no fresh queued
   or assigned task to replay. The enabled anytime test bin is `SB-ABC-003`;
   this does not grant anytime behavior to other bins.

## Trying the feature

To inspect current records, open Admin → Smart Bins → Smart Bin Collection →
Smart Bin clearances. Open includes outstanding sensor verification; History
includes completed/cancelled visits. The assigned collector sees their own
clearances through the Smart Bin clearances link on their collector pages.

A fresh operational test needs a dedicated test bin with an authentic fill
reading at least 90%, an active collector with vehicle/area details, and a free
working shift for the matching service area. Admin selects Assign collector,
chooses the date/shift and confirms. On the scheduled day, the collector uses
Start clearance → Mark arrival → Add empty bin photo → Submit emptying report.
It then shows Awaiting sensor until a trusted reading below 70% arrives.
Ordinary users cannot simulate that by editing the display value.

Without IoT, assignment, navigation and photo-report screens can be inspected,
but a complete fresh live test needs an explicitly controlled demo setup or a
trusted device simulator. The existing Awaiting sensor task was not reset and
no synthetic sensor reading was written to live data. Future test setup or SQL
changes require the owner's separate approval under the existing live-SQL rule.

## Validation

- All 54 affected Flutter tests passed, including the new anytime/normal-date
  UI checks, collector indicators/navigation and the Smart Bin admin page.
- All 369 local database scenarios passed. Added cases reproduce the 80%/90%
  queue boundary, cancellation below 70%, assignment/stale revisions, role
  protection, collector start/arrival, required photo and trusted telemetry
  completion. These run against the checked-in dispatch migration in an isolated
  PGlite fixture. Separate-connection concurrency was not rerun.
- Flutter analysis and whitespace checks passed. Live checks were read-only;
  no authenticated live collector action or RFID hardware test is claimed.
