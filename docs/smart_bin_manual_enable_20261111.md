# Manual administrator enablement — applied 11 November 2026

**Subsequent clarification:** the owner selected Connected ESP32 as the enable
prerequisite, without requiring a recent fill reading. The
[connected-only correction](smart_bin_connected_enable_20261111.md) was installed
and verified after separate approval. This document records the superseded
manual deployment, not the current enablement rule.

The owner requested that turning on Enable bin must not require recent hardware
updates. The Flutter editor describes the switch as a manual choice. After
separate explicit approval, only
`supabase/smart_bin_admin_manual_enable_20261111.sql` was applied to the linked
ecoCycle project `knhzluuoldxpvipzdmdr`. The target, exact file hash and existing
function version were checked before installation.

SQL SHA-256:
`45E1D6D6B6617E1F796590DFBA7A49A36C6AC0F6715A764F47B82FAD72ACD2AF`.

## Behaviour of the preceding manual deployment

- An active admin can enable a registered bin with no device and old readings.
- Turning off writes the existing Unavailable status.
- Turning on derives the single saved status from the existing fill reading:
  Normal below 70%, Almost full from 70% to below 90%, Full from 90% to 100%.
- Fill values, update times and device connection records are preserved.
- Connected/Disconnected still reflects real device contact independently.
- QR generation and device verification retain all their hardware-readiness,
  recent-reading, authentication, replay and rate-limit checks. Enabling a bin
  does not issue a QR, create a disposal or award points.
- New registrations and coordinate moves still start Unavailable. They can be
  enabled in a subsequent edit without waiting for hardware updates.

## Scope and guards

Only the `admin_save_smart_bin` implementation and its existing execute grants
are replaced. The SQL removes its call to `require_fresh_monitoring`; the helper
itself and every QR/device function remain unchanged. It also removes the old
recent-telemetry wording from the registration validation message.

The migration checks the current function body against the reviewed old/new
fingerprints and aborts on an unexpected version. Existing active-admin checks,
permanent code, coordinate/address uniqueness, concurrency snapshots, protected
deposit windows and atomic audit logging remain. No table, column or new stored
status is introduced. The original deployed migrations are not edited or rerun.

The editor has plain-language switch guidance. For clients connected to an older
backend, a recent-telemetry rejection is translated into an update-needed
message rather than telling admins to wait for device readings again.

The admin Status dropdown now says All instead of All statuses; filter values
and query behaviour are unchanged.

Validation includes saved-reading thresholds, absent devices, preservation of
all bin values except the requested status, rejected QR creation after manual
enablement, active deposit guards, role/direct-write denial, optimistic locking,
audit rollback, idempotence and rejection of an unreviewed function version.
Tests run against disposable local PostgreSQL and mocked Flutter services.

Validation: clean Flutter analysis, 55 administrator Flutter tests, and 86 local
database scenarios passed. After the All label change, all 15 admin-page tests
were rerun and passed before deployment.

## Live verification

Read-only preflight confirmed the old save body fingerprint
`77606b1590bda4cfea1088a04b783e30`. Post-installation verification confirmed the
reviewed replacement `7dc4cbc9eb4eb14cc11d1d4ace39741a` and absence of its former
hardware-enablement call. Active-admin checks, fixed search path and EXECUTE
permissions are preserved. The QR readiness guard remains present, and the
fingerprint of every other public/private/reward/device function is unchanged.

All directory fields and records, fill readings, timestamps, schema/policies,
device/QR/disposal counts, reward balances/ledger and profile point projections
match the immediate preflight. There remain six bins and zero devices, QR
sessions and disposals. No save/enable RPC was invoked against real bins to test
the change; behaviour was verified in disposable local tests and by matching
the installed source to the tested body. Physical hardware was not simulated.

Verification query: `tool/qa/smart_bin_admin_manual_enable_verify.sql`.
The original migrations were not rerun. No Edge Functions were deployed, no
credentials changed, and nothing was committed or pushed.
