# Admin device assignment — 25 November 2026

The owner approved the reviewed migration, which was installed on the live
EcoCycle database on 25 November 2026. Read-only checks verified both functions
and their execution grants. The station `FYP USB station / COM7` is still
registered to `SB-ABC-003` (Taman ABC - DEMO). The app code is local.

## Admin workflow

Open Smart Bins → the current bin's three-dot menu → **Manage device**.
Search destination bins by name, permanent code or address. The list is paginated
and excludes archived bins and bins already holding an active device. Select a
destination, review the explicit old/new assignment and confirm.

Stop the station normally first. The approved follow-up
`smart_bin_device_stop_confirmation_20261125.sql` was installed and verified live
on 25 November 2026. It replaces the two-minute timer with an explicit admin
confirmation that the station has fully stopped. The server relies on the administrator's
statement. The updated app sends this confirmation to the replacement assignment
function. Installation changes no records. Both bins must have no live
QR, unfinished hardware session, outstanding collection, pending physical command
or active boot-door guard. The database rechecks these requirements atomically.
An unfinished claimed command blocks a transfer even after its deadline: expiry
alone is not proof that hardware finished. Resolve it through the existing station
recovery process before retrying; this UI never forces a movement or deletes it.

Restart the station afterward. Its device credential, local journal, sequence
counter, model and empty-tray calibration stay the same. It authenticates against
the new bin on its next request. Check fresh readings and explicitly enable the
destination through Edit bin. Both bins become Unavailable at reassignment;
existing fill percentages and reading timestamps are preserved, never fabricated.
The destination remains Disconnected until fresh telemetry arrives.

Intake-door capability moves with the hardware. Existing demo-cycle reward and
any-date collection exceptions remain at their original bin. They are not physical
capabilities and must not silently propagate. Normal recognition/verification and
collection scheduling apply at the destination. Moving or disturbing a camera/tray
can still require physical calibration; registration cannot calibrate hardware.

## Data and access

The migration adds two admin-only RPCs, no tables or columns:

- `admin_smart_bin_device(text,text,integer)` returns bounded current-assignment
  metadata and up to 26 candidate bins for 25-item pagination.
- `admin_assign_smart_bin_device(uuid,text,text)` performs the reviewed transfer.

Neither returns a secret or credential hash. Only active authenticated admins
may call them; anonymous, customer, collector, inactive admin and service-role
calls are rejected. Private tables retain their existing access controls. There
is no credential provisioning/revocation UI in this change.

The existing `device.bin_code` now explicitly represents its current assignment.
Existing QR/disposal/collection/boot records keep their original bin and device
identifiers. Each transfer records its old/new bin, device ID, label and intake
capability in the existing transactional audit log. Audit failure rolls back the
entire transfer. Credential hashes, local settings, reward rates, balances,
historical disposal outcomes and collection jobs remain unchanged.

The device's last connection and latest telemetry context are cleared on transfer;
its monotonic telemetry sequence stays intact. A new reading is required before
the new bin appears connected. The unique active-device-per-bin index remains.

Short transaction-scoped table locks serialize the rare transfer against device
registration, telemetry, QR issuance, collection and door/tray work, including a
previously empty destination assignment. Lock acquisition times out after five
seconds; a concurrent lock cycle aborts and asks the admin to reload. These locks
can briefly delay writes at other bins. There is no automatic mutation retry.
Stale source IDs, duplicate confirmation and mismatched replies are rejected.
Signing out clears displayed device data and suppresses stale client success.

## Review and validation

Checked Project 1 section 4.2.2 Smart Bin, location, QR/disposal and audit mappings
against `supabase/data_dictionary_contract.md` and the extracted original tables.
No original field is omitted/renamed; new Dart classes are projections of existing
fields, not persisted entities. The permanent bin-code mapping is unchanged.

The read-only live preflight checks prerequisite tables, reviewed function hashes,
the unique active-device index and current registration. Installation itself does
not transfer hardware or change existing records. No Edge Functions are deployed.

Validation: 458 disposable local database scenarios and 136 Flutter tests/checks
(135 affected tests plus the desktop/mobile preview check) passed. Project-wide
Flutter analysis reported no issues. Desktop and mobile selection/confirmation
renders were inspected in the external artifacts folder. The disposable PGlite tests cover role restrictions,
credential secrecy, history preservation, telemetry
at the destination, blocked/busy transfers, stale confirmations and rollback.
The directory harness uses a minimal collection-job fixture and the actual door
command/boot table definitions. It does not reproduce multi-connection contention
or actuate physical hardware. A stopped-station transfer and subsequent physical
camera/door run should be checked by the operator after live installation.

UI rendering outputs belong in the external EcoCycle_Local_Artifacts folder.

Reviewed migration SHA256:
`5e345e379dc800b8b8224aed2709171bb6f53efb02240b88679a68be59b0f646`.
The live read-only preflight passed: all required tables and reviewed helper
function hashes matched, the unique active-device index existed, and neither new
RPC was present before installation. The approved installation did not call the
assignment RPC.
