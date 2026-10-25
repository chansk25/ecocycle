# EcoCycle Supabase Setup

## FYP2 authentication

The app is configured for the new Supabase project
`https://knhzluuoldxpvipzdmdr.supabase.co`. The project URL and public
publishable key are in `lib/src/config/supabase_config.dart`. These values can be
overridden with `--dart-define=SUPABASE_URL=...` and
`--dart-define=SUPABASE_PUBLISHABLE_KEY=...`. Never put a service-role key or
database password in the Flutter app.

1. Open the new Supabase project, then SQL Editor.
2. Run `auth_setup.sql`. This provisions authentication data only, preserves
   existing accounts, and fills missing profiles for accounts created earlier.
   For bookings and bins, run the original `schema.sql` first if necessary,
   then run `auth_setup.sql` last so the stronger profile rules remain applied.
3. In Authentication > Sign In / Providers > Email, enable Email and Confirm email.
4. Set minimum password length to 8, require letters and numbers, and set Email
   OTP expiration to 600 seconds. Align server password requirements with the app.
5. In Authentication > Emails > Templates, replace Confirm sign up with
   `templates/confirm_signup.html` and Reset password with
   `templates/reset_password.html`. Both templates must contain `{{ .Token }}`.
   The app accepts numeric OTPs of 6 to 8 digits to accommodate project settings.
6. Configure custom SMTP under Authentication > Emails. Supply the SMTP host,
   port, username, password, sender address, and sender name directly in the
   dashboard. The built-in mail service only delivers to project team members
   and has restrictive send limits. Verify the sending address/domain with the
   email provider before testing other addresses.
7. Test signup, email verification, login, logout, restart/session restoration,
   password recovery, invalid/expired OTP, resending, and login with the new
   password. Set up rate limits before a public release.

**Staying signed in.** There is no Remember me box: like most mobile apps,
EcoCycle keeps the phone signed in while it is used. Every launch, return to
the app and page load restarts the idle window; after no use for **30 days**
(customers and collectors) or **7 days** (admins) the app signs out and says
why. The last email used is filled in on the login screen. This is enforced
by the app on the device; Supabase itself keeps refresh tokens valid until
sign-out unless session time-boxing is configured on a paid plan.

## Customer profile and pickup address

After `auth_setup.sql`, run `profile_setup.sql` in the same project's SQL
Editor. It adds the `customer` table from Project 1 section 4.2.2, backfills
existing customer accounts, and creates new customer records automatically
after registration. The mobile app reads the non-secret User/Customer fields,
allows changes to name and phone, and stores the pickup address, preferred
contact and selected map point. `set_customer_pickup_address` saves both
`profiles.address` and `customer.default_address` in one transaction.

The dictionary mapping and all 20 required entity attribute lists are in
`data_dictionary_contract.md`. The only new customer attributes here are
`pickup_lat` and `pickup_lng`; `customer_status` defaults to `active` for newly
created customer records. Password hashes remain managed by Supabase Auth.

To verify, register or log in as a customer, open either subsystem's Me tab,
edit personal details, add an address and choose a map point, then reopen Me.
Repeat with a second account to confirm that profiles do not cross over.

## Profile photos

Run `avatar_setup.sql` after `profile_setup.sql`. This adds the new
`profiles.avatar_path` attribute and a private `ecocycle-avatars` Storage
bucket. Each customer may upload, view and delete PNG files only within their
own user-ID folder. The mobile app stores the Storage path in the profile and
uses a short-lived signed URL for display. Photos can be selected from the
gallery or camera, cropped and resized, replaced or removed. The added
`avatar_path` attribute is outside the Project 1 section 4.2.2 `User` table;
none of the original attributes are removed.

## AI-Based Price Appraisal (self-developed rule-based prototype)

After `auth_setup.sql` and `profile_setup.sql`, run these files in the **same**
Supabase project's SQL Editor, in this order:

1. `appraisal_setup.sql` creates the catalog, versioned A-D rules, the complete
   Project 1 `e_waste_item` and `price_appraisal` entities, private photo bucket,
   RLS and an authenticated, server-side appraisal RPC.
2. `appraisal_catalog_seed.sql` loads 2,714 phone/tablet configurations (2,253
   smartphones and 461 tablets). The October 2026 iTworld trade-in credit
   ceilings are **reference anchors only**, not cash offers. The seed is
   repeatable and does not reactivate models that were deactivated later.
3. `appraisal_v2.sql` adds the guided-condition quote endpoint. If the first
   two files were run previously, run only this file.
4. `appraisal_all_estimates.sql` installs the per-answer pricing rules and
   reprices existing, unconfirmed V2 quotes. If the first three files have
   already run, run **only this file**. It also supersedes the older optional
   `appraisal_quote_fix.sql`; do not rerun that older file afterward.
5. `appraisal_preview.sql` adds the read-only quote endpoint. If the earlier
   appraisal files are already installed, run **only this new file**.
6. `appraisal_answers_fix.sql` makes a saved estimate equal its preview. The
   save path used to store "basic functions OK" as false whenever fingerprint,
   cameras or any fault failed, so those faults were charged twice. Run it
   after the files above; it is safe to re-run. Existing saved estimates are
   left as they are (the original answer cannot be recovered); they expire
   after 7 days and final prices are set at inspection.

