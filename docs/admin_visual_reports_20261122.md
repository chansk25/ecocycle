# Visual Reports & Audit — 22 November 2026

The existing admin page now separates Visual reports, Export data and Audit
trail. It reuses the installed collection/Marketplace and Smart Bin reporting
functions. No live SQL, schema change or new reporting dependency is required.

## Chart variety update

The on-screen report now selects a visual form for each question:

| Information | Display | Reason |
| --- | --- | --- |
| Pickup booking outcomes | Donut with labelled counts and shares | Outcomes are parts of the same booking cohort |
| Customer payments and refunds | Vertical columns on a shared zero baseline | Compares two monetary amounts without presenting them as parts of a whole |
| Collection payout stages | Three coloured amount tiles | Period totals and current outstanding amounts remain separately labelled |
| Service quality | Activity tiles and fractional star ratings | Separates activity counts from average ratings; missing feedback remains distinct |
| Disposal outcomes | Donut with a direct legend | Shows the distribution without repeating the same horizontal bars |
| Item type ranking | Horizontal bars | Long item names remain readable and ranked |
| Current bin status | Coloured status tiles with icons | Makes each current status easy to identify |
| Real and demo records | Two totals and a 100% split strip | These two sources partition the same disposal population |
| Reward point movement | Vertical columns | Compares the four ledger amounts without inventing a redemption percentage |

Axes start at zero, count ticks remain integral, and small monetary values keep
their cents. Full values are printed alongside the charts and do not depend on
hover or colour alone. Narrow layouts and enlarged text stack the content;
empty populations show an explicit message without invented percentages.
No time series is fabricated from summary-only data. The existing printable PDF
retains its print-oriented charts and the same underlying figures and definitions.

This update changes presentation only. All existing models, report APIs, dates,
CSV columns, calculations and audit behaviour remain. The five new chart checks
cover shared baselines, proportional segment widths, empty data, missing ratings
and narrow screens with enlarged text. The new rendered samples are under
`F:/StudioProjects1/EcoCycle_Local_Artifacts/report-chart-variety-2026-11-22/`.

## What the report explains

- Collection & Marketplace: booking status distribution, collections completed,
  payments versus refunds, collection payouts and service feedback.
- Smart Bins: accepted/rejected/pending/reviewed outcomes, frequently recorded
  item types, real versus demo records, and current bin availability.
- Rewards: points earned, redeemed, reversed and returned, vouchers issued and
  used, and the current wallet balance snapshot.

Charts print their values directly and include plain-language explanations.
Light/dark themes, stacked mobile layouts and enlarged text are supported.
The report can be downloaded as an aggregate PDF for a presentation. Existing
CSV exports and their columns remain available in Export data.

## Calculation and date definitions

The selected period uses inclusive Malaysia calendar dates. Booking status is
the current status of bookings created in the period; its completion percentage
is completed bookings divided by that same cohort. Collections completed is a
separate event-date count and must not be used as that percentage's numerator.

Disposal acceptance is accepted / (accepted + rejected). Pending and reviewed
records are excluded. If there are no decided records, no percentage is shown.
Item charts include all recorded outcomes and demo attempts. The top eight
types are shown; remaining types are grouped as Other item types.

Payments use payment date; refunds use refund date and can concern older orders.
Their difference is cash movement before costs, not profit. Negative movement
is explained. Accepted buyback offers, paid payouts and current outstanding
payouts are labelled separately. Missing feedback is No feedback, not zero.

Points use ledger transaction dates. Earned and redeemed totals do not represent
a redemption rate because they need not concern the same activity. Voucher
issue dates and use dates also represent different cohorts. Inventory,
connection, outstanding payouts and wallet balances are current snapshots,
independent of the selected period. No date trends, weight, carbon savings or
unavailable business measures are invented.

Demo records are identified and are not claimed as real recycling impact.
QR activity is authorization activity, not a confirmed disposal. Full/nearly
full bins should have their clearance status reviewed before another task is
assigned; the reporting summary alone cannot prove that no task exists.

## Audit and access

The audit view shows the latest 300 actions independently of the report period.
Search and category filters operate on those loaded entries. Opening an entry
shows the actor, role, time, action, record type and reference. It does not
change records. Search does not claim to cover the entire historical audit.

Read/export operations discard responses after an account change. PDF downloads
capture both summary futures and the selected period before awaiting them;
changing the period during generation cannot mix the dates and summaries.
CSV and PDF output retains the existing document download mechanism.

## Data contract

Checked the Project 1 section 4.2.2 mappings in the data dictionary contract.
All existing entity/model attributes and persistence mappings are retained.
This change adds presentation widgets, calculations and an aggregate PDF only.
It adds no persisted entity, attribute, table, column or RPC. No database
approval is necessary because no live database change is made.

## Validation

Tests cover cohort denominators, undecided/empty outcomes, negative cash
movement, PDF output with empty and long-label item data, captured filenames,
audit search/details, partial failures, all existing CSV exports, and narrow
light/dark layouts with enlarged text. The sample PDF is generated by the
production Dart exporter and rendered for visual review.

The preview generator is `tool/qa/visual_reports_preview_test.dart`. All sample
screenshots, PDFs and renders use fictional fixtures and are stored outside
the repository under
`F:/StudioProjects1/EcoCycle_Local_Artifacts/visual-reports-2026-11-22/`.
