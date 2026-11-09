# Shared Reward foundation deployed — 5 November 2026

The owner approved continuing with live Reward migration after the unavailable
wallet message was explained. Only `shared_reward_phase3_20261105.sql` was applied
to the already linked ecoCycle project `knhzluuoldxpvipzdmdr` using CLI `db query`.
No `db push`, Edge Function deployment, commit or push was performed.

Migration SHA-256:
`FE48AD71F446A48061C36E0080BB120D17C41E2B92E1FD98ABE7D95325634E38`.

## Preflight and tests

- Live read-only audit: no reward tables; six profile balances all zero;
  two nondeleted customer wallet candidates; no identity/mapping inconsistencies.
- Installed profile guard matched the reviewed owner/admin protection shape.
- Existing reward database fixture suite: 22 passed.
- Eight native PostgreSQL 17.11 checks passed using independent connections:
  source retry deduplication, cross-wallet source conflict, simultaneous earning,
  competing deductions, overlapping publication, concurrent provisioning,
  reversal retries and final ledger/wallet/profile reconciliation.
- Portable binaries came from [EDB's PostgreSQL binary distribution](https://www.enterprisedb.com/download-postgresql-binaries).
  The disposable server bound only to loopback, used a dedicated fixture database,
  and was stopped after testing. No Windows service was installed.
- Native test script: `tool/qa/reward_concurrency_test.mjs`; supply a local psql
  path and port via `ECOCYCLE_TEST_PSQL` and `ECOCYCLE_TEST_PGPORT` with a fresh
  `reward_concurrency_test` database and local fixture superuser `ecoqa`.

## Hosted verification

`tool/qa/reward_deploy_verify.sql` confirmed:

| Check | Result |
| --- | --- |
| Wallets | 2 |
| Wallet points | 0 |
| Nonzero existing profile balances | 0 |
| Reward transactions | 0 |
| Reward rules | 0 |
| Reconciliation failures | 0 |
| RLS enabled on all reward tables | Yes |
| Direct app/service-role table access denied | Yes |
| Private function execute grants to app/service roles | 0 |
| Wallet RPC installed | Yes |
| Profile guard projection patch installed | Yes |

`tool/qa/reward_deploy_role_check.sql` passed on the native fixture and hosted
database. In a rollback-only transaction, it simulated authenticated database
claims for existing customer/admin/collector accounts and checked own wallet/
history, cross-customer denial, admin reads, collector denial and anonymous denial.
It printed no identities, credentials or ledger contents. This is database role
verification, not an actual browser login or an HTTP JWT test.

The fingerprint of all existing unrelated public/private/Smart Bin functions
was identical before/after: `8cedc44073760a0f14f5504f5662fd40`.
The intended profile guard update is excluded; new reward RPCs are excluded.
No existing teammate business function was changed.

## Customer follow-up and remaining scope

Click the Reward Wallet refresh button to retry the RPCs. Missing-backend polling
was deliberately paused by the Flutter fix, so it waits for a manual retry after
deployment. An eligible customer should now see the real zero-point wallet and
empty history. No browser session was operated or password requested during this
deployment. Hosted browser/PostgREST behavior remains to be confirmed in the app.

Automatic earning, redemption and manual corrections remain disabled. No real
reward transactions or rates were generated. Hardware, AI and weight calibration
remain untested and require their later integration phases.