The guided flow selects category, brand, model and capacity, then asks about
activation lock, screen, body, biometric unlock, main functions, cameras,
battery and faults. Every valid combination receives an indicative RM amount:
model reference multiplied by the selected factors, rounded to RM1. The
factors are FYP assumptions, **not** CompAsia's unpublished quote schedule.

| Condition | Answer and retained reference factor |
| --- | --- |
| Account unlocked | Yes 100%; No 6% |
| Screen | Flawless 100%; light scratches 96%; heavy scratches 85%; cracked 62%; not working 40% |
| Body | Flawless 100%; light scratches 98%; heavy scratches 88%; dented 78%; cracked 68% |
| Battery | Healthy 100%; reduced 90%; weak 75% |
| Fingerprint / face unlock | Works 100%; fails 83% |
| Sound, buttons, Wi-Fi, Bluetooth | Work 100%; fail 72% |
| Cameras | Work 100%; fail 82% |
| Issues | None of these 100%; swollen battery 55%; liquid damage 55%; no power 28%; non-genuine parts 87%; rooted/jailbroken 80% |

Selected factors multiply rather than add; the minimum combined factor is 3%
of the reference value. If a device does not power on, untestable camera,
biometric and core-function answers are not deducted again, and a screen marked
"not working" is not double-counted. If the battery is swollen, its separate
battery-health factor is not deducted again. For example, the catalog's
iPhone 16e 512GB reference is RM1,370. Light body scratches, reduced battery
and liquid damage give RM1,370 x 0.98 x 0.90 x 0.55 = **RM665** after rounding.

The first quote is a server-calculated preview and creates no database row or
photo upload. Selecting **Continue to pickup details** saves the device and
quote: the amount goes into `price_appraisal.estimated_price`, the answers into
`condition_answers`, and each factor into `calculation_breakdown`.
`appraisal_condition_rule` holds the editable factors for rule version 2.
An account-locked device still receives an indicative amount, but it must be
unlocked and ownership verified before any purchase. Swollen batteries need
special handling. These warnings do not change the final-price workflow:
physical inspection may change or reject the offer; an admin later records
`final_price`. Marketplace resale pricing remains separate. No external
AI/valuation API or key is used.

Optional photos are stored as JPEG objects in the private `ecocycle-appraisals`
bucket under the authenticated user's ID. `e_waste_item.image_url` holds the
stable object path. The reference catalog is readable by active customers but
cannot be changed by the mobile client. Device and appraisal records can be
read only by their owner or an active admin. The privileged pricing function
lives in a non-exposed `private` schema; the public RPC is an invoker wrapper.
Never put a service-role key in Flutter.

To verify: run the five SQL files listed above, sign in as a customer, open
the central Book action and preview normal, liquid-damaged, locked and unpowered
devices. Each must show an RM amount. Leaving without continuing must leave
Recent estimates and Activity unchanged. Continue to pickup details for one
device and confirm that the saved `appraisal_status` is `estimated` and the
breakdown contains `condition_factors_v2`. Check a second account cannot read
the first account's records or photos. Market remains separate.

To remove older quotes created before preview mode, review and run
`cleanup_unbooked_appraisals.sql` for a specific login email. The script keeps
all items with any booking or confirmed/rejected appraisal; it does not remove
Storage photos automatically.

## Booking and appointment

After the appraisal files above, run `booking_setup.sql` in the same Supabase
project. This creates `booking_appointment` with all eight Project 1 section
4.2.2 attributes, customer-only RLS, customer booking/cancellation/reschedule
RPCs, and Realtime publication membership. The initial booking migration adds
no extra booking columns; the later live-tracking migration adds a per-booking
map point. The old prototype `bookings` table is not used by this flow.

The customer navigation is Home, Market, central Book, Activity, Me. In Book,
the customer selects a device, answers condition questions, previews an
indicative RM quote, then saves it by continuing to pickup details. The customer
enters a pickup address and requests a date and two-hour slot. The slot starts
as `pending` and requires staff confirmation. Activity
shows quotes and live booking-status updates, and permits cancellation or
rescheduling before assignment. The quote is provisional; staff inspection
sets `price_appraisal.final_price` later. The Home Collection setup below
adds collector assignment and status updates; the live-tracking setup below
adds the map point and GPS sharing.

Verify with two customer accounts: create a quote and booking as the first,
confirm it appears in Activity after reopening the app, reschedule and cancel,
then confirm the second account cannot see or change the first account's
booking. Try booking the same item twice and booking without a quote; both
must be rejected by Supabase.

## Home Collection Management

Run `home_collection_setup.sql` **after** `booking_setup.sql`. The migration
creates `admin`, `collector`, and `pickup_task` with every attribute from
Project 1 section 4.2.2, a private JPEG-only `ecocycle-pickup-proofs` bucket,
role-restricted RLS, workflow RPCs, and Realtime publication for tasks. It
adds no columns to those three entities. Re-running the migration preserves
existing records.

Registration remains customer-only. In Authentication > Users, create and
confirm `admin@ecocycle.com` and `chansoonkit1225@gmail.com`. Then run
`home_collection_staff_roles.sql` in the SQL Editor. The migration automatically creates
the matching `admin` and `collector` row when `profiles.role` changes, and
backfills staff already promoted. Never put a service-role key in Flutter.

