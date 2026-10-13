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
RPCs, and Realtime publication membership. No additional booking columns are
introduced. The old prototype `bookings` table is not used by this flow.

The customer navigation is Home, Market, central Book, Activity, Me. In Book,
the customer selects a device, answers condition questions, previews an
indicative RM quote, then saves it by continuing to pickup details. The customer
enters a pickup address and requests a date and two-hour slot. The slot starts
as `pending` and requires staff confirmation. Activity
shows quotes and live booking-status updates, and permits cancellation or
rescheduling before assignment. The quote is provisional; staff inspection
sets `price_appraisal.final_price` later. Collector assignment and location
tracking are separate future modules and are not simulated here.

Verify with two customer accounts: create a quote and booking as the first,
confirm it appears in Activity after reopening the app, reschedule and cancel,
then confirm the second account cannot see or change the first account's
booking. Try booking the same item twice and booking without a quote; both
must be rejected by Supabase.

## Marketplace examples

The Market tab currently has four local example phone/tablet listings with
search, filters, sorting, detail views and an in-memory demo cart. The home
product cards open Market. The seven Project 1 `marketplace_product` fields
are present in the demo model, but its IDs are synthetic and it writes no
Supabase rows. Prices, stock, grades, warranty and product photos are
illustrative; checkout and payment are intentionally disabled. The next
marketplace phase should connect admin-approved refurbishment records and
published inventory to Supabase before enabling order and payment flows.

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
then assign their role through the trusted Supabase SQL Editor:

```sql
update public.profiles
set role = 'admin'
where email = 'your-admin-email@example.com';

update public.profiles
set role = 'collector'
where email = 'your-collector-email@example.com';
```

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
