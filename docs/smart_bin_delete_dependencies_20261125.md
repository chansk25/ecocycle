# Smart Bin delete dependency correction

The original `admin_delete_smart_bin(text,jsonb)` rejects every foreign key to
`smart_bin` whose delete action is CASCADE, SET NULL or SET DEFAULT. This checks
the schema globally, not only records related to the selected bin. Subsequent
notification, clearance settings and intake-door migrations added three reviewed
CASCADE relationships. As a result, unused bins also fail with “Unexpected
cascading bin references”.

A read-only live preflight on 25 November 2026 confirmed the original function
body MD5 `20c6b2aaff3ead6bffddb34a6d99d21b` and these relationships:

- `smart_bin_notification_private.bin_state`: notification checkpoint.
- `smart_bin_private.clearance_anytime_bin`: clearance settings.
- `smart_bin_private.intake_bin`: intake-door settings.

## Installation — applied 25 November 2026

The owner separately approved applying only
`supabase/smart_bin_delete_dependencies_20261125.sql`. It replaces one existing function and changes no table, column,
function grants or existing records. It does not delete any bin during installation.
The corrected body MD5 is `675b08cfa459024746f1a9be161f685d`.

On a later explicitly confirmed delete, only the three exact reviewed one-column
operational relationships may cascade. Unknown relationships, altered keys/delete
actions and indirect cascades remain blocked. Device, disposal and QR histories
still block deletion; restrictive foreign keys also preserve collection and
other history. Such failures now give the existing instruction to archive instead.
Stale confirmations, archived bins, admin access and atomic audit behavior remain.
Reviewed table locks precede catalog validation to keep the dependency review
stable against schema changes while deleting. Multi-connection concurrency is
not exercised by the disposable PGlite harness.

## Verification

The read-only live check is `tool/qa/smart_bin_delete_dependencies_preflight.sql`.
It returns function fingerprints, foreign-key metadata and bounded counts for
`SB-MM-005`; it never calls the delete function. Local regression scenarios run
at the end of `tool/qa/smart_bin_admin_management_test.mjs` and cover the original
failure, operational cleanup, unchanged history, unknown direct/indirect cascades,
clearance records, revoked devices, permissions, stale/archived records, rollback,
repeat installation and unreviewed function bodies.

All 436 disposable local database scenarios passed. The read-only live preflight
confirmed that `SB-MM-005` is not archived, has zero disposal, QR, device,
clearance, device-boot and mouse-reward-setup records, and has only one notification
checkpoint. It has no intake/clearance-settings rows. No live write or deletion
has been performed as part of diagnosis or local verification.

After approval, the exact reviewed SQL SHA-256
`cf6253d04cd07683f356c7ccf4a845777b1b5f3629c1cda6998f5b7a36e2d8f2`
was verified and applied to the linked ecoCycle project. Read-only postchecks
confirmed the reviewed function body, security-definer/search-path settings and
execution grants (authenticated allowed; anon/service_role denied). The selected
bin still exists, its checkpoint remains, and all its reported linked-record
counts match the preflight. No delete RPC was called during installation or
verification. The owner can now retry the app's normal delete confirmation.