The Collector signs in through Staff, opens **Me**, enters a vehicle number
and assigned area, and enables availability. The Admin signs in through
Staff and opens **Home Collection**. Admin confirms a pending booking,
assigns an available Collector, and may reassign only before the journey
starts. The original photo-only completion flow in this script is superseded
by `onsite_collection_setup.sql` below. Run the migrations in order; do not
re-run this older script after the on-site migration.

The Home Collection migration alone provides status, not GPS tracking or road
navigation. The separate live-tracking migration below adds foreground GPS
sharing. The old Collector mock Map/Scan tabs were removed rather than
showing false route or OTP data. Other Admin modules may still show prototype
content.

To verify, create a customer quote and booking, promote distinct staff
accounts, configure Collector Me, confirm and assign from Admin, then advance
the assigned task as Collector. Check that customer Activity shows each
status; try to read another Collector's task or call an Admin RPC from a
Collector session and confirm both are rejected. Finally submit an on-site
report, decide on it as Customer and leave ratings. The SQL migrations must
be run in your Supabase project
before the new pages can load.

## Live pickup tracking

Run `live_tracking_setup.sql` in the **same** Supabase project's SQL Editor
after `booking_setup.sql` and `home_collection_setup.sql`. The migration is
repeatable. It preserves all Project 1 section 4.2.2 attributes and adds:

- `booking_appointment.pickup_lat`, `pickup_lng`: nullable snapshot of the
  selected pickup point. Old bookings remain valid without coordinates.
- `pickup_tracking`: one latest GPS row per Pickup_Task, with task/booking IDs,
  latitude, longitude, accuracy, sample/update timestamps and sharing flag.
  No route history is stored.

New bookings require the customer to select a map point; changing the address
clears a previously selected point. When an assigned Collector taps **Start
journey**, the app requests device Location permission, changes the task to
`en_route`, then shares the current GPS location roughly every 10 seconds.
The active Collector can pause/resume sharing. On logout, task completion or
booking cancellation, the last point is cleared. Android uses a foreground
service notification during sharing; the app does not request background
location permission. iOS is configured for When In Use only, so background
delivery is not promised. A force-closed app cannot send more positions; the
customer view marks the last update stale after 40 seconds and hides that
coordinate after two minutes. Customer table access to stale active points is
also restricted after two minutes by RLS.

Customer **Activity > Track collector** opens the map for assigned and active
pickups. Only the owning Customer, assigned Collector and Admin can read the
latest point. The customer sees the Collector and vehicle, pickup point,
status and last-update age. When both current GPS and the chosen pickup
coordinates exist with fresh GPS accuracy at most 500 metres, OSRM can show a
road route, road distance and approximate ETA. Accuracy above 100 metres is
clearly labelled as an approximate route; it is not suitable for precise turn
guidance or confirming arrival. The Customer tracking view does not provide
turn instructions or live traffic. When GPS is stale, less accurate than 500
metres, or routing fails, only location pins are shown, never a made-up
straight route. For this non-commercial FYP prototype the default is OSRM's
public demo server. Before any deployment,
configure `--dart-define=ROUTING_BASE_URL=https://your-osrm-host` and a
reliable routing backend. Route requests disclose both coordinates to that
host, which should be stated in the privacy notice. The demo server has no
uptime guarantee and restricts use to reasonable non-commercial requests
under one request per second.

Verify with two phones/accounts: create a new booking with a map point,
confirm and assign it as Admin, start the journey as Collector, and open
Activity on the matching Customer account. Watch the position update, pause
and resume, then complete the pickup. Check that the position disappears after
pause/completion and that another Customer cannot access it. Also check a
pre-migration booking without coordinates, denied Location permission, and
temporary loss of connectivity. Run this SQL before testing new booking
submissions, because the Flutter app calls its new booking RPC. Profile and
booking address pickers now offer **Use my current GPS location** and allow
moving the map pin to the actual entrance. A map coordinate is required to
save an address or create a booking. In the Collector Route tab, **Measure
route from my GPS** gives a one-time road-distance preview before starting
the journey; it does not publish that position to Supabase. In the Collector
task or Route tab, **Start journey & navigate** opens EcoCycle's full-screen
map. The app follows device GPS and displays the road polyline, remaining
distance and approximate ETA with fresh GPS accuracy up to 500 metres. At
100 metres or better it also shows the next visual turn. The Collector can
recenter, view the whole route, or refresh manually. Old guidance is hidden
if GPS becomes stale, the Collector leaves the road route, routing fails, or
the task becomes inactive. Arrival can be marked from navigation when GPS
accuracy is at most 200 metres and the reported position is within 200 metres
of the pin. Debug builds also show **Demo: mark arrival** below the normal
button. After confirmation, this skips the client-side GPS distance check but
still records `arrived` through the existing Supabase task transition. It is
hidden in release builds and must not be used as proof of physical arrival.
There is no voice guidance, lane guidance, traffic data or offline routing;
the Collector must still follow road signs. Starting a journey publishes live
device GPS to Supabase for the customer. The route and turn steps are computed
for display only and are not stored. Neither route starts from a typed
coordinate. Device readings marked as mocked are rejected in release builds;
debug builds permit simulated Android Emulator GPS for development testing.
Coordinates and a customer-confirmed map pin do not prove residence or rule
out device-level location spoofing; a production service needs address
validation and an on-site identity/handover check.

