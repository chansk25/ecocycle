# On-site price and photo review — 16 November 2026

## Apply

Run `onsite_appraisal_20261116.sql` in the existing project's SQL Editor,
after the existing collection, security, timetable/planning and
`appraisal_image_check.sql` updates. It is transactional and rerunnable.
Do not rerun the legacy `schema.sql`. Update the app together with this migration:
the old inspection submit RPC deliberately refuses submissions that omit the
new reconciliation fields. No Edge Function, API key, new Storage bucket or
new model download is needed. The owner reported successful execution on
16 November; authenticated hosted verification is recorded separately in QA.
Then apply `collection_price_approval_20261116.sql`. For the November 26 app, apply `screen_scratches_20261126.sql` after the approval migration. Both files and the
FYP Segamat schedule were applied to the hosted project on 16 November 2026.
Do not rerun the older file by itself, as it would replace the approval-aware
submit function. The FYP configuration uses `segamat_demo_service_20261116.sql`
and the existing `collector_planning_cron_20261110.sql`.

## Operation

1. Customer follows the existing estimate → pickup workflow. Saving a new
   estimate also saves the reference value and all condition factors.
2. Assigned Collector starts the trip, arrives and verifies the customer's
   handover code/QR and serial number, as before.
3. Complete the inspection questions. The server calculates the suggested price
   using the saved reference and factors. Expand **Price explanation** to see
   factors and changed answers. Unfinished questions do not produce a price.
4. The final offer starts at that recommendation. A different offer requires a
   separate 10–1000 character explanation; the report remains 20–2000 characters.
5. Add the actual device's screen photo. Android reuses the existing local
   TensorFlow Lite check. A mismatch, unavailable model, unsuitable device or
   inconclusive result requires a physical inspection note. Replacing the photo
   clears the earlier note/result. Changing the screen answer recomputes the
   consistency comparison. The photo does not cause an extra price deduction.
6. **Send offer** confirms then atomically saves the report, suggested price,
   final offer, price basis, adjustment explanation and photo check. The server
   recomputes the price and rejects stale previews. The customer sees the offer,
   changed conditions, evidence and explanation in **Collection review** once
   the offer is eligible. A manual change beyond either 10% of the on-site
   recommendation or RM100 instead uses **Submit for admin approval**.
   Admin opens Home Collection > Active > Review price adjustment, checks the
   report/photo/reason, and approves or returns with a correction. Collector
   opens Revise inspected price, edits the amount/reason and resubmits. Saved
   checks/photo stay intact. Each revision gets a new version; old approvals
   cannot be applied to a newer amount. The customer sees a waiting message
   until approval, with no acceptance or rating action.
7. Only customer acceptance records the final appraisal price. Decline, payout,
   certificate, refurbishment and rating rules keep their existing workflow.
   Administrator/assigned Collector use **Inspection, price & photo** to view
   the record and their own approval/revision controls when applicable;
   customer acceptance actions are not exposed to staff.

## Historical data and limits

- No original dictionary field or previous record is deleted/renamed.
- Earlier estimates have no historical coefficient snapshot. Their review uses
  the saved reference value and current factors, explicitly labelled in the UI
  and persisted as `legacy_current_rules`. Missing reference values require
  administrator review rather than an invented price.
- Existing completed inspections remain viewable without the new nullable fields.
- The photo model is advisory and client-reported. The client hashes the exact
  submitted JPEG; SQL validates metadata, ownership, object existence and
  answer consistency, but does not attest image pixels or run server inference.
- On Android the booking category selects the phone or tablet model. A scratches result preserves light or heavy scratches, maps flawless to light and cracked to heavy, and preserves display failure. The quoted grade and the original answer are recorded separately. Web/iOS use the questionnaire. An uncertain result prompts a physical check. Tablet scratch performance awaits independent validation.
- Numeric battery health is recorded as evidence. The selected battery condition
  controls pricing; numeric health does not apply another deduction.
- The preview checksum prevents stale submissions; it is not an access token.
  RPC authorization still checks the active role, assignment, arrival and handover.
- Storage uses the existing private `ecocycle-pickup-proofs` bucket and policies.
  Transport uncertainty preserves a possibly committed image. Review the task
  before retrying after an interrupted response.

## Data Dictionary

See the **On-site appraisal and photo review — 16 November 2026** section in
`data_dictionary_contract.md` for every new attribute and RPC. The earlier
complete Word/JSON dictionary snapshot is dated and is not regenerated by this
migration; copy these additions into the FYP2 dictionary when updating the report.

## Checks

`node tool/qa/onsite_appraisal_test.mjs` loads all current dependent modules into
a disposable database, applies the migration twice and verifies pricing, atomic
save, historical records, permissions and customer acceptance. It does not write
hosted data. `flutter test test/onsite_appraisal_flow_test.dart` exercises real
widgets with synthetic service/model results; it does not measure AI accuracy.
