# Lifetime earned points deployment — 6 November 2026

The owner explicitly approved applying the reviewed migration. Target was the
already-linked ecoCycle project `knhzluuoldxpvipzdmdr`, confirmed by the local
link, previous deployment record and CLI target output.

Only `supabase/reward_lifetime_earned_20261106.sql` was applied, using the installed
Supabase CLI 3.0.0 `db query --remote --file ... --yes`. No `db push`, migration
replay, Edge Function deployment, credentials change, commit or push was used.

Applied-file SHA-256:
`129E154A533AA6BD754B045E41F1A654677047575DAB5AB93C47BD5200BDCCD7`.

The existing wallet function matched the reviewed original body. Its normalized
body MD5 changed from `adb69d60bfb9b38d20c8c35c797e2037` to
`1c10d5d277213ffb17b29b8a9128e769`, matching the tested new implementation.
It remains SECURITY DEFINER with an empty search path. Authenticated EXECUTE is
retained; anonymous and service-role EXECUTE remain denied.

## Live verification

- Both existing eligible customer wallets returned `lifetime_earned_points = 0`,
  matching the complete ledger. All original wallet response fields remain.
- Missing identity and anonymous wallet requests were rejected.
- Verification called the RPC only for existing wallets inside a transaction
  explicitly rolled back; no customer, wallet, points or transaction was created.
- Wallet count remains 2; total available points remain 0; transaction count
  remains 0. Reconciliation errors remain 0.

Unchanged pre/post fingerprints:

| Data/metadata | MD5 |
| --- | --- |
| Complete wallet rows | `62477a35aede34590ca39cabc2ecff0a` |
| Complete reward ledger | `d751713988987e9331980363e24189ce` |
| Profile point projections | `a12ecbdfe18e152af9f2237e0456efe4` |
| Other public/reward-private/bin-private functions and EXECUTE ACLs | `42a7f74bb603233d995d64ee78913690` |
| Application table-column metadata | `194ccf34d8689be615c17ae01536f9b7` |

Verification sources: `tool/qa/reward_lifetime_deploy_verify.sql` (read-only
aggregates/fingerprints) and `tool/qa/reward_lifetime_deploy_roles.sql` (rollback-only
customer/anonymous RPC checks). No identities, tokens or raw business records
were printed or saved in these results.

Previous local validation: Flutter analysis clean, 94 relevant Flutter tests and
34 isolated PostgreSQL scenarios passed. This deployment made no Flutter changes.
Customer browser refresh/end-to-end display was not operated here; refresh the
Reward Wallet to load the new field. Hardware, AI and earning allocation remain
outside this change.
