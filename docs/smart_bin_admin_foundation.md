# Smart Bin administrator foundation

The administrator's **Smart Bins** and **Disposals** navigation entries now open
Supabase monitoring views instead of design placeholders. Notifications remain
in the final phase, as requested by the project owner. The subsequent
[management extension](smart_bin_admin_management.md) adds a combined bin/location
edit form and a separately approved backend migration; disposal/session views
remain read-only.

## Available views

- Smart Bins: bin code/location/address search, stored-status filter, locations, reported fill
  level, monitoring freshness, and complete bin/location details.
- Disposal records: all customers' records under administrator RLS, status
  filter, exact customer-ID filter, and complete record details.
- QR activity: customer-ID and status filters, authorization/closure metadata,
  and timestamps. Expired active rows are treated as expired when filtering;
  no stored session status is changed by the UI.
- Each view reads 25 rows plus a lookahead row. Ordering includes the record ID
  to resolve timestamp ties. Previous/Next navigation does not claim a global
  count. These are live offset pages; new or removed rows can shift subsequent
  pages. Refresh when reconciling a changing dataset.

The bin search matches **bin code, location name or address** using case-insensitive
partial matching, like the customer directory. Search and status are applied on
the server before pagination. Activity search still accepts a complete customer
UUID, available in record details. Customer names and other personal profile
information are not queried in this slice.

## Access and refresh

`SupabaseSmartBinAdminStore` requires a signed-in account and checks the existing
server-side `current_app_role()` helper before reading. The normal authenticated
Supabase client is used. Existing RLS remains the authoritative access boundary;
the UI role check is an additional guard, not a replacement for RLS.

The monitoring queries read merged `smart_bin`, `qr_code_session`, and
`disposal_record`, with the permanent bin code stored directly on each record. It never reads
`smart_bin_private`, QR payloads, token hashes, device credentials, or service
keys. Directory mutation methods are documented in the management extension;
there is no provisioning, disposal acceptance or reward-award API.

Realtime changes are debounced. A silent one-minute fallback read recovers missed
events/publication gaps and refreshes monitoring age. Background reads keep the
current rows, search, filter, and page. Manual refresh uses the common loading
indicator. Failed background requests retain rows with an error; access denials
clear them. Account changes clear rows, query state, and open detail contents,
and late responses cannot restore the previous account's data.

Detail dialogs use the existing `EcoDialog` and show a labelled snapshot taken
when opened. Close, refresh, and reopen to reconcile new changes. No write action
can be taken from a stale snapshot.

## Interpretation and prerequisites

- Reported fill is not proof of current hardware connectivity. Monitoring over
  five minutes old or future-dated is identified separately from stored status.
- The private device heartbeat is deliberately not exposed. This page cannot
  assert that a bin meets all QR availability requirements.
- `used` means QR authorization, not accepted disposal. Pending records stay
  pending; no AI result, measured weight, or reward award is invented.
- Phase 2A and the existing authentication helper must already be deployed.
  The current single-table directory reads and editing require the management
  extension's approved consolidation migration. No Edge Function deployment is needed.
  Missing tables/functions and access errors appear as errors, not successful
  empty datasets. Do not rerun migrations solely to install these pages.

## Data dictionary

Rechecked Project 1 section 4.2.2, Smart Bin report PDF pages 101–104, against
`supabase/data_dictionary_contract.md`. Existing complete `DisposalBin`,
`DisposalBinLocation`, `DisposalQrSession`, and `SmartBinDisposal` models retain every original and Phase 2A attribute except the owner-approved
retirement of `location_id`/`operating_status`, consolidation into four `status`
values, and replacement of UUID `bin_id` references by
permanent `bin_code` references. Location fields now parse
from the same flat bin row.
`SmartBinAdminResult` contains transient page rows and a lookahead flag,
not a new entity or stored attribute. The former ID/code lookup is removed. The consolidation and exact storage mappings are documented in the management
extension; the original two-table entity design is superseded by owner request.

## Validation

Focused tests cover authentication/server role checks, safe metadata reads,
pagination, query filters, expired sessions, stale responses, missing setup,
background refresh, access loss, account changes, and desktop/mobile layouts.
The existing Phase 2A PGlite test exercises database/RLS behaviour locally.
Hosted Supabase access, real hardware, and AI evidence are not proven by these
fixture tests. Combined bin/location editing is implemented in the management extension
and requires its migration approval. Trusted disposal evidence review remains later work.
