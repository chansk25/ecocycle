# Project 1 section 4.2.2 data contract

Source: Chan Soon Kit_Project1.docx, section 4.2.2, tables 4.1-4.20.
Keep every listed attribute when implementing each entity. Additions must be
recorded separately and reported to the project owner.

| Entity | Required attributes |
| --- | --- |
| user | user_id, full_name, email, password_hash, phone_no, address, user_type, status, created_at |
| reward_account | reward_account_id, customer_id, total_points, tier_level, updated_at |
| reward_transaction | reward_transaction_id, reward_account_id, source_type, source_id, points, transaction_type, created_at |
| e_waste_item | item_id, customer_id, category, brand, model, condition_status, image_url, created_at |
| price_appraisal | appraisal_id, item_id, estimated_price, final_price, appraisal_status, appraised_at, admin_note |
| booking_appointment | booking_id, customer_id, item_id, pickup_address, pickup_date, pickup_time, booking_status, created_at |
| collector | collector_id, user_id, vehicle_no, availability_status, assigned_area |
| pickup_task | pickup_task_id, booking_id, collector_id, task_status, started_at, completed_at, proof_image_url |
| marketplace_product | product_id, item_id, refurbishment_id, product_name, price, product_status, stock_quantity |
| orders | order_id, customer_id, total_amount, order_status, created_at |
| order_item | order_item_id, order_id, product_id, quantity, price, subtotal |
| payment | payment_id, order_id, payment_method, amount, payment_status, paid_at, transaction_ref |
| bin_location | location_id, location_name, address, latitude, longitude, operating_status |
| smart_bin | bin_id, location_id, bin_code, fill_level, status, last_updated |
| qr_code_session | qr_session_id, customer_id, bin_id, session_status, expired_at, created_at |
| disposal_record | disposal_id, customer_id, bin_id, qr_session_id, item_type, disposal_status, disposed_at |
| ai_recognition | recognition_id, disposal_id, detected_item, confidence_score, recognition_status, review_note, recognized_at |
| admin | admin_id, user_id, admin_role, permission_level, status |
| refurbishment_record | refurbishment_id, item_id, admin_id, condition_before, condition_after, repair_note, refurbishment_cost, refurbishment_status |
| customer | customer_id, user_id, default_address, preferred_contact, customer_status, created_at |

## Current Supabase mapping

The existing `public.profiles` table represents the dictionary's `user` entity:

| Dictionary `user` | Supabase location |
| --- | --- |
| user_id | `profiles.id` and `auth.users.id` (UUID) |
| full_name | `profiles.display_name` |
| email | `auth.users.email`, mirrored to `profiles.email` |
| password_hash | Supabase Auth-managed `auth.users.encrypted_password`; never exposed to the mobile app or `public` schema |
| phone_no | `profiles.phone` |
| address | `profiles.address` |
| user_type | `profiles.role` |
| status | `profiles.status` |
| created_at | `profiles.created_at` |

`public.customer` implements all six dictionary customer attributes. Its
`customer_id` and `user_id` use UUIDs to match Supabase Auth. The new
`pickup_lat` and `pickup_lng` attributes store the selected pickup point;
they are not in the Project 1 dictionary. The existing `profiles.reward_points`
is another implementation field outside the `user` dictionary. Address text
is saved to both dictionary attributes in a single database function, while
the selected coordinates belong to the customer record.

The profile photo feature adds `profiles.avatar_path` to `user`. It contains
the private Supabase Storage object path, not image bytes or a public URL.
All nine original `user` attributes remain in place. A short-lived signed
URL is derived when the app displays the photo.

`supabase/schema.sql` predates the Project 1 dictionary and is not a complete
implementation of these 20 entities. Reconcile each later module against this
contract before expanding that schema or its Flutter models.

## Appraisal implementation

`appraisal_setup.sql` implements all eight `e_waste_item` and all seven
`price_appraisal` attributes from Project 1 section 4.2.2, using the exact
dictionary names. `e_waste_item.customer_id` points to `customer.customer_id`,
not directly to `auth.users.id`. `price_appraisal.final_price` and `admin_note`
remain nullable until an administrator inspects the device. The customer-facing
estimate is `estimated_price`; `marketplace_product.price` is a separate,
later resale decision and is not calculated by this module.

Added `e_waste_item` attributes (not in Project 1): `capacity` and
`reference_id`. Added `price_appraisal` attributes: `grade`, `reference_price`,
`rule_version`, `condition_answers` and `calculation_breakdown`. No original
attribute is removed. Two new reference entities are
`appraisal_price_reference` (model/capacity trade-in reference catalog) and
`appraisal_rule_set` (versioned A-D factors). These additions should be added
to the FYP2 data dictionary and the ERD/class diagram when those documents are
updated.

`e_waste_item.image_url` stores an optional object path within the private
`ecocycle-appraisals` Storage bucket. It is not a permanent or public URL.
`condition_answers` records the customer's declared appearance, battery,
power, main-function and activation-lock answers. `calculation_breakdown`
records the source reference, reference month, condition factor, currency and
rule method so old quotes remain auditable if the catalog later changes.

Appraisal V2 adds no table columns. Its `condition_answers` JSON also keeps
the separate screen condition, body condition, biometric/camera checks,
activation-lock answer and selected serious issues. The prior normalized
cosmetic, battery, power and main-function answers remain present for pricing
compatibility. `calculation_breakdown.method` identifies `rule_based_v2`.

The quote correction in `appraisal_quote_fix.sql` adds no table columns and
retains all Project 1 attributes. Repairable faults use the existing D-grade
factor and are recorded as `estimated`; `calculation_breakdown.method` is
`rule_based_v3` and `repairable_fault_discount` marks the conservative quote.
Account locks, no power, swollen batteries, liquid damage and rooted software
remain `manual_review` without a numeric amount. Existing safe V2 review
records are updated by the migration; V1 records lacking detailed answers are
not changed.

`appraisal_all_estimates.sql` supersedes the V3 manual-review exception for
new guided quotes and reprices saved, unconfirmed V2 quotes, including previous
`manual_review` rows. It adds no attributes to `e_waste_item` or
`price_appraisal`, so all Project 1 section 4.2.2 attributes remain intact.
The new reference entity `appraisal_condition_rule` has `rule_version`,
`condition_key`, `answer_key` and `factor`; it belongs in the FYP2 data
dictionary and ERD. `price_appraisal.rule_version = 2` identifies this rule
table. `calculation_breakdown` stores the individual factors, total factor,
floor and method `condition_factors_v2`. `final_price` remains independent and
nullable until physical inspection; `marketplace_product.price` remains a
separate resale decision.
