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

`test:database` does not connect to Supabase. It installs 21 repository SQL files,
checks the implemented Project 1 section 4.2.2 columns, creates temporary users,
and exercises role checks, RLS, bookings, collections, exceptions, marketplace
checkout/refund and deletion. Every run starts with a fresh database. Output is
written to `results/database.json`; failing expectations produce exit code 1.
The current failures document existing product bugs, not expected success.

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
- Smart Bin and Reward are excluded from the current test scope.

See `2026-10-25-test-report.md` for current evidence and the live-testing handoff.
Screenshots and JSON results are ignored by Git to avoid committing personal data.

## Browser collector fixture

`collector_main.dart` runs the unmodified app with real hosted Auth/database and
a debug-only simulated Geolocator. The orange QA banner identifies this entry
point. Coordinates and movement are synthetic; this verifies synchronization and
business flow, not real GPS, Android permissions, background tracking or camera.
Never publish this build. The ordinary `lib/main.dart` is unchanged.

```powershell
flutter build web --debug --no-pub --no-wasm-dry-run --target tool/qa/collector_main.dart --output build/web-qa-sim
flutter test tool/qa/admin_pricing_regression_test.dart --reporter expanded
```

The pricing regression is intentionally failing until QA-06 is fixed. It waits
for the queued error snackbar after a successful save, unlike the baseline test.