## On-site collection and customer decision

Run `onsite_collection_setup.sql` after `live_tracking_setup.sql`. It is
repeatable and retains all original Project 1 section 4.2.2 attributes. It
adds `awaiting_customer` to booking/task status checks and `cancelled` to the
task status check. It creates `pickup_inspection` and `collection_feedback`
under RLS; add these entities to the FYP2 ERD, class diagram and data
dictionary (see `data_dictionary_contract.md`).

Collector marks arrival, completes the same eight condition checks as the
customer appraisal, may record a measured battery-health percentage, writes
a 20-2000 character report, adds a private JPEG device photo and sets an RM
final buyback **offer**. The task and booking then become
`awaiting_customer`; tracking stops and no sale is recorded. Customer opens
Activity > Review final offer, reads the report and photo, and accepts or
declines with a reason. Acceptance atomically sets
`price_appraisal.final_price`, completes the booking/task and timestamps the
task. Declining cancels the visit without a final sale price. After either
decision, Customer can rate the process and Collector separately from 1-5.
Admin can see the result but cannot overwrite a customer-confirmed price.
Marketplace resale pricing remains separate.

Verify with three accounts: Collector submits a report and photo; Customer
accepts or declines; Admin sees the status, reason and rating. Test a second
customer's blocked reads/writes, offline photo upload and repeated decisions.

## Visit exception before inspection

Run `pickup_exception_setup.sql` **after** `onsite_collection_setup.sql` in
the Supabase SQL Editor. This migration adds the `exception_review` status,
`pickup_task.arrived_at`, `booking_appointment.rescheduled_from_booking_id`,
and the RLS-protected `pickup_exception` and `pickup_contact_attempt` tables.
It keeps every Project 1 section 4.2.2 field. The Flutter screens depend on
these new tables and RPCs, so deploy the SQL before installing this build.

After marking arrival, Collector may report a refusal, no answer, or an
unreachable address **before** an inspection. A written note and recent GPS
reading (accuracy at most 100 m) are required. Refusal and no-answer reports
also require a saved pickup pin within 250 m. No-answer additionally requires
at least 10 minutes after arrival and two manually logged contact attempts
at least three minutes apart. The server enforces these conditions. Contact
buttons only record an attempt; they do not place calls or send messages.
The logs and GPS support an investigation, but neither proves absence or
identity. The app does not assess a no-show fee.

The case becomes visible in Customer Activity and Admin Collection Dispatch;
live location sharing stops. Customer can confirm that no collection occurred
or submit a written dispute. Confirmation closes the old booking without a
sale or final price. Admin can close a disputed case immediately, or an
unanswered case after 24 hours, with a finding and rationale. The client UI
and guarded database RPC both enforce the review window. After closure,
Customer can request a **new** appointment with a fresh map point; the old
record and decision remain linked for audit. A customer-initiated cancellation
before inspection is also recorded and can be rebooked, but is not rated as a
collector visit. A closed collector-reported visit can be rated separately
for the process and Collector.

Verify with three accounts and two devices: report from Collector, dispute
and confirm on separate bookings from Customer, review from Admin, and request
a new appointment. Also test an attempted no-answer report before ten minutes,
one contact only, distant/inaccurate GPS, missing pickup pin, duplicate
response, non-owner access, and a customer cancellation racing with the
collector report. Supabase Realtime refreshes Activity and staff lists while
the app is open. Push notifications, verified call logs, identity checks, and
photo evidence for a non-inspection case are **not** implemented yet. Existing
tasks that had already reached `arrived` before this migration have no trusted
`arrived_at` timestamp; do not treat those as eligible no-answer evidence.

## Marketplace and Stripe Checkout

Run `collector_assignment_conflict.sql` after `pickup_exception_setup.sql`,
then run `marketplace_setup.sql` in the Supabase SQL Editor. The first migration
prevents assigning one Collector to two active bookings on the same date and
time slot. The second creates the Project 1 `refurbishment_record`,
`marketplace_product`, `orders`, `order_item` and `payment` entities, plus a
temporary checkout reservation. All original 4.2.2 attributes are present;
new fields are listed in `data_dictionary_contract.md`.

For three purchasable **test-only** listings, run `marketplace_demo_seed.sql`
after `marketplace_setup.sql` and `appraisal_catalog_seed.sql`. The active
Customer `sunranchan8@gmail.com`, Admin `admin@ecocycle.com`, and Collector
`chansoonkit1225@gmail.com` must already exist. The script creates synthetic
estimate, completed appointment, accepted inspection and refurbishment rows
for an iPhone 15 Pro, Samsung S23 and Xiaomi Pad 6. The rows appear in the
Customer/Collector activity history; they are marked DEMO and contain no real
pickup proof. The bundled product pictures are representative, not photos of
the actual devices. Re-running the seed never reopens a sold listing. Keep
Stripe in test mode while these listings are present.

