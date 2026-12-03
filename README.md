# EcoCycle

<img src="assets/brand/ecocycle-mint.jpg" alt="EcoCycle logo" width="72">

EcoCycle is a final-year project for electronic waste collection and device reuse in Malaysia. A customer can sell a used phone or tablet through a home pickup, buy a refurbished device, or take a small electronic item to a connected Smart Bin. The same system lets collectors carry out the work and administrators manage the journey from booking to payout, resale or recycling.

![Customer app: home, buyback estimate, refurbished market and live pickup tracking](docs/screenshots/customer-home-collection.jpg)

## Team and roles

EcoCycle is a two-person final-year project at Tunku Abdul Rahman University of Management and Technology (TAR UMT). It is built with Flutter and Supabase.

| Area | Built by |
| --- | --- |
| **Valuable E-Waste · Home Collection & Marketplace**: buyback estimate and screen-photo check, pickup booking, collector handover and inspection, payouts, Marketplace, orders and returns | Chan Soon Kit |
| **Smart Bin Reward · Disposal & Rewards**: bin map, QR deposit, station software, ESP32 firmware, item recognition and bin clearances | Goh Jia Zhe |
| **Shared modules**: accounts and roles, admin portal, notifications and the reward wallet | Both |

## Screens

**Customer app · Smart Bin Reward**

![Smart Bin home, disposal QR steps and reward wallet, in light and dark themes](docs/screenshots/customer-smart-bin.jpg)

**Collector app**

![Collector tasks, handover code check, on-site inspection and weekly schedule](docs/screenshots/collector.jpg)

**Admin web portal**

![Admin dashboard with pickup schedule, queues and Smart Bin alerts](docs/screenshots/admin-dashboard.jpg)

![Admin reports and audit page](docs/screenshots/admin-reports.jpg)

## Who uses EcoCycle?

| Role | How to sign in | What they do |
| --- | --- | --- |
| Customer | Choose **Customer**. New users register with an email address and verify a six-digit code. | Choose **Valuable E-Waste** or **Smart Bin Reward**. Both services share the customer’s profile, notifications and rewards wallet. |
| Collector | Choose **Staff** after activating an administrator-issued invitation. | Use the mobile app to check shifts, carry out assigned home pickups, inspect devices and empty assigned bins. |
| Administrator | Choose **Staff** with an administrator account. | Use the web operations portal to manage staff, dispatch work, review payments and monitor both services. |

## Valuable E-Waste · Home Collection & Marketplace

1. **Estimate and book.** The customer selects a device model and storage size, answers condition questions and can submit a screen photo. Pricing rules produce the buyback estimate. On Android, an experimental on-device model checks the screen photo for visible scratches or cracks. The questionnaire supplies scratch severity and the app shows the grade used for the estimate. The customer confirms the pickup address and map pin, chooses an available slot and selects a payout method.
2. **Collect and inspect.** An administrator confirms the booking and assigns a collector. The customer can follow the trip. At handover, the collector verifies the customer's code or QR and the device serial number, inspects the device and records photo evidence. The saved pricing rules produce an on-site recommendation. A collector explains any adjustment, and larger adjustments go to an administrator for approval.
3. **Accept the offer and record payment.** The customer reviews the findings and accepts or declines the final offer. For an accepted offer, the collector records a cash payout, or an administrator records the reference after completing a DuitNow or bank transfer. The customer can view the payout receipt, rate the collection and receive a requested data-wipe certificate once the wipe is recorded as complete.
4. **Refurbish and sell.** An administrator lists an eligible collected device with its photo, condition grade, diagnostics, price and warranty. Shoppers select cart items, apply an eligible voucher, review the total in RM and pay through Stripe Checkout.
5. **Track an order or return it.** **Market → My orders** shows processing, shipping and delivery with recorded times. An eligible customer can request a return within seven days of delivery. After approval, the customer receives a return address and posting deadline, then enters the return courier and tracking number. The administrator records receipt and inspection before issuing a refund for a passed physical return.

## Smart Bin Reward · Disposal & Rewards

