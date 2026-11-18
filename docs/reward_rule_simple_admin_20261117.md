# Simple Smart Bin reward rules — applied 17 November 2026

The owner requested a simpler Smart Bin form, removal of cap/campaign/date
fields, rule wording instead of version wording, and editing existing rules
instead of a Copy to new version action.

## Admin behavior

**18 November page styling:** customer wallets remain on Rewards. The page now
uses the shared AdminHeader, 1240px content width, admin padding, info icon and
compact catalogue action used by the Smart Bins page. Wallet cards use the same
rounded surfaces, wallet icons, level badges and mint balance panels as the
other admin cards. Tapping the card still opens its existing history. Mobile
and enlarged-text layouts stack the balance below the customer identity. This
changes presentation only; no data, wallet policy or persistence code changed.
The 38 existing reward-page checks and one four-layout render check passed;
Flutter analysis is clean. [Page preview](F:/StudioProjects1/EcoCycle_Local_Artifacts/admin-rewards-wallets-2026-11-18/rewards-desktop-light.png).

**18 November form simplification:** Smart Bin forms now hide the internal rule
key and generate it automatically for new rules; existing keys remain unchanged
on edit. Smart Bin Edit also hides its fixed reward source, leaving Item type,
Points per accepted item and Rule status. Other shared source forms retain their
existing fields. This uses the installed save API and requires no SQL change.
The 46 focused UI/store/render checks and Flutter analysis passed. Preview:
[simplified Edit](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-rule-hidden-key-2026-11-18/rule-edit-light.png).

- **New rule** opens a form with reward source, rule key, item type and points
  per accepted item. Smart Bin has no weight, cap, campaign or date controls.
  It starts inactive and becomes usable when published.
- **Edit rule** loads the selected rule. Its identifying source/key/item type
  remain fixed; the admin can change its points and **Save changes**. Saving an
  already published rule asks one confirmation and applies the new points to
  future rewards immediately. Saving an inactive rule leaves it inactive.
- **Publish** starts a Smart Bin rule immediately using server time, without
  scheduling input. **Deactivate** stops future use. Prior awards are unchanged.
- Rule cards omit revision numbers, hidden cap/campaign/date details and the
  Copy action. Shared confirmation and success/failure dialogs are used.
- Home Collection/Marketplace retain their advanced rates/scheduling fields;
  their existing calculation behavior is not simplified by this Smart Bin change.

## Preserving earlier awards

The rule-card presentation was subsequently redesigned with item-specific icons,
readable item names, prominent points panels, Published/Inactive badges and
compact Edit/Deactivate/Publish buttons. Wide screens use a horizontal layout;
narrow or enlarged-text layouts stack the content and wrap the buttons. The
existing action callbacks and advanced shared-source details are retained.
This is a Flutter-only presentation update with no SQL or rate changes.
The 34 existing reward-page checks and one four-layout preview render passed,
and Flutter analysis is clean. Production widgets were visually reviewed in
light, dark, mobile and 320px enlarged-text layouts; previews are outside the repo:
[light desktop preview](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-rule-cards-2026-11-17/rules-desktop-light.png).

The admin edits the same logical rule identified by its immutable `rule_key`.
Internally, changes retain the old `reward_rule` row and create the next stored
revision atomically. Existing ledger entries keep their original `rule_id`,
amount and calculation snapshot. The new admin list shows only the latest row
per key, so editing does not add duplicate rule cards. An unchanged save is a
no-op. This reuses the existing immutable-rule guard; it never disables it.

Each edit/publication includes the complete 17-attribute expected rule snapshot.
The server compares its typed values, checks the latest revision and rejects a
stale request. Global reward/publication locks use existing lock ordering.
Conflicting publication rolls back the entire edit, including deactivation.
New keys must be unique; an existing key must be edited rather than copied.

For Smart Bin, the server derives a cap equal to points (minimum 1 for the
existing positive-cap constraint when base points are zero), zero weight/bonus,
null campaign/end dates and server start time. No hidden values are trusted from
the client. The points formula remains fixed per accepted item. Original and
shared attributes remain in the database and complete Dart models.

## Contract and deployment

Checked the original extracted Project 1 section 4.2.2 QR/disposal/reward tables
against `supabase/data_dictionary_contract.md`; no original or approved attribute
is omitted, renamed or added. `RewardRule.toMap()` serializes all 17 existing
attributes for concurrency checking; it adds no fields or entity. Page/form
selection, confirmations and the expected snapshot are transient request state.