Admin > Marketplace lists only devices whose collection is completed and whose
on-site offer the customer accepted. Admin records the refurbishment, uploads
an actual product photo, sets the independent resale price, and publishes one
physical unit. Admin can edit/archive an unsold listing. Customer Market reads
published Supabase rows, searches, adds a single unit to cart, enters a
delivery address on a separate order review screen, checks the full total,
and then opens Stripe-hosted Checkout. Viewing the cart or order review does
not reserve stock or start a payment. A server-side reservation
prevents another checkout taking the same device. Stripe's signed webhook is
the primary confirmation path. The authenticated `marketplace-sync` function
also verifies the Stripe session directly when the app resumes or the customer
checks status, recovering a payment if webhook delivery was missed. Neither
the browser return URL nor the app alone marks a payment as paid. The server
creates the order, its line items and payment row exactly once; Admin advances
fulfilment from processing to shipped to
completed. Old synthetic listings in `marketplace_demo_data.dart` are no
longer displayed or purchasable.

The app sends the reviewed total in cents. `marketplace-checkout` recalculates
the current database total after reserving stock and rejects/releases checkout
if an Admin changed a price. The customer can refresh prices and availability
on the review screen before confirming the new amount.

Stripe setup (start with **test mode**):

If the app shows `404 NOT_FOUND: Requested function was not found` after
Continue to secure payment, `marketplace-checkout` has not been deployed to
the Supabase project used by the app. SQL setup alone does not deploy Edge
Functions. Confirm the project ref and check Dashboard > Edge Functions before
retrying. A missing `STRIPE_SECRET_KEY` instead returns the configured-service
error after the function is deployed. The app shows this failure on the order
review screen without creating an order or claiming a successful payment.

1. Create a Stripe account and obtain the `sk_test_...` secret key. Set it as
   the Supabase Edge Function secret `STRIPE_SECRET_KEY`. Never put it in
   Flutter, SQL or Git. The existing app publishable key is a Supabase key,
   **not** a Stripe key.
2. Run `marketplace_payment_method_update.sql` in Supabase SQL Editor if
   `marketplace_setup.sql` was executed before payment methods were broadened.
   This changes the stored payment channel from `stripe_card` to
   `stripe_checkout` for new orders; existing orders are not altered.
3. Deploy `marketplace-checkout`, `marketplace-sync` and `marketplace-cancel`
   with normal JWT verification. Deploy
   `marketplace-webhook` and `marketplace-return` with `--no-verify-jwt`.
   The webhook validates the raw `Stripe-Signature` HMAC; the return page has
   no access to order data. Supabase serves Edge Function pages as plain
   text (HTML is not rendered on the functions domain), so the return page is
   a short plain-text message telling the customer to go back to the app. Supabase provides `SUPABASE_URL`,
   `SUPABASE_PUBLISHABLE_KEYS` and `SUPABASE_SECRET_KEYS` to functions; the
   code also accepts the legacy `SUPABASE_ANON_KEY` and
   `SUPABASE_SERVICE_ROLE_KEY` while those keys remain enabled.
   From the project root, after signing in with the Supabase CLI and linking
   project `knhzluuoldxpvipzdmdr`, deploy with:

   ```powershell
   supabase functions deploy marketplace-checkout
   supabase functions deploy marketplace-sync
   supabase functions deploy marketplace-cancel
   supabase functions deploy marketplace-webhook --no-verify-jwt
   supabase functions deploy marketplace-return --no-verify-jwt
   ```
4. In Stripe Developers > Webhooks, add
   `https://<project-ref>.supabase.co/functions/v1/marketplace-webhook`.
   Subscribe to `checkout.session.completed`, `checkout.session.expired`,
   `checkout.session.async_payment_succeeded` and
   `checkout.session.async_payment_failed`. Put that endpoint's `whsec_...`
   signing secret into Supabase as `STRIPE_WEBHOOK_SECRET`.
5. In Stripe Dashboard > Settings > Payment methods, enable eligible test-mode
   methods. Checkout no longer forces card-only. For a Malaysian MYR payment,
   Stripe can offer cards, FPX and GrabPay when the account is eligible and
   those methods are enabled. FPX can require a business registration number;
   unavailable methods must not be represented as completed payments in the app.
6. Test with two Customer accounts and two simultaneous checkouts for the
   same product. Only one may reserve it. Complete a Stripe test-card payment,
   then confirm exactly one `orders`, `order_item` and `payment` row and
   `marketplace_product.product_status = sold`. Repeat the webhook delivery
   to confirm idempotency. Cancel/expire another Checkout Session and verify
   the stock returns to available. Test invalid signatures and wrong amounts.

The hosted Stripe page opens in the device browser. On return, the app checks
the Stripe session through `marketplace-sync`; a pending checkout is also
recoverable after restarting the app. My orders is populated only after the
signed webhook or verified server-side reconciliation completes payment. A
paid Checkout Session cannot be cancelled. For an unpaid open session, the
customer can tap Cancel unpaid checkout in the app to release stock immediately.
Otherwise the one-unit reservation remains until Stripe expires the session
(about 31 minutes), after which the signed
`checkout.session.expired` event releases it. Checkout uses MYR and assumes
delivery costs RM 0 for the FYP prototype.
Shipping fees, tax, refunds/returns, fulfilment tracking and production
reconciliation still need an explicit policy before live charges. Do not switch
to live Stripe keys until those operational paths have been tested.

