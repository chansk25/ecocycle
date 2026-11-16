# EcoCycle QA harness

This harness tests the application's real SQL in disposable in-memory PostgreSQL
(PGlite), separately from Flutter's mock-based unit/widget tests and real browser tests.

## Run

From `F:\StudioProjects1\ecocycle\tool\qa`:

```powershell
npm ci
npm run test:database
npm run test:cloud
```

Set `ECOCYCLE_QA_RESULTS_DIR` to a task folder under
`F:/StudioProjects1/EcoCycle_Local_Artifacts/` before running commands that emit files.

`test:database` does not connect to Supabase. It installs 22 baseline SQL files,
checks the implemented Project 1 section 4.2.2 columns, creates temporary users,
and exercises role checks, RLS, bookings, collections, exceptions, marketplace
checkout/refund and deletion. Every run starts with a fresh database. Output is
written to `$ECOCYCLE_QA_RESULTS_DIR/database.json`; failing expectations produce
exit code 1. Feature suites below install their additional migrations separately.

`test:cloud` uses only the public client URL/key. It checks Auth configuration,
anonymous table restrictions, missing Edge Functions, and unauthenticated/signature
rejection. No login secrets or customer records are fetched. Empty unauthorized
requests are not evidence that an authenticated payment/refund succeeds.

## Limits

- `bootstrap.sql` supplies minimal Auth and Storage database fixtures. It is not
  GoTrue, Storage HTTP, realtime, or a clone of hosted Supabase's role ownership.
- Do not upload `bootstrap.sql` or the fixture data to Supabase.
- GPS positions, evidence-image metadata, Stripe callbacks and timestamps are
  synthetic in the database suite. Stripe itself is never charged by this suite.
- Sequential conflicting assignments are tested; simultaneous multi-connection
  contention is not simulated by PGlite.
- Android camera, location permissions, physical movement, QR scanning, delivered
  email OTP, actual Stripe sandbox webhooks and hosted Auth deletion need live tests.
- Smart Bin and Reward SQL/HTTP behavior is covered by their feature suites;
  this does not validate physical bin hardware or a real reward checkout.

The October report is historical. Current evidence is in the external
`system-review-2026-11-16` folder. Screenshots, preview builds and result artifacts
must remain outside the application repository.

## Current feature suites

Run each with Node from this directory: `feedback_security_test.mjs`,
`marketplace_feedback_test.mjs`, `appraisal_image_check_test.mjs`,
`collector_timetable_test.mjs`, `collector_planning_test.mjs`,
`smart_bin_phase2a_test.mjs`, `reward_phase3_test.mjs`, and
`onsite_appraisal_test.mjs`. These use disposable PGlite databases.

The on-site suite verifies saved pricing rules, guarded previews/submissions,
photo metadata consistency, ownership, legacy records and customer acceptance.
Its final characterization deliberately demonstrates a remaining business-policy
gap: a large manual price override with a reason is accepted. That check passing
does not mean an approval threshold exists.

`onsite_cloud_readiness.sql` contains read-only hosted checks.
`onsite_cloud_rollback.sql` tests the real hosted RPC chain inside BEGIN/ROLLBACK,
using only the named test actors and temporary fixture rows. It must end in
ROLLBACK. Its synthetic Storage metadata and session claims do not prove an
actual upload or Auth JWT validation; test those through the application too.

Run `flutter test` and `flutter analyze` from the repository root. The on-site
flow and service tests cover asynchronous preview changes, manual adjustments,
photo replacement, server rejection cleanup, and uncertain network outcomes.
Screenshot suites accept `ECOCYCLE_QA_SCREENSHOT_DIR`; render them in an external
task folder and visually review light/dark and narrow/large-text layouts.

## Browser collector fixture

`collector_main.dart` runs the unmodified app with real hosted Auth/database and
a debug-only simulated Geolocator. The orange QA banner identifies this entry
point. Coordinates and movement are synthetic; this verifies synchronization and
business flow, not real GPS, Android permissions, background tracking or camera.
Never publish this build. The ordinary `lib/main.dart` is unchanged.

```powershell
flutter build web --debug --no-pub --no-wasm-dry-run --target tool/qa/collector_main.dart --output ../EcoCycle_Local_Artifacts/system-review-2026-11-16/web-collector-qa
flutter test tool/qa/admin_pricing_regression_test.dart --reporter expanded
```

The pricing regression checks that a successful save is not followed by an
unexpected queued error message. Do not treat a historical failure as expected.
