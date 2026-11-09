# Smart Bin Phase 2B: Flutter QR and disposal history

Implemented locally on `master`. Phase 2A remains undeployed. This phase does
not apply SQL, deploy functions, modify credentials, or process rewards.

## Customer flow

1. Open **Smart Bin → Dispose** and select a real bin loaded from `smart_bin`
   with its `bin_location`. Public monitoring status is descriptive; it does not
   prove the private device heartbeat is ready. The server decides availability.
2. **Generate QR** calls `create_smart_bin_qr_session(p_bin_id)` with the current
   customer JWT. The existing `QrCodeView` renders the exact returned payload.
   An extra white border preserves scanning space without changing the shared
   handover renderer. Raw QR secrets are neither logged nor persisted.
3. The countdown starts from `server_time`, conservatively deducting the whole
   request duration. Monotonic elapsed time prevents backward phone-clock
   changes extending the issued lifetime. The server always enforces expiry.
4. **Refresh QR** requests a new session; the server invalidates the old one.
   **Cancel QR** calls `cancel_smart_bin_qr_session(p_qr_session_id)` and reads
   back the actual status. Neither action manufactures a successful response.
   Controls serialize mutations; backend rate-limit errors explain the delay.
5. Used, expired, cancelled or replaced QR codes are hidden. A `used` session
   means authorization, not a completed deposit. The page displays the separate
   pending record only after `disposal_record` actually contains it.
6. **Disposal history** lists actual records newest first, initially 30, with
   **Load older disposals**. Select a row for status, item category, record/bin/
   session identifiers, recorded time and any authoritative verification time.
   There are no fabricated weight, AI confidence, accepted status or points.

## Recovery, identity and reads

- Every read requires authentication. The store resolves an active customer
  through `customer.user_id = auth.currentUser.id`; Auth and customer IDs are
  not assumed equal. Session/history/detail queries filter by that customer.
  Details re-query the database rather than trusting a row passed by navigation.
  RLS remains the authorization boundary; client filters are defense in depth.
- Account changes clear secrets and customer data. In-flight results are checked
  against the account and request generation before being displayed.
- Sessions and disposals subscribe to customer-filtered Realtime notifications;
  notifications trigger authoritative reads. Ten-second foreground polling and
  explicit Reload recover missed events and unavailable Realtime delivery.
  Detail screens also poll and reload on resume. Hidden tabs stop polling.
- App suspension/navigation hides the QR. Resume/tab return reloads metadata
  before displaying a retained in-memory code. Restart cannot recover the raw
  secret: only session metadata is loaded; the customer requests a replacement.
- Requests have a 15-second UI timeout. A failed create/cancel may still have
  reached the server, so the previous QR is hidden and the message recommends
  reloading. Failed reads hide the QR and label retained session information as
  from the last successful read. Backend errors are translated, not dumped.
- Missing tables/functions show a service-unavailable message. Missing setup is
  never interpreted as a successful scan, cancellation, or empty confirmed history.
- Only customer create/cancel RPCs are called. The Flutter app never invokes the
  device Edge Function or receives device/service-role credentials.

## Deployment requirements (separate approval)

No new migration or Edge Function is needed for Phase 2B. Before a real workflow
can succeed, approve and apply the reviewed Phase 2A migration, verify the hosted
`current_app_role()`/customer RLS and bin-read grants, and expose the two customer
RPCs through the normal Supabase API. Verify the existing foreign key between
`smart_bin` and `bin_location` is available to PostgREST's schema cache.

The Phase 2A device function must separately be deployed, a real bin provisioned,
and its telemetry/heartbeat established. Without fresh authenticated hardware
telemetry, QR creation is deliberately refused, even if a bin appears normal in
the map. Enable/verify Realtime publication of `qr_code_session` and
`disposal_record`; polling is a fallback, not a claim that hosted Realtime was
tested. Test hosted RLS with separate customer accounts and an administrator.

Physical QR scanning, ESP32 actuation, weight measurement, AI recognition, and
end-to-end hosted operation remain untested. Phase 2B introduces no reward
processing. The existing Rewards screen and unrelated home-page prototypes are
unchanged and do not represent verified customer activity; Phase 3 replaces the
reward foundation after design approval.

## Local validation

### Smart Bin display labels

Customer cards, map details and the Dispose page display `offline` and
`maintenance` as **Unavailable**. Stored statuses, telemetry handling and QR
eligibility checks remain unchanged. `normal`, `almost_full` and `full` display
as Normal, Almost full and Full respectively.

The administrator Smart Bins screen is still a placeholder. Its future live
list should also show **Unavailable**, with the reason in the details:
`offline` = connection unavailable; `maintenance` = under maintenance. A saved
offline state alone does not establish whether the cause is Wi-Fi or power.
Maintenance must remain distinct internally so reconnection cannot clear it.

- `flutter analyze --no-pub`
- `flutter test --no-pub`
- `git diff --check`

Final local validation on 5 November 2026: Flutter analysis reported no issues,
the full Flutter suite passed 336 tests (including 24 new Phase 2B tests), and
the Git whitespace check passed. No hosted database or hardware was involved.

The new tests use local mock HTTP clients and in-memory stores. They cover the
exact RPC arguments, authenticated customer/detail filtering, late-response
isolation, missing migrations, server-clock expiry, retries, cancellation,
missed live events, pending records, navigation, dark narrow-screen layout and
decoding the full QR payload with the existing encoder/decoder. These fixtures
are test-only and are never used as production fallback data.

Files: `lib/src/models/smart_bin_disposal_data.dart`,
`lib/src/services/smart_bin_disposal_store.dart`,
`lib/src/services/smart_bin_disposal_controller.dart`,
`lib/src/screens/customer/dispose_page.dart`, the Smart Bin entry in
`customer_shell.dart`, three `test/smart_bin_disposal_*_test.dart` suites and
`test/support/smart_bin_fixtures.dart`. This guide and the dictionary contract
record the model mapping and deployment requirements.