To recover an **already completed test payment** that is still missing in the
app, deploy `marketplace-sync`, reopen Market and tap Check payment status (or
My orders). The function retrieves the owned Checkout Session from Stripe,
checks its ID, amount, currency and paid status, then calls the idempotent
database completion function. Never run `marketplace_release_checkout` or
change payment rows manually for an unverified Stripe payment. If status
verification fails, inspect Edge Function logs and Stripe's test-mode
Checkout Session before attempting a new charge. Do not share Stripe secret
keys or webhook signing secrets in chat or screenshots.

The seed can be regenerated with `tool/generate_appraisal_seed.py` and the
corresponding source PDF. Source: https://www.itworld.com.my/Trade-in-program
and https://www.itworld.com.my/pdf/trade-in/iTworld%20Trade-in_Oct%202026.pdf .
Its trade-in credits are not equivalent to confirmed EcoCycle cash payments.
CompAsia's public sell-device page and trade-in terms demonstrate the
preliminary-quote-then-inspection workflow, but their interactive quote prices
are not used as EcoCycle reference data:
https://compasia.my/pages/sell-your-devices and
https://compasia.my/pages/terms-conditions-integrated-trade-in .
The dictionary mapping and new attributes are documented in
`data_dictionary_contract.md`.

## Precise collector tracking and verified arrival

Run `precise_tracking_setup.sql` after every file above (including
`marketplace_setup.sql`), then `service_flow_setup.sql` (next section) last.
Do not re-run `pickup_exception_setup.sql` afterwards: it would restore the
older arrival rule that skipped the GPS check.

- `pickup_tracking_point` keeps **every** GPS sample a Collector's phone
  reports while sharing, not only the latest one. The app queues samples and
  uploads them in batches, so a short loss of signal or network does not drop
  points. Admins and the assigned Collector can read the history; customers
  still see only the live point in `pickup_tracking`.
- `collector_mark_arrival` verifies arrival on the server: a fresh GPS reading
  (at most 2 minutes old) with 100 m accuracy or better, within 200 m of the
  booked pickup point. `pickup_task.arrival_method`, `arrival_distance_m` and
  `arrival_accuracy_m` record how each arrival was verified.
- The debug-build "Demo: mark arrival" and "Demo: submit report" buttons
  still work while the server switch is on. The demo report skips the GPS,
  distance, 10-minute and contact-attempt checks for a visit exception. The
  switch is on after this migration. Turn it off before real use:

  ```sql
  update private.app_setting set enabled = false
  where setting_key = 'demo_arrival';
  ```

  Demo arrivals are stored with `arrival_method = 'demo'` and demo reports
  with `pickup_exception.report_method = 'demo'`.
- It also adds the missing Project 1 Table 4.9 attribute
  `marketplace_product.listed_at` (backfilled from `created_at`).

Run this SQL **before** installing the matching app build. The new app calls
`collector_mark_arrival` and `collector_record_pickup_locations`, which older
databases do not have.

## Service flow: notifications, consent, handover and payout

Run `service_flow_setup.sql` after `precise_tracking_setup.sql`, then
`admin_operations_setup.sql` (next section). If you ever re-run an older file,
run these two again afterwards, in that order. Both are safe to re-run and keep
every Project 1 section 4.2.2 attribute.

- **In-app notifications.** `notification` holds each person's messages
  (Realtime-enabled, readable only by the recipient). Triggers create them
  when a booking is received, confirmed or declined, a collector is assigned,
  starts the journey or arrives, the final offer is ready, a collection or
  payout completes, a visit exception is reported or closed, a wipe
  certificate is issued, and when a marketplace payment, shipment or delivery
  happens. Admins and collectors get their own events (new request, payout
  due, new task, offer accepted, and so on). A failing notification never
  blocks the booking or payment that caused it.
- **Reminders.** `sync_my_notifications()` creates "pickup tomorrow" and
  "quote expiring" reminders for the signed-in person whenever the app opens.
  If the `pg_cron` extension is enabled (Database > Extensions) when this file
  runs, a daily job `ecocycle-daily-reminders` also runs at 09:00 Malaysia time.
- **Admin notices.** `announcement` stores notices sent from the admin
  Notifications page to everyone, all customers, all collectors, or customers
  with an active pickup. Deleting a notice removes it from every recipient.
  `notification_setting` lets an admin switch each automatic event on or off.
  Delivery is in-app only; there is no push (FCM) or email channel.
- **Privacy notice (PDPA).** `profiles.privacy_notice_version` and
  `privacy_accepted_at` record agreement. New accounts agree on the
  registration form; existing accounts are asked once after signing in.
- **Data-wipe consent (Figure 4.8).** `data_wipe_consent` records the
  customer's consent at booking; an admin can issue the optional certificate
  after the device is reset. The collector records on the inspection whether
  personal data was already removed.
- **Start on the pickup date.** A collector can start a journey only on the
  pickup date (Malaysia time) or later. The debug-build "Demo: start today"
  button works while the demo switch above is on.
- **Handover code (Figure 4.12).** `pickup_handover` gets a 6-digit code when
  the journey starts. Only the customer can read it (Activity). The collector
  must type it and the device serial or IMEI before the inspection can be
  submitted. Five wrong codes lock it until the customer taps **New code**.
  The debug-build "Demo: skip code check" also follows the demo switch.
