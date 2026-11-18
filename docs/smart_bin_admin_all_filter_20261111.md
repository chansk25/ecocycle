# Admin All filter — applied 11 November 2026

The owner requested that **All** include archived bins, matching its label.
`supabase/smart_bin_admin_all_filter_20261111.sql` changes only the admin-only
list function's filtering condition. After separate explicit owner approval it
was applied and verified on linked ecoCycle (`knhzluuoldxpvipzdmdr`). It changes no bin rows, device records, rewards, status values,
columns, customer visibility policies, archive/delete/restore functions or Edge
Functions. The existing list implementation is checked by exact source hash;
unexpected versions abort. The original migrations must not be rerun.

- **All** returns current and archived bins together.
- **Normal / Almost full / Full / Unavailable** return current bins with that
  stored status, excluding archived bins.
- **Archived** returns archived bins only.
- Search matches code, location and address in the selected view. Literal search,
  deterministic server pagination and deletion eligibility are preserved.
- Archived rows retain the red badge and Restore action, even in All. They offer
  neither Edit nor Delete. Current rows retain their existing actions.
- Customers/collectors still cannot read archived directory rows. No customer
  map or disposal availability rule changes.

No data-dictionary attributes change. All nine owner-approved bin attributes are
retained. `archived_at` remains separate retirement metadata; Archived is not a
fifth stored bin status. This corrects the earlier admin meaning of All as
all current bins.

Archive requires confirmation: selecting **⋮ → Archive bin** opens one short
confirmation window. The owner subsequently asked to remove the extra second
step for all three actions. Pressing the action button now submits directly;
Cancel closes the window without a request. Account changes disable the action,
and pending requests block duplicate submissions. Delete warns that it cannot
be undone; Restore explicitly says Unavailable. Result dialogs keep the shared
design, with centered messages and explicit success/failure titles.

Files: the new migration, `tool/qa/smart_bin_admin_all_filter_scenarios.mjs`,
the existing database test runner, the role-verification script (accepts mixed
All results), a mixed current/archived Flutter widget regression and its memory
fixture, this guide and the data-dictionary contract note.

Local validation covers All/Archived/status/search semantics, mixed pagination,
admin-only access, retained customer RLS, repeat installation and preserved data
and unrelated functions. No bin is archived or deleted to test deployment.

Results: **147 local database scenarios passed**, **35 admin page tests passed**,
Flutter analysis found no issues, and the Git whitespace check passed. SQL
SHA-256: `6843E7248265DF461AFABF37449053C7C64A5C03271CA4488FC34C36BF09912F`.

The installed list function matches source fingerprint
`d690dc5420a605ec230613a3fa876be8` and retains its admin guard and existing
execute permissions. Enforced read-only admin/unauthorized-role checks passed.
Before/after fingerprints match for complete bin rows, devices, sessions,
disposals, audits, wallets, ledger and profile points. Other functions, columns,
policies, foreign keys, triggers, archive/restore rules and QR checks are unchanged.
No live bin mutation was invoked. Installation retained six bins and zero
archived bins/devices/sessions/disposals at verification time. Mixed archived
results and pagination were tested in disposable local fixtures.

[Non-sensitive deployment evidence](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-all-filter-deployment-2026-11-11/verification-summary.json)
is stored outside the repository. No Edge Functions were deployed, and nothing
was committed or pushed. Refresh the admin page to use the corrected query;
use a hot restart to load the new Flutter confirmation state.
