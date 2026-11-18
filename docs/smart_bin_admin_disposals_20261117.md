# Administrator disposal records — applied 17 November 2026

The Disposals page adds customer-name, bin-code/location, item and record-ID
search. IDs can match a literal substring. `%`, quotes and punctuation are data,
not SQL patterns or executable expressions. Existing disposal status choices
remain: All, Pending verification, Accepted, Rejected and Reviewed.

Date choices are All time, Last 7 days and Last 30 days. The latter are rolling
server-time windows that exclude future records. The default order is Newest
first; other options are Oldest first and Points high/low. The owner subsequently
requested removing Item A–Z/Z–A from the selector. The installed read function
retains its compatible server modes; no SQL update is needed for this menu change.
Points ordering uses awarded minus reversed points. Every filter/order is
applied on the database before 25-row pagination plus one lookahead row.
Disposal ID resolves ties. Live offset pages can shift when records change.

Cards show the bin location/code, item, customer name, recorded time, result and
actual awarded points. Details use the existing themed EcoDialog with a centered
item/result panel, customer/bin information, reward summary, selectable complete
record/QR IDs and expandable device metadata. Reversed rewards retain the
original award and explain the reversed amount. No ledger entry means “No points
awarded”; status alone never creates an award. No measured weight or AI result is
invented. These are saved records, not live hardware verification.

Search/status/date/sort/page survive background refresh. Changing a filter resets
pagination. Changing between Disposal records and QR activity clears incompatible
search/date/sort choices. Account/access loss masks open details and discards late
responses. QR activity keeps the existing customer-ID filter and authorization
semantics. No confirmation dialog is needed for these read actions.

## Deployment boundary

After separate explicit owner approval, only
`supabase/smart_bin_admin_disposals_20261117.sql` was installed and verified on
the linked ecoCycle project on 17 November 2026. It adds one stable,
security-definer read function with
an empty search path and a server-side active-admin check. Only authenticated
users have execute permission, and non-admins are rejected inside the function.
It joins existing customer/profile/bin data and the actual reward ledger.
It grants no direct reward-table access and reads no private ESP32 credentials
or QR secrets. It changes no rows, columns, policies, existing functions, reward
rules, QR processing, archive/restore behavior or Edge Functions.

The SQL uses CREATE FUNCTION and fails safely if the function already exists;
do not rerun it as a replacement. Flutter shows a setup error if it has not been
installed, rather than displaying an invented empty result or sorting one page.
The legacy direct store read remains compatible for existing callers; the new
Disposals UI explicitly requests the new browse RPC.

The Project 1 mapping and all ten existing disposal attributes are retained.
The four additional derived/joined response values are documented in
`supabase/data_dictionary_contract.md`; they are not new entity columns.

## Validation

- 115 focused Flutter tests passed; Flutter analysis passed.
- 185 disposable local PostgreSQL scenarios passed, including 15 disposal
  browsing scenarios. Tests use actual existing reward migrations and synthetic
  local records/earnings/reversals, never hosted fixture writes.
- Coverage includes all six orders across pages, literal/injection-safe search,
  combined date/status/search filters, archived-bin history, reward reversals,
  read-only execution, role denials, unchanged existing-function fingerprints,
  unchanged records/balances, mobile/dark layout, filter retention and sign-out.
- Read-only live preflight confirmed six bins (one archived), no devices, QR
  sessions or disposal records, and no existing browse function. It performed
  no SQL installation or data writes. There are no real disposal records yet
  with which to prove the hardware-to-record flow.

Live deployment verification confirmed the exact approved file SHA256
`A11C24BDC7C0E42E310459F4F293CD35B90357EFE9CD9588E47FE201EA2087C3`
and installed function body MD5 `9970b275982165eb1e1f1617959ad0c2`.
All preservation fingerprints matched: bins, devices, QR/disposal records,
wallets, ledger, profile points, audit history, existing functions, columns,
policies and foreign keys. Read-only live role checks passed for the active
admin; customer, collector, inactive, missing, anonymous and service-role access
were denied. All six browse modes and date-filter calls executed successfully;
the actual live list is empty. Direct reward-table reads remain denied.

Use `tool/qa/smart_bin_admin_disposals_verify.sql` and
`tool/qa/smart_bin_admin_disposals_roles.sql` for non-sensitive pre/post metadata
and enforced read-only access checks. Deployment evidence is stored in
[verification summary](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-admin-disposals-deployment-2026-11-17/verification-summary.json).
No fixture records, rewards, Edge Functions, commits or pushes were created by
deployment. Refresh the app; if the new controls are missing, hot restart it.

Notifications remain in the final phase. ESP32
hardware, trusted item verification and source-to-reward integration still need
their own implementation/testing; browsing does not supply these missing steps.
