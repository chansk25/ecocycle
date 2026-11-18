# Reward rule card actions — applied 18 November 2026

The owner requested pencil and three-dot controls matching the Smart Bin cards,
deactivation inside Edit, and Delete rule in the three-dot menu.

## User interface

- The pencil opens Edit rule. Published/Inactive badges and points remain visible
  on each card; the large Edit/Deactivate buttons are removed.
- Edit contains a Rule status panel with **Deactivate rule** or **Publish rule**.
  It opens one shared confirmation before changing status. It does not save
  unsaved point edits; the confirmation explicitly warns when those are discarded.
- The three-dot menu contains **Delete rule**, opening one shared confirmation.
  Successful/failed actions use the agreed centered result dialogs and titles.
- Delete removes the logical rule from the current list and stops future awards.
  Existing disposal records, ledger rule references and earned/spent points stay
  intact. No physical rule row is removed. Old revisions cannot reappear in the
  current list or be republished after their logical rule was deleted.

## Data contract

Compared Project 1 section 4.2.2 and the existing data contract: all original
reward/QR/disposal attributes and all 17 approved rule attributes remain.
One additional nullable timestamp was reported to and approved by the owner:

| Entity attribute | Dart property | Meaning |
| --- | --- | --- |
| `reward_rule.deleted_at timestamptz NULL` | `RewardRule.deletedAt` | NULL means not marked deleted; a timestamp marks a deleted logical rule. |

This makes 18 stored/model rule attributes. Complete typed optimistic snapshots
include the timestamp; older responses without it parse as null. A new CHECK
requires a marked row to be inactive with a finite timestamp. Only the latest
revision receives the marker. All published revisions for that key are stopped,
and the latest-only query considers the marker before filtering so older rows
cannot reappear. The existing immutability trigger protects every other field,
retains rule rows and prevents restoring/changing a deleted row through old APIs.
An administrator may create an independent replacement rule with a different key.

## SQL scope and safety

`supabase/reward_rule_delete_20261117.sql` was prepared during the 17–18 November
work session and was applied on 18 November 2026 after separate owner approval. It adds the
timestamp/CHECK, replaces five existing functions (immutability guard, rule
creation, latest-list read, simple save and publication) and adds one admin-only
`admin_delete_reward_rule(uuid,jsonb)` endpoint. Expected predecessor body hashes
must match. Existing grants stay intact; the new endpoint is authenticated-only
and requires an active admin. Direct app table writes remain denied.

Deletion uses the existing reward/publication lock ordering, validates the
complete current snapshot and latest revision, deactivates published revisions,
sets the deletion timestamp and appends an audit entry atomically. Exact retries
are no-ops, while stale/forged snapshots fail without deactivating another rule.
Legacy create/publication calls cannot revive a deleted key. Rule values, point
calculations, rewards and all other modules retain their existing behavior.

Installation adds only NULL deletion metadata to existing rows; it deletes,
deactivates or republishes no existing rules, awards no points, changes no demo
access and deploys no Edge Functions. No existing rates are altered.

## Validation

- 85 focused Flutter/render checks passed, covering icon/menu controls, delete
  confirmation/cancellation/failure, deactivation inside Edit, unsaved-change
  warnings, complete 18-attribute snapshots, reward/voucher/demo regressions.
- 284 disposable local PostgreSQL scenarios passed, including 17 deletion cases:
  retained real demo disposal/ledger/wallet evidence, no new awards after delete,
  stale snapshots, retry safety, no old-revision resurfacing/reactivation,
  physical-delete protection, inactive/non-admin access and read-only verifiers.
- Flutter analysis passed. Light/dark desktop and mobile layouts, the menu and
  the actual production edit dialog were rendered and visually inspected.
- Backend-enforced read-only preflight found the expected five installed function
  bodies, 17 rule columns, four existing rule records and no deletion markers.
  No live mutation has been performed for this revision. Physical hardware and
  separate-connection contention are outside these local checks.

Previews:
[cards](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-rule-actions-2026-11-18/rules-desktop-light.png),
[edit](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-rule-actions-2026-11-18/rule-edit-light.png),
[menu](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-rule-actions-2026-11-18/rule-delete-menu.png).

Use `tool/qa/reward_rule_delete_verify.sql` and
`tool/qa/reward_rule_delete_roles.sql` for backend-enforced read-only deployment
checks. [Preflight evidence](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-rule-delete-2026-11-18/read-only-preflight.json).

After explicit approval, only the pinned SQL was installed. Live read-only
postchecks passed: all six target bodies match the approved source, access checks
passed, the eighteenth nullable timestamp is installed, and existing rule fields,
rates, audits, wallets/ledger/profile points, disposal/QR history, bins/devices,
demo permissions, other functions/columns and prior constraints are unchanged.
No existing rule was deleted/deactivated or used for a live test during deployment.

[Deployment verification](F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-rule-delete-2026-11-18/verification-summary.json).

Applied SQL SHA256:
`C75E7FACA70F0286DCC723E26A3F41A571091FAEDD8C237FFD7BDB0F2641099F`.