- **Buyback payout.** `buyback_payout` stores the method chosen at booking:
  cash on collection, DuitNow or bank transfer. It becomes payable with the
  accepted final price; the collector records cash, an admin records a
  transfer with its reference (admins cannot mark cash as paid). Collectors
  never receive account details. Bookings made before this file ran have no
  payout record; settle those outside the app.
- **Quote validity.** A saved estimate can be booked for 7 days.
- **Slot capacity.** Each date and slot accepts at most one live booking per
  collector who has a vehicle and area set (minimum one), matching the rule
  that a collector serves one booking per slot.

Rows inserted directly from the SQL Editor (for example
`marketplace_demo_seed.sql`) skip the handover check and do not create
"new request" or "assigned" notifications; the seed can run before or after
this file.

The old `create_customer_booking` and `create_customer_booking_with_point`
RPCs now ask older app builds to update, so run this file together with the
matching app build. The demo switch now covers demo arrival, demo reports,
demo starts and demo handover checks; turn it off before real use (SQL above).

## Admin operations, returns and account privacy

Run `admin_operations_setup.sql` **last**, after `service_flow_setup.sql`.
It is safe to re-run and only adds; no Project 1 attribute is removed or
renamed.

- **Audit trail.** `audit_log` records who changed what: role and status
  changes, account deletion, booking decisions, collector assignment, payouts,
  wipe certificates, visit-exception decisions, notices, notification and demo
  switches, pricing edits, order status, and return requests. Only admins can
  read it (Reports & Audit page). An audit failure never blocks the action.
- **Users & Roles.** `admin_set_user_role` and `admin_set_user_status`. An
  admin cannot change their own account, the last active admin is kept, and a
  collector with active pickups (or a customer with an open booking or an
  undelivered order) cannot be moved or deactivated until that work is
  finished. A deactivated collector is set unavailable.
- **AI Pricing.** Admins can read every condition rule and catalog row,
  change a condition factor (0.01-1.00, `admin_set_condition_factor`) and a
  model's trade-in reference price or whether it is offered
  (`admin_update_price_reference`). New estimates use the change at once;
  saved estimates keep the factors stored in their `calculation_breakdown`.
- **Reports.** `admin_report_summary(from, to)` and
  `admin_report_rows(kind, from, to)` (bookings, orders or payouts) use
  Malaysia calendar days, at most one year. CSV exports never include bank or
  DuitNow account numbers.
- **Security page.** `admin_security_overview()` shows active accounts by
  role, deactivated and deleted accounts, accounts without privacy consent and
  the last 40 sign-in events. `admin_set_demo_mode(on)` flips the demo switch
  used by demo arrival, starts, reports and handover checks.
- **Courier tracking.** `orders.courier_name` and `orders.tracking_no`.
  Shipping now goes through `admin_ship_marketplace_order(order, courier,
  tracking)`; the old "mark shipped" call asks older app builds to update.
  The shipped notification includes the courier and tracking number.
- **Returns and refunds (Figure 4.27).** `return_request`: before shipping a
  customer can ask to cancel; after delivery they can ask to return within
  7 days. Each order allows one cancellation and one return request, so a
  declined cancellation still allows a return after delivery. An admin
  approves or declines (a reason is required to decline).
  An approved request is refunded in full either by the `marketplace-refund`
  Edge Function (Stripe refund, below) or by refunding in the Stripe Dashboard
  and recording the `re_...` reference in the app. A refund marks the payment
  `refunded`, the order `refunded` (new status), and withdraws the device
  listing (`archived`) because one listing is one physical device. A device
  that was sold once cannot be listed again (the database refuses it),
  because the next payment could not become an order.
- **Account deletion (PDPA).** `delete_my_account()` lets a customer erase
  their name, phone, email, address, photo and notifications once nothing is
  open (booking, undelivered order, pending payout, open return or an unpaid
  checkout that can still be paid). Bookings,
  orders and payouts stay as anonymous records and `profiles.deleted_at` is
  set. The Supabase Auth row cannot be deleted (customer records reference
  it), so the function closes it instead: the email becomes
  `deleted+<id>@deleted.invalid`, phone, metadata and password are cleared,
  identities and sessions are removed and the user is banned. If a project
  does not allow that change, the profile is still erased, the app asks the
  customer to contact EcoCycle, and the audit entry says "Auth login still
  open". Staff accounts are closed by an admin instead.
- **Documents bucket.** Private bucket `ecocycle-documents` (PDF and CSV,
  5 MB). Each person can read and write only their own folder
  (`<user id>/receipts/...`, `<user id>/reports/...`). The app opens a
  10-minute signed link so the phone's viewer can save or share the file.

Deploy the refund function after running the SQL (it uses the same
`STRIPE_SECRET_KEY` secret as checkout):

```bash
supabase functions deploy marketplace-refund
```

It accepts only active admins, refunds only approved requests, sends one
Stripe refund per request (it reuses an earlier refund for the same request
and sends `Idempotency-Key: refund-<return id>`) and records it only when
Stripe reports `succeeded` and the amount equals the payment. While Stripe
still shows the refund as pending, the request stays approved; tap **Refund**
again later to record it. Without the function, use **Record Stripe Dashboard
refund** in Orders & Payments.

