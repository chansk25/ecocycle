# Smart Bin points by item type — applied 17 November 2026

The owner removed load-cell/HX711 weighing from the FYP because of time and
budget limits. Each accepted item uses the points configured for its recognized
type: USB cable, phone charger, wired earphones or computer mouse. No weighing
device or weight input is required. A USB cable rule with 10 base points gives
10 points for one accepted cable; different types can have different rules.
Existing campaign bonuses and maximum-points limits still apply:

`points = min(max_points, base_points + eligible_campaign_bonus)`

Rejected, pending or unclassified deposits earn no points. The future hardware
flow remains QR authorization → deposit detection → camera recognition →
accept/reject → item rule → normal wallet. Recognition and the trusted hardware
acceptance adapter still need integration; this update does not claim either is
implemented or tested. Fill sensors, connection checks and QR checks are intact.

## Changes

- Customer demo no longer asks for test weight or displays old weight metadata.
  Its RPC omits weight and saves normal disposal/QR records and wallet credits,
  still labelled Demo. A transient `reward_basis=item_type` response marker
  blocks old backend versions until the correction is installed.
- Admin Smart Bin rules show **Points per accepted item**, without a kg rate
  field. Creating/copying a Smart Bin rule saves the shared rate as zero; the
  server enforces zero even when an old client supplies another value.
- The reward core ignores weight for Smart Bin, including older nonzero rules.
  New Smart Bin ledger entries and private demo receipts contain no weight
  inputs/components. Old receipts and financial history remain unchanged;
  matching legacy retries remain safe and cannot produce a second award.
- Home Collection/Marketplace behavior and their shared attributes remain.

## Data contract and deployment

Compared original extracted Project 1 section 4.2.2 tables with the data contract:
six original QR attributes, seven disposal attributes, five account attributes
and seven transaction attributes remain, including the approved `bin_id` →
`bin_code` mapping. Weight is not an original disposal attribute. Previously
added `reward_rule.weight_points_per_kg` and Dart `weightPointsPerKg` remain for
other modules/history. No tables, columns, constraints or entity attributes are
introduced or removed. The response marker is transient, not a column.

Approved `supabase/smart_bin_item_type_rewards_20261117.sql` replaces exactly
four functions: private earn calculation, admin rule creation, connected demo
read and demo action. Expected predecessor hashes must match before replacement.
Existing signatures/grants stay secure. Compatibility weight parameters remain
but Smart Bin actions neither require nor use/store them. App roles still cannot
invoke the private earn function.

Installation changes no records, historical rules/earnings, balances, approvals,
switches or hardware functions, and publishes/seeds no rates. No Edge Functions
are deployed. The owner separately approved this exact file, and it was applied
on 17 November 2026. Use
`tool/qa/smart_bin_item_type_rewards_verify.sql` for backend-enforced read-only
pre/post data, rules, schema, constraints, functions and access fingerprints.

## Validation

Disposable PostgreSQL cases cover all item categories without weight, injected
legacy weight, existing nonzero rates, exact retries, old receipt/ledger
compatibility, campaign/cap rules, rejection, missing rules, normal admin lists,
wallet/voucher redemption and Home Collection regression. Flutter checks cover
no weight field/RPC argument, backend installation gating, copied Smart Bin rules
saving zero rate and the Home Collection editor retaining its shared rate.
Final checks passed: **84 focused Flutter tests**, **237 disposable local
PostgreSQL scenarios** (20 new item-type cases) and Flutter analysis. No live
points or demo records were generated. The backend-enforced read-only live
preflight found all four expected predecessor hashes, six bins (one archived),
three QR rows, one disposal and zero active Smart Bin rules. Existing owner test
records are retained. Physical recognition and separate-connection concurrency
are outside these local checks.

[Read-only preflight](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-item-type-rewards-2026-11-17/read-only-preflight.json).

Live postchecks passed: all four installed function bodies match the approved
source and their grants remain secure. Role checks passed. Pre/post fingerprints
match for all reviewed stored data, rules, balances, columns, constraints,
policies, approvals and all other functions. No live test attempts or earnings
were created. There were zero active Smart Bin rules immediately after that
installation. The owner subsequently delegated the amounts and requested saving
them: [four initial rates are now published](smart_bin_item_type_rates_20261117.md).

[Deployment verification](F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-item-type-rewards-2026-11-17/verification-summary.json).

Applied SQL SHA256:
`5FF9A2579C5A96162C59121D24518174A073958D69D0201119DF1BD297596A77`.