- **Find a bin.** Customers can browse the map, check accepted item types, fill level and connection status, and navigate to a suitable bin.
- **Make a deposit.** The customer chooses a bin and item type, generates a temporary QR code and shows it to the station’s outer webcam. The inner webcam photographs the item on the tray for a category check. The station records the deposit outcome. An uncertain result can go to an administrator for review.
- **Use earned points.** Eligible deposits credit the shared wallet. Customers can see their points history and membership tier, redeem vouchers and use eligible vouchers in the Marketplace. Eligible Marketplace purchases can also earn points after the delivery return window, subject to payment and return status.
- **Empty a full bin.** A full-bin alert enters the administrator’s dispatch queue. Bin clearances and home pickups share collector shifts, with capacity reserved for existing customer bookings. At an RFID-equipped bin, the assigned collector verifies their badge, empties the bin and records photo evidence. A fresh fill reading confirms clearance.

The physical prototype uses a Windows station computer with two USB webcams and an ESP32 connected over USB. The computer handles image capture and communication with Supabase. The ESP32 handles the ultrasonic fill sensor, RFID reader and door and tray servos. The station guide covers hardware setup, calibration and the demonstration sequence. [Smart Bin station guide](tool/smart_bin_station/README.md)

## Admin operations

The dashboard brings together work that needs attention across both subsystems. Administrators can publish collector timetables, manage service areas, review pickup exceptions and price adjustments, reconcile payouts and Marketplace payments, and manage returns. They can also review bin readings and disposal evidence, configure reward rules and vouchers, manage roles and notification settings, and export operational reports. [Collector scheduling](supabase/collector_planning_guide_20261110.md) · [Reports and audit](docs/admin_visual_reports_20261122.md)

## Run the app

Use a Flutter SDK compatible with the repository lockfile (Flutter 3.44 or later with Dart 3.12.2 or later in the 3.x series). From the repository root, install dependencies and list the available targets.

```sh
flutter pub get
flutter devices
```

Launch the admin portal in Chrome with the following command.

```sh
flutter run -d chrome
```

For the customer or collector app, connect an Android device or start an emulator. Replace `<android-device-id>` with the ID printed by `flutter devices`.

```sh
flutter run -d <android-device-id>
```

The client defaults to the configured EcoCycle Supabase project. To use a separate test project, first provision its schema, Auth settings, Storage and required Edge Functions, then supply its URL and public publishable key at launch. Stripe, SMTP and device credentials belong in the backend or station configuration. [Client configuration](lib/src/config/supabase_config.dart) · [Supabase setup guide](supabase/README.md)

```sh
flutter run -d chrome --dart-define=SUPABASE_URL=https://YOUR_PROJECT.supabase.co --dart-define=SUPABASE_PUBLISHABLE_KEY=YOUR_PUBLISHABLE_KEY
```

## Code, data and tests

| Location | Contents |
| --- | --- |
| [lib/src](lib/src/) | Flutter screens for all three roles, shared widgets, models, services and themes |
| [supabase](supabase/) | PostgreSQL schema updates, access policies, email templates and Edge Functions for payments, notifications, maps and bin operations |
| [Data dictionary](supabase/data_dictionary_contract.md) | Entities and field mappings across both subsystems. The original `schema.sql` predates several modules. |
| [Smart Bin station](tool/smart_bin_station/) | Python station software, ESP32 firmware and hardware tests |
| [Screen appraisal](supabase/onsite_appraisal.md) | Pricing rules, photo evidence and the collector’s inspection and approval workflow |
| [test](test/) and [QA guide](tool/qa/README.md) | Flutter regression tests and additional workflow checks |

### Marketplace checkout and customer order actions

Apply `supabase/marketplace_customer_actions_20261125.sql` after the return tracking migration. Customers can confirm receipt on a delivered order and withdraw a physical return while it awaits admin review. The delivery timestamp still sets the return deadline.

Publish `web/payment-return.html` on your HTTPS static site (Flutter Web includes it in the web build). Set the Edge Function secret `MARKETPLACE_RETURN_PAGE_URL` to that file’s full HTTPS URL and deploy `supabase functions deploy marketplace-return`. The Stripe return endpoint redirects to the hosted page. Without a configured URL, it displays plain-text instructions. Stripe confirmation continues through the existing webhook and payment status check.

Run the standard Flutter checks from the repository root.

```sh
flutter analyze
flutter test
```
