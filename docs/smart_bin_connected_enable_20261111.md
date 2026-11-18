# Enable requires Connected ESP32 — applied 11 November 2026

The owner clarified the final rule: **require a connected ESP32 to enable a
registered bin, without requiring a recent fill-level reading**. Keep only the
Connected/Disconnected indicator and Last updated text in the admin interface.

After explicit owner approval, only
`supabase/smart_bin_admin_connected_enable_20261111.sql` was applied to the linked
ecoCycle project `knhzluuoldxpvipzdmdr`. The target, exact reviewed SQL hash and
existing save implementation were verified before installation. This supersedes
the preceding manual-enable rule.

SQL SHA-256:
`D9F62EF198895BDF71785ADD3E399CF1683F20E37209C864E31CF2F9F39756A0`.

## Exact behaviour

- Changing a registered bin from Unavailable to enabled requires an unrevoked
  ESP32 registered to that bin with `last_seen_at` within the existing 90-second
  connection window and not in the future. This matches the connection indicator.
- It does not check the age of `smart_bin.last_updated`, telemetry sequence,
  telemetry sample time, or whether a fill-level sample has been received.
- The saved fill level derives Normal below 70%, Almost full from 70% to below
  90%, and Full at 90% and above. Fill level and update time are preserved.
- Disabling and metadata edits to an already enabled bin do not require a
  connection. Active-session/deposit protection and concurrency checks remain.
- No automatic disconnection rewrite of the saved status is introduced.
- Connected without usable fill readings can enable the admin bin, but QR
  generation retains its independent stricter checks and may still be rejected.
- New bins and coordinate moves still start Unavailable and require a later
  explicit enable. Codes, locations, RLS, audits and all dictionary attributes
  remain unchanged.

The admin error simply says “Connect the ESP32 before enabling this bin.” No
separate no-device/stale/future/revoked reason is shown. A connection inherently
expires if a device stops communicating; that existing connection test is
separate from the removed fill-reading recency requirement.

## Scope and deployment boundary

Only `admin_save_smart_bin` and its existing execute grants are replaced. The
SQL checks the current save implementation against the reviewed manual version
or the new connected-only version, aborting for any unexpected function body.
It changes no existing records, tables, columns, device credentials or rewards
during installation. No Edge Function deployment, hardware provisioning, commit
or push is needed. Earlier applied SQL files remain unchanged.

The Flutter edit subtitle now says “A connected ESP32 is required to enable this
bin.” It remains a server-side condition; the UI allows a save attempt rather
than trusting potentially old connection data in the browser.

Local PostgreSQL tests cover connected devices without fill samples, old public
fill timestamps at all three status ranges, missing/revoked/disconnected/future
device contact, no connection inferred from public fill data, rejected QR creation
without fresh measurements, admin access, direct-write restrictions, preserved
timestamps, idempotence, and unchanged QR/connection/teammate function bodies.
Physical ESP32 behaviour has not been tested.

Validation: Flutter analysis found no issues; 56 administrator Flutter tests and
99 disposable local database scenarios passed before deployment. Whitespace
checks passed. No device provisioning, Edge Function deployment, commit or push
was performed. Read-only deployment checks use the updated
`tool/qa/smart_bin_admin_manual_enable_verify.sql`, which distinguishes connection
checks from fill-reading checks.

## Hosted verification

The live save-function body changed from reviewed manual fingerprint
`7dc4cbc9eb4eb14cc11d1d4ace39741a` to reviewed connected-only fingerprint
`56a5e98c75b5a4962bf0677abe134980`. The connection requirement is present and the
recent-fill-reading requirement is absent. Active-admin checks, empty search
path and execution permissions remain unchanged. The QR readiness guard and the
fingerprint of all other public/private/reward/device functions are unchanged.

All bin records, fill levels, timestamps, schema metadata, policies, reward
account/ledger/profile-point fingerprints and activity counts match preflight.
There are six bins and zero devices, QR sessions or disposals. No live save was
invoked to alter a bin during verification; the deployed source matches the
locally tested implementation. No Dart changes were made during deployment.