## Map address lookup

Run `reverse_geocoding_setup.sql` after `profile_setup.sql` and deploy the
`reverse-geocode` Edge Function with normal JWT verification:

```powershell
supabase functions deploy reverse-geocode
```

Selecting a pin now retrieves an editable suggested address for Profile,
Booking and rebooking. Exact coordinates remain the pickup point. Reverse
geocoding can return the closest mapped road/building, not necessarily the
correct entrance or house number, so the Customer must check and correct the
text before saving. If lookup fails, the pin remains selected and manual
address entry still works. This does not change any Project 1 User or Customer
attributes; the new cache and throttle table are operational data only.

The proxy uses [Geoapify reverse geocoding](https://apidocs.geoapify.com/docs/geocoding/reverse-geocoding/)
only for user-confirmed points. In Supabase **Edge Functions > Secrets**, add
`GEOAPIFY_API_KEY` using the key from a Geoapify project. Keep this key on the
server; do not put it in Flutter, a public table, source control or screenshots.
The former `GEOCODING_BASE_URL` setting is no longer used. Public Nominatim
rejected requests from the deployed function with HTTP 403 during QA05.

The selected latitude/longitude is sent from Supabase to Geoapify. Positive
results are cached for 30 days; an empty result is cached for only 5 minutes.
Provider failures are not cached as missing addresses. A shared throttle
allows one upstream request every 1.1 seconds across app users; cache hits
do not consume provider requests. Monitor the Geoapify project quota.
The map picker displays a Geoapify attribution link and OSM credit; map tiles
remain OpenStreetMap. Address lookup is independent of AI price appraisal.

For an existing installation with `reverse_geocoding_setup.sql` already run,
this provider change requires only the secret and redeploying `reverse-geocode`.
No new SQL, table, column or Project 1 data-dictionary attribute is required.
The App distinguishes service errors from a genuine absence of a mapped
address, and keeps the chosen coordinates in both cases.

No redirect/deep-link configuration is required for the code-entry flow.
The Reset password template must send a code, not only a recovery link.

## Stored data

| Location | Contents |
| --- | --- |
| `auth.users` (Authentication > Users) | Verified email, identity, salted password hash and server-side sign-in timestamps. Managed by Supabase Auth. |
| `public.profiles` | Name, contact details, customer/collector/admin role, account status, reward points, and last app login time. |
| `public.auth_activity` | Authenticated app activity: login, logout, registration verification and password reset, with server-generated timestamps. |

Passwords, OTPs and session tokens are never inserted into public tables.
`auth_activity` is application telemetry, not an authoritative security audit:
Supabase Auth audit logs are the source for server-verified authentication
events and failed attempts. Activity logging is best effort so an unavailable
logging endpoint does not undo a successful password change or sign-in.
Rows can only be read by their owner or an active admin; client code cannot
insert arbitrary rows or change account roles/reward balances.

## Account roles

Public registration creates customers only. Create/verify staff test accounts,
then run `home_collection_setup.sql` followed by
`home_collection_staff_roles.sql` in the trusted Supabase SQL Editor. The
second script promotes `admin@ecocycle.com` to Admin and
`chansoonkit1225@gmail.com` to Collector. It checks that both Auth users
exist, are email-verified and have active profiles. It does not create their
passwords or change other accounts. The final query returns the two roles
and their staff-record IDs for verification.

## Existing realtime features

Realtime is enabled in `schema.sql` for:

- `public.bookings`
- `public.smart_bins`

The Flutter app currently connects these realtime tables to:

- Customer booking records
- Customer smart bin map and bin list
- Admin smart bin dashboard
- Admin smart bin operations page

## Details required from the project owner

- The new Project URL and publishable key have been supplied and configured.
- The Auth settings endpoint was verified reachable; Email and Confirm email
  were enabled. `public.profiles` was missing, so the SQL setup is still required.
- If the project changed: provide the new Project URL and publishable/anon key.
- Run `auth_setup.sql`, then confirm which tables already exist.
- Configure the two email templates, Confirm email and OTP expiration above.
- Choose an email/SMTP provider and configure the sender credentials in the
  dashboard. No SMTP credentials are required in the mobile app.
- Identify which verified account should become the initial admin or collector.

## SMTP information

Supabase needs the provider's SMTP host, port, username, SMTP password/key,
verified sender email address, and sender name (for example, `EcoCycle`).
Set these values in Authentication > Emails > SMTP Settings in the dashboard.
SMTP passwords and provider API keys belong in the dashboard, not in Flutter
source code. The app only needs the Supabase URL and public publishable key.

The project owner can provide the provider name, intended sender address, and
whether a custom sending domain is available. Enter secret credentials directly
in the dashboard; sharing an ordinary email account password is unnecessary.

After SMTP setup, apply `templates/confirm_signup.html` to Confirm sign up and
`templates/reset_password.html` to Reset password. Test delivery using a
registered test email address after running `auth_setup.sql`.

Official references:
- https://supabase.com/docs/reference/dart/auth-verifyotp
- https://supabase.com/docs/guides/auth/auth-email-templates
- https://supabase.com/docs/guides/auth/auth-smtp
- https://supabase.com/docs/guides/auth/password-security