Approved `supabase/reward_rule_simple_admin_20261117.sql` adds only three
admin-only SECURITY DEFINER functions with empty search paths:

- `admin_list_reward_rules(timestamptz, uuid, integer)`
- `admin_save_reward_rule(jsonb, uuid, jsonb)`
- `admin_change_reward_rule_state(uuid, boolean, jsonb)`

It retains all existing functions, triggers, tables, policies and data. Dependency
hashes must match the deployed create/publication/immutability functions or the
installation aborts. App grants are authenticated-only with an active-admin
check; anonymous, customer, collector, inactive/missing and service-role calls
are denied. Installation saves/publishes/edits no rules, creates no disposals or
ledger entries, changes no balances or demo permissions, and deploys no Edge
Functions. The owner separately approved this exact file, and it was applied
to linked ecoCycle Supabase on 17 November 2026.

## Checks

- 79 focused Flutter tests passed, including simple create/edit forms, no hidden
  inputs, complete expected snapshots, one active-edit confirmation, cancellation,
  error notices, account changes and narrow dark-screen layout.
- Flutter analysis passed with no issues.
- 267 disposable local PostgreSQL scenarios passed, including 21 new simple-rule
  cases. A real connected-demo fixture earns 10 points before an edit and 25 on
  the next disposal, retaining both original ledger amounts and rule links.
- Stale edits, concurrent-change checks, duplicate keys, source/type changes,
  invalid values, overlap rollback, inactive accounts, grants, latest-only paging,
  no-op saves and Home Collection regression are covered.
- Backend-enforced read-only live preflight confirmed all dependency hashes and
  all four current published rates (10/15/20/20); none of the new APIs is installed
  yet. No live data was changed. Native connection contention and physical
  hardware are outside these local checks.

Use `tool/qa/reward_rule_simple_admin_verify.sql` for read-only source/data
fingerprints and `tool/qa/reward_rule_simple_admin_roles.sql` for read-only
post-installation role checks without successful writes.

[Read-only preflight](F:/StudioProjects1/EcoCycle_Local_Artifacts/simple-reward-rules-2026-11-17/read-only-preflight.json).

Read-only post-installation checks passed: all three installed bodies match the
approved source, secure grants and role checks passed, and all pre/post rule,
audit, wallet, ledger/profile-points, disposal/QR, device/bin, demo permissions,
table-column and other-function fingerprints match. No live rule edits,
publication changes, rewards or test disposals were made during deployment.

[Deployment verification](F:/StudioProjects1/EcoCycle_Local_Artifacts/simple-reward-rules-2026-11-17/verification-summary.json).

Applied SQL SHA256:
`36F0597E2FBEB8CEC44AB15DC3F32D8BEAD1EEA630478173E462A6A53D5D0E8C`.

## Rewards page sections — 18 November 2026

The rule guidance now appears directly beneath the Reward rules heading.
Customer wallets remain on Rewards in a shared directory panel with customer,
level and balance columns; narrow screens stack each row. Selecting a customer
still opens the existing wallet history. Wallet balances use plain text to
distinguish them from the highlighted points on reward-rule cards.

The voucher catalogue is embedded beneath the rules. Admins can view offers,
expand terms, create inactive vouchers and confirm publishing/deactivation
without leaving Rewards. The standalone catalogue widget reuses the same UI.
Page refresh also reloads offers. Existing offer RPCs, validation, pagination,
account-change guards and issued-voucher behavior are retained.

This update changes no database attributes, model attributes, rates or balances.
The injectable admin offer interface exposes the existing read/create/publish
operations; it introduces no persistence contract or SQL migration.

Validation: 53 focused Flutter checks including the production-widget preview
passed; Flutter analysis reported no issues. Light, dark, mobile and enlarged-text
layouts were rendered using isolated fixtures, with no live voucher changes.

[Desktop preview](F:/StudioProjects1/EcoCycle_Local_Artifacts/admin-rewards-sections-2026-11-18/rewards-desktop-light.png)
and [mobile preview](F:/StudioProjects1/EcoCycle_Local_Artifacts/admin-rewards-sections-2026-11-18/rewards-mobile-dark.png).
