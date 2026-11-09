# Tier and voucher deployment — 5 November 2026

Record finalized 6 November 2026 (Asia/Kuala_Lumpur). The owner approved both
reviewed migrations and deployment of only `marketplace-checkout`. Target: linked
ecoCycle project `knhzluuoldxpvipzdmdr`. No offers were created/published, no points
were added/deducted, and no payment session or charge was initiated.

## Applied and deployed

| Artifact | Result |
| --- | --- |
| `reward_tiers_20261105.sql` | Applied successfully |
| `reward_vouchers_20261105.sql` | Applied successfully after tiers |
| `marketplace-checkout` | ACTIVE, version 8 → 9, `verify_jwt=true` retained |
| Other eight Edge Functions | Versions, bundle hashes and JWT settings unchanged |

Migration SHA-256 values:

- Tiers: `B6BFCED0E8C05042529A73C7AA3FBB630D11D1AB46FAA59B77586CD541D0B0C7`
- Vouchers: `5FFCCC18FA2312B876ABF0DE7DA1880A84B455C6166274028E6B2E35D0A59010`

Only `functions deploy marketplace-checkout --use-api` was used. No deploy-all,
prune, `db push`, replay of earlier migrations, credential changes, commit or push.
Required secret names were checked without printing their values; keys remain
server-side environment variables.

## Verification

- Two wallets, both Basic, total points zero; no reward transactions, offers,
  active offers, redemptions or reservations.
- Zero wallet/profile/ledger reconciliation errors.
- All eight existing checkouts and six orders backfilled with original subtotals
  and zero discount. Original row contents, excluding new fields, match their
  pre-deployment checksums exactly. Existing Marketplace function bodies match.
- Voucher RLS enabled, no direct app/service-role table access and no private
  function EXECUTE grants to those roles. The checkout voucher RPC is service-only.
- Rollback-only database role checks passed: customer catalogue/owned reads,
  customer publication denied, admin catalogue read and anonymous denial.
  One management-API transport error required retrying that verification only;
  no migrations were repeated.
- Deployed POST without authentication: 401; with invalid bearer token: 401.
- Fixture tests rerun before rollout: 31 SQL and six checkout handler tests passed.
  Previous full Flutter suite: 397 passed; native concurrency suite: 11 passed.

Preservation fingerprints (before = after):

| Check | MD5 |
| --- | --- |
| Original checkout rows | `2f3b50baf56b06ea2860b4e845c8e096` |
| Original order rows | `1313f400be4b6d160eee3dd4b4d0c153` |
| Existing Marketplace functions, excluding new hook | `a96bf7b19655ab95998e38ede127c7fd` |

Function metadata evidence: `artifacts/reward_voucher_functions_before_20261105.json`
and `artifacts/reward_voucher_functions_after_20261105.json`.
SQL checks: `tool/qa/reward_voucher_deploy_verify.sql` and
`tool/qa/reward_voucher_role_check.sql`.

## Customer follow-up and limitations

Refresh/reopen Browse rewards. The missing-backend message should disappear;
the catalogue remains empty until an administrator reviews/publishes offers at
Admin → Rewards → Voucher catalogue. Reference choices: RM5/500 points and
RM10/950 points. No sample offers were activated. Zero-point customers cannot
redeem paid-point offers.

Authenticated browser redemption and Stripe test-mode checkout/refund remain
untested. No artificial points or production payment was generated to force an
end-to-end test. Automatic earning awaits verified disposal integration;
hardware, AI and calibrated weight remain untested here.
