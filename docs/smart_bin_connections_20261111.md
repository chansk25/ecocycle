# Admin bin connection indicator — 11 November 2026

## Applied after owner approval

The owner explicitly approved applying only
`supabase/smart_bin_admin_connections_20261111.sql`. It was installed on the
linked ecoCycle project `knhzluuoldxpvipzdmdr` on 11 November 2026. The exact
reviewed hash and target were checked, and the function was absent before
installation. The earlier directory merge was not rerun. No devices were
provisioned and no Edge Functions were deployed.

Reviewed SQL SHA-256:
`F0E5A57910239F41AD53C7AA625E73E334EF553B85416CD17E228FD76FFEBB10`.

## Agreed interface

Each admin bin card and its details show a Wi-Fi indicator with **Connected**
or **Disconnected**. No “Not set up” label or reason breakdown is displayed.
The saved Normal/Almost full/Full/Unavailable bin status remains separate and
unchanged. Customer pages and reward behaviour are unchanged.

Connected means an unrevoked device registered to that bin has a non-future
`last_seen_at` within the last 90 seconds. This reuses the existing device-contact
window. Missing devices, no contact, expired contact, revoked devices and invalid
future contact all produce Disconnected. No connection is inferred from the
public fill reading or manually edited bin status.

This describes recent communication, not permission to dispose: QR creation
retains its additional checks for readings, fill level and device validity.
The final [connected-only enable correction](smart_bin_connected_enable_20261111.md)
requires this connection when enabling a bin, without requiring recent fill
readings. It was separately approved and installed and does not change how the
connection indicator is calculated.

## Read-only backend contract

`public.admin_smart_bin_connections(p_bin_codes text[])` returns:

```json
{
  "server_time": "<server check time>",
  "connections": [
    {"bin_code": "<requested bin code>", "connected_until": null}
  ]
}
```

A recent connection returns its contact time plus 90 seconds instead of null.
Only the server time, requested public bin codes and derived expiry deadlines
are returned. Device IDs, labels, secrets, hashes and reason categories are not
returned. The deadline is transient response metadata, not a stored attribute.

The function has a fixed empty search path, a server-side active-admin role
check and a maximum of 25 valid input codes. EXECUTE is revoked from PUBLIC,
anon and service_role and granted to authenticated; the active-admin check
still rejects customers, collectors, inactive admins and missing identities.
No direct private-table grants, tables or columns are added. No existing device,
QR, disposal, reward or teammate functions are replaced.

Section 4.2.2 was rechecked against extracted report tables 23–24 and the current
data contract, including the owner's approved code-only/single-table changes.
All eight current directory attributes remain. Connection metadata derives only
from already existing private Phase 2A device fields.

## Flutter and failure handling

The existing admin store reads its directory page first and requests connection
metadata for only the visible bin codes. Existing searches, filters, pagination,
authenticated ownership checks and read models remain.

The controller refreshes bin data silently every 15 seconds; disposal/session
views retain a one-minute polling cadence. A local expiry check updates a
connection badge without reloading the page. Server time, conservative request
delay, elapsed time and account/page resets prevent old responses from keeping
Connected visible indefinitely or across account changes.

If the RPC is undeployed, unavailable or returns invalid/incomplete metadata,
the bin directory still loads. Connection badges are omitted and the page says
“Bin connection information is not available yet.” This is an error notice,
not a third connection status or a fabricated Disconnected reading. Access
denials still clear cached privileged data.

Tests use disposable local PostgreSQL and mocked Flutter services. They cover
role denial, bounded requests, read-only operation, revoked/missing/old device
contact, credential exclusion, expired/slow responses, partial backend failure,
account changes and desktop/mobile layouts. Hosted role checks are recorded
below; physical ESP32 communication has not been tested.

Validation: Flutter analysis found no issues; 54 administrator Flutter tests
passed before deployment. The deployment verification script was then rehearsed
in disposable local PostgreSQL, bringing that suite to 75 passing scenarios.
Whitespace checks passed. No Dart changes were made during deployment.

## Hosted verification

The deployed function body matches the reviewed source. Its active-admin check,
STABLE setting, empty search path and function grants were verified. An actual
active-admin call returned only server time and the six requested bin codes with
their derived connection deadlines. All six deadlines were null: six bins,
zero registered devices, zero QR sessions and zero disposals.

Actual calls as an active customer, active collector, inactive identity, missing
identity, anonymous role and service_role were denied. Account IDs remained in
transaction-local settings and were not returned. All role checks ran inside
an enforced READ ONLY transaction followed by ROLLBACK. The CLI's restricted
`--read-only` endpoint cannot SET ROLE, so only these checked SELECT/permission
tests used the admin connection with that server-enforced read-only guard.

Before/after comparisons confirm all bin fields, data counts, reward account and
ledger fingerprints, profile point balances, table policies, mutation grants and
all other database function fingerprints are unchanged. Direct authenticated
access to the private device schema/table remains denied. Read-only verification
scripts are `tool/qa/smart_bin_admin_connections_verify.sql` and
`tool/qa/smart_bin_admin_connections_roles.sql`.

Refresh the current Flutter admin page to load the indicators. Physical ESP32
communication remains untested; Connected will require real authenticated
device contact. No credentials were changed, committed or printed; no Git
commit or push was performed.
