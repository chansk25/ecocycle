# Administrator Smart Bin sorting — applied 12 November 2026

The admin Smart Bins page now has a responsive **Sort by** selector beside the
Status selector. On small screens the controls wrap onto separate rows.

Options:

- Alphabetical (A–Z), the default, or Alphabetical (Z–A), using location names.
- Fill level: low to high or high to low.
- Last updated: newest first or oldest first.

Sorting applies to all matching bins, including archived rows when All/Archived
is selected, before pagination. Status-specific filters still show current bins
only. Search and status selections stay intact when sorting changes; the page
resets to the first result page. Realtime/background refresh and pagination keep
the sort. Account changes reset it to alphabetical A–Z. Activity/disposal
pages retain their current ordering and have no bin-sort selector.

## Database proposal and compatibility

`supabase/smart_bin_admin_sorting_20261111.sql` adds one read-only, admin-only
RPC: `admin_list_smart_bins_sorted(text,text,integer,text)`. It preserves the
existing All filter, literal substring search, complete nine-column bin model,
deletion eligibility and 25-row pages plus one lookahead. Eight whitelisted sort
keys select fixed CASE orderings. Bin code is the stable tie-breaker. An internal
row-number ranking preserves JSON response order and is removed from returned
data. No user-supplied SQL identifier/expression is executed.

No columns, stored rows, status values, rewards, RLS, device credentials,
archive/delete/restore/QR logic or existing function bodies are changed.
The new RPC requires the existing active-admin role helper, has an empty search
path, and exposes no device identifiers, credentials or customer information.
PUBLIC/anon/service_role execute is revoked; authenticated execute still requires
the server administrator check. Unexpected existing list/sorting versions abort
installation rather than being overwritten. Installation is repeatable.

The existing `admin_list_smart_bins` remains untouched and is retained for legacy
store callers. The admin selector uses the installed sorting RPC for all six
options. On 17 November 2026, bin-code options were removed and location options
were renamed Alphabetical, with A–Z selected by default. This UI change needs no
SQL deployment. If the sorting RPC is missing, the app gives a setup message;
it never silently sorts only the current page or
pretends the requested order worked. Permission, network and malformed-response
errors retain the existing failure behavior.

After explicit owner approval, **only this SQL file was applied** to the linked
ecoCycle project `knhzluuoldxpvipzdmdr` on 12 November 2026. The exact approved
file hash and current list-function version were verified before installation.
Earlier migrations were not rerun; no db push, Edge Function deployment, commit
or push was performed. Refresh the app and choose the desired order. If the
running build lacks Sort by, perform a Flutter hot restart.

## Data contract and changed files

Checked against the Project 1 section 4.2.2 mapping in
`supabase/data_dictionary_contract.md`: all nine currently approved attributes
remain. Sorting options, `p_sort`, controller state and internal `_sort_rank` are
transient values, not database entity attributes. No identifier is renamed.

Files added/updated:

- `lib/src/screens/admin/admin_smart_bins_page.dart`
- `lib/src/services/smart_bin_admin_store.dart`
- `lib/src/services/smart_bin_admin_controller.dart`
- `supabase/smart_bin_admin_sorting_20261111.sql` (new)
- `test/smart_bin_admin_page_test.dart`
- `test/smart_bin_admin_store_test.dart`
- `test/smart_bin_admin_controller_test.dart`
- `test/support/smart_bin_admin_fixtures.dart`
- `tool/qa/smart_bin_admin_sorting_scenarios.mjs` (new)
- `tool/qa/smart_bin_admin_management_test.mjs`
- `tool/qa/smart_bin_admin_sorting_verify.sql` and
  `tool/qa/smart_bin_admin_sorting_roles.sql` (read-only deployment checks)
- `supabase/data_dictionary_contract.md` and this guide.

Validation includes 102 Flutter admin tests and 170 disposable local PostgreSQL
scenarios. SQL cases verify every direction, case-insensitive location ordering,
stable ties, mixed current/archived results, every sort across multiple pages,
filters/search, injection rejection, permissions, repeat installation and
unchanged stored rows/other functions. Flutter cases verify request contracts,
missing deployment, paging reset, retained filters/order, old-response rejection,
and desktop/mobile layouts. No hosted concurrency or physical hardware is tested.

Flutter analysis found no issues; Git whitespace checks passed. Review candidate
SQL SHA-256: `B76C7160BFD773C65F144783FC9CD6D5A5AD25ECF3E29236FDF1412465C481BE`.

## Hosted verification

The installed sorting function's normalized source hash is
`a0d9b663c1ce2a67961587121541e89a`, matching the approved file. Its empty search
path, SECURITY DEFINER setting and execute permissions match the reviewed design.
Enforced read-only role checks passed: active admins can use sorting; customers,
collectors, inactive/missing identities, anonymous and service-role callers are
denied. All eight directions were exercised on the live data, verifying ordering,
code tie-breaks and no internal rank exposure. The transaction was rolled back.

Before/after fingerprints match for complete bin rows including archived metadata,
devices, sessions, disposals, audits, wallet/ledger/profile points, all pre-existing
function sources and permissions, columns, policies, constraints, triggers and
foreign keys. There are six bins, including one archived bin, and zero devices,
sessions or disposals at verification time. No live bin mutations were invoked.
Multi-page ordering was tested on disposable local data; hosted concurrent
connections and Flutter end-to-end interaction were not tested during deployment.

Non-sensitive evidence is outside the repository:
[verification summary](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-admin-sorting-deployment-2026-11-12/verification-summary.json),
[read-only roles and ordering](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-admin-sorting-deployment-2026-11-12/verified-read-only-roles-and-ordering.json).
