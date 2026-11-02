# Local UI/auth fixes, 2026-11-02

Scope: auth screens, customer shell navigation, booking payout fields and
cancellation eligibility, notification center/store, collector offer prefix,
and related tests. No original data attributes were removed, renamed or added.
No SQL, shared README/data dictionary, deployment or cloud settings were changed.

- Registration and password recovery share a six-digit numeric email OTP field
  and validator. Seven/eight digits, letters and non-ASCII digits fail validation.
  Parent confirmed Supabase Auth email OTP length is now six. Local UI tests
  do not independently verify the hosted setting or email templates. Shared documentation must
  reflect that setting when the parent updates it.
- Login already reset loading in `finally`. The reproduced regression was late
  remembered-email lookup replacing the form key and disposing the password
  editor. Keep that key stable, validate fields separately, and retain the
  autofill group's identity across error-notice insertion. Password fields own
  persistent focus nodes; Show/Hide restores focus and selection and is disabled
  during loading. Tests cover delayed incorrect login, editing both fields and
  retrying, visibility/selection, and late remembered email.
- Service selection pushes the service shell. Home Back returns to the selector
  with the session intact; Back from a tab returns home. The shell gives Market
  an inner navigator so its detail/cart/order back handling completes before
  leaving that tab. Profile detail routes still pop to the profile. Navigation
  notifications update the Back-routing flag directly: rebuilding the navigator
  with `setState` there caused a notification/rebuild loop on product details.
- Payout fields are bank ACCOUNT numbers, not card PANs. Only whitespace and
  hyphens are removed: bank accounts require 6-20 ASCII digits; DuitNow requires
  6-20 ASCII alphanumerics, submitted uppercase. Holder name is 3-100 trimmed
  characters and bank is 2-60. No bank-specific lengths or checksums are assumed.
  Existing DuitNow ID types remain supported without extra persisted attributes.
- Notification refresh button and pull-to-refresh reconnect the live stream,
  retaining filters and read state while loading. The query requests the newest
  100 in descending creation order. No email worker calls were added; email
  delivery remains the parent's cron responsibility.
- Pre-inspection cancellation is offered only for `assigned` bookings without
  an inspection/exception. En-route and arrived bookings cannot use it. Final
  offer rejection remains available. The parent SQL additionally requires the
  task to be assigned with `started_at IS NULL`; that task timestamp is not
  available on this booking model.
- The collector's final-offer RM prefix has explicit horizontal padding.

Scoped analysis completed without issues. Targeted auth/OTP, payout,
cancellation/final-offer and notification refresh/ordering tests passed.
The stalled Profile navigation test awaited `handlePopRoute()` before allowing
the fake-async binding to pump. Navigation tests now start Back dispatch, pump
frames with a five-second simulated-time bound, assert dispatch completed and
was handled, then await the result. They verify exact destinations and retained
sessions for selector/home, Profile editor/profile/home, and Market product
detail/cart/orders/pushed nested routes/catalog/home/selector. The restored
Market coverage also caught and verifies the navigator rebuild-loop fix above.
Parent owns the integrated full-suite run. Chrome's test runner stalled before
executing the browser tests and was stopped; Chrome-specific validation remains
open. All authentication/network regression fixtures are local or mocked.
