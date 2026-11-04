// Screenshots of production widgets with isolated test fixtures. No network writes.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:async';
import 'package:ecocycle/src/theme/appearance.dart';
import 'package:ecocycle/src/screens/customer/profile_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/admin_data.dart';
import 'package:ecocycle/src/models/booking_data.dart';
import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/screens/auth/login_screen.dart';
import 'package:ecocycle/src/screens/auth/password_recovery_screens.dart';
import 'package:ecocycle/src/screens/auth/subsystem_selection_screen.dart';
import 'package:ecocycle/src/screens/customer/customer_shell.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import 'package:ecocycle/src/screens/customer/booking_page.dart';
import 'package:ecocycle/src/screens/customer/activity_page.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/screens/admin/admin_shell.dart';
import 'package:ecocycle/src/screens/admin/admin_users_page.dart';
import 'package:ecocycle/src/screens/admin/home_collection_admin_page.dart';
import 'package:ecocycle/src/screens/admin/marketplace_admin_page.dart';
import 'package:ecocycle/src/screens/collector/onsite_inspection_page.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import '../../test/home_collection_test.dart' as hc;
import '../../test/marketplace_page_test.dart' as market;
import '../../test/marketplace_admin_test.dart' as am;
import '../../test/admin_operations_test.dart' as adm;
import 'screenshot_fixtures.dart';
import 'email_screenshot_fixture.dart';
import 'package:ecocycle/src/widgets/notification_email_admin_panel.dart';
import 'package:ecocycle/src/models/collector_schedule.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/screens/collector/home_collection_collector_page.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/screens/shared/collector_timetable_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import '../../test/support/fake_auth_service.dart';
import '../../test/support/schedule_fixture.dart';

final shotKey = GlobalKey();
ThemeMode captureMode = ThemeMode.dark;
late AppearanceController appearance;
final outDir =
    '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/design-refresh-2026-11-02/screenshots';
Future<void> loadFonts() async {
  for (final family in ['Roboto', 'Ahem']) {
    final loader = FontLoader(family);
    for (final face in ['regular', 'medium', 'bold', 'black']) {
      loader.addFont(
        File(
          'F:/flutter/bin/cache/artifacts/material_fonts/roboto-$face.ttf',
        ).readAsBytes().then((b) => ByteData.sublistView(b)),
      );
    }
    await loader.load();
  }
  await (FontLoader('MaterialIcons')..addFont(
        File(
          'F:/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
        ).readAsBytes().then((b) => ByteData.sublistView(b)),
      ))
      .load();
  await (FontLoader('packages/flutter_boxicons/Boxicons')..addFont(
        rootBundle.load('packages/flutter_boxicons/fonts/Boxicons.ttf'),
      ))
      .load();
}

Future<void> mount(
  WidgetTester tester,
  Widget page, {
  bool desktop = false,
  FakeAuthService? auth,
  bool scaffold = true,
  double? height,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(
    desktop ? 1440 : 430,
    height ?? (desktop ? 1050 : 932),
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: shotKey,
      child: AuthScope(
        service: auth ?? FakeAuthService(),
        child: AppearanceScope(
          controller: appearance,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: captureMode == ThemeMode.dark
                ? AppTheme.dark
                : AppTheme.light,
            home: scaffold ? Scaffold(body: page) : page,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> snap(WidgetTester tester, String name) async {
  // Let button/theme colour transitions finish; keep indefinite loaders active.
  await tester.pump(const Duration(milliseconds: 300));
  expect(tester.takeException(), isNull, reason: name);
  final boundary =
      shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final img = await boundary.toImage(pixelRatio: 1.5);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    await Directory(outDir).create(recursive: true);
    await File(
      '$outDir/${captureMode.name}-$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
    img.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  for (final mode in [ThemeMode.dark, ThemeMode.light]) {
    testWidgets('capture refreshed ${mode.name} UI', (tester) async {
      captureMode = mode;
      SharedPreferences.setMockInitialValues({});
      appearance = AppearanceController(initialMode: mode);
      final schedule = MemoryScheduleStore();
      await mount(
        tester,
        CollectorTimetablePage(
          admin: true,
          store: schedule,
          initialDate: scheduleDay,
        ),
        desktop: true,
      );
      await snap(tester, '01-admin-timetable');
      await tester.tap(find.text('Edit schedule').first);
      await tester.pumpAndSettle();
      await snap(tester, '02-edit-schedule');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await mount(
        tester,
        CollectorTimetablePage(
          admin: false,
          store: MemoryScheduleStore()..onlySelf = true,
          initialDate: scheduleDay,
        ),
      );
      await tester.tap(find.text('Day'));
      await tester.pumpAndSettle();
      await snap(tester, '03-collector-schedule');
      await captureScheduleFlow(tester);
      await captureFeedback(tester);
      await captureEmailAndReturns(tester);
      await mount(
        tester,
        ProfilePage(
          subsystem: Subsystem.homeCollection,
          active: true,
          store: ShotAccountStore(),
        ),
      );
      await tester.scrollUntilVisible(
        find.text('Appearance'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await snap(tester, '29-profile-appearance');
      await tester.pumpWidget(const SizedBox.shrink());
      appearance.dispose();
    });
  }
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

MarketplaceProduct demoProduct(
  String id,
  String status, {
  String returned = 'none',
}) => MarketplaceProduct(
  productId: id,
  itemId: 'item-$id',
  refurbishmentId: 'refurb-$id',
  productName: id == 'p1'
      ? 'Apple iPhone 13 128GB'
      : id == 'p2'
      ? 'Samsung Galaxy Tab S7'
      : 'Apple iPhone 14 256GB',
  price: id == 'p1'
      ? 1199
      : id == 'p2'
      ? 899
      : 1499,
  productStatus: status,
  stockQuantity: 1,
  category: id == 'p2' ? 'Tablet' : 'Smartphone',
  brand: id == 'p2' ? 'Samsung' : 'Apple',
  grade: 'A',
  capacity: '128GB',
  warrantyMonths: 3,
  batteryHealth: 90,
  diagnostics: 'Screen, battery and cameras checked.',
  returnState: returned,
  imageAsset: id == 'p2'
      ? 'assets/marketplace/tablet_silver.png'
      : 'assets/marketplace/phone_blue.png',
);

class DelayCollectionStore extends hc.FakeCollectionStore {
  DelayCollectionStore()
    : super(
        hc.serviceJob(
          'pending',
          pickupDate: scheduleDay,
          extra: {
            'customer_phone': '0123456789',
            'collector_id': null,
            'collector_name': null,
            'pickup_task_id': null,
            'task_status': null,
          },
        ),
      );
  Completer<void>? decision;
  Completer<List<CollectionJob>>? pendingLoad;
  @override
  Future<void> decideBooking(String id, String action) async {
    await decision?.future;
    await super.decideBooking(id, action);
  }

  @override
  Future<List<CollectionJob>> loadJobs() =>
      pendingLoad?.future ?? super.loadJobs();
}

Future<void> captureFeedback(WidgetTester tester) async {
  final notifications = ShotNotificationStore([
    AppNotification(
      id: 'notice-1',
      category: 'collection',
      eventKey: 'booking_confirmed',
      title: 'Your pickup is confirmed',
      body: 'Your home collection is booked for 3 Nov, 09:00–11:00.',
      createdAt: DateTime.now(),
    ),
    AppNotification(
      id: 'notice-2',
      category: 'collection',
      eventKey: 'wipe_started',
      title: 'Data wipe in progress',
      body:
          'The facility has started erasing your collected device. A certificate follows verified completion.',
      createdAt: DateTime.now(),
    ),
  ]);
  await mount(
    tester,
    const OtpVerificationScreen(
      email: 'customer@example.com',
      purpose: VerificationPurpose.registration,
    ),
    scaffold: false,
  );
  await tester.enterText(find.byType(TextFormField).first, '123456');
  await tester.pumpAndSettle();
  await snap(tester, '07-six-digit-otp');

  final auth = FakeAuthService()
    ..signInError = const AuthException(
      'Invalid login credentials',
      code: 'invalid_credentials',
    );
  await mount(
    tester,
    const LoginScreen(email: 'admin@example.com'),
    desktop: true,
    auth: auth,
    scaffold: false,
  );
  await tap(tester, find.text('Staff'));
  await tester.enterText(find.byType(TextFormField).last, 'WrongDemoPassword1');
  await tap(tester, find.text('Log in'));
  await tester.enterText(find.byType(TextFormField).last, 'EditableAgain1');
  await tester.pump();
  await snap(tester, '08-login-error-editable');

  final customerAuth = FakeAuthService();
  customerAuth.profile = customerAuth.makeProfile();
  await mount(
    tester,
    CustomerShell(
      subsystem: Subsystem.homeCollection,
      accountStore: ShotAccountStore(),
      marketplaceStore: market.FakeMarketplaceStore(
        listings: [demoProduct('p1', 'available')],
      ),
      notificationStore: notifications,
    ),
    auth: customerAuth,
    scaffold: false,
  );
  await snap(tester, '09-service-home-back');
  await mount(
    tester,
    const SubsystemSelectionScreen(),
    auth: customerAuth,
    scaffold: false,
  );
  await snap(tester, '10-choose-service');

  final marketStore = market.FakeMarketplaceStore(
    listings: [demoProduct('p1', 'available'), demoProduct('p2', 'available')],
  );
  await mount(tester, MarketplacePage(store: marketStore), height: 1050);
  await market.tapVisible(tester, find.byKey(const Key('market-product-p1')));
  await market.tapVisible(tester, find.byKey(const Key('market-add-cart')));
  await snap(tester, '28-added-to-cart-popup');
  await tester.tap(find.byKey(const Key('notice-dismiss')));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.byTooltip('Open cart'),
    -180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await snap(tester, '11-product-no-stock-cart-badge');
  await market.tapVisible(tester, find.byKey(const Key('market-back')));
  await market.tapVisible(tester, find.byKey(const Key('market-product-p2')));
  await market.tapVisible(tester, find.byKey(const Key('market-add-cart')));
  await snap(tester, '28-added-to-cart-popup');
  await tester.tap(find.byKey(const Key('notice-dismiss')));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.byTooltip('Open cart'),
    -180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tap(tester, find.byKey(const Key('market-open-cart')));
  await tap(tester, find.byKey(const Key('market-select-p2')));
  await snap(tester, '12-cart-selection');
  await market.tapVisible(tester, find.byKey(const Key('market-checkout')));
  await snap(tester, '13-review-selected-order');
  await mount(
    tester,
    NotificationCenterPage(store: notifications),
    scaffold: false,
  );
  await snap(tester, '14-notifications-refresh');

  final inventory = am.FakeAdminMarketStore()
    ..listings = [
      demoProduct('p1', 'available'),
      demoProduct('p2', 'reserved'),
      demoProduct('p3', 'sold'),
      demoProduct('p4', 'archived', returned: 'awaiting_inspection'),
    ];
  await mount(tester, AdminMarketplacePage(store: inventory), desktop: true);
  await tap(tester, find.text('Inventory'));
  await snap(tester, '15-admin-inventory-statuses');
  final users = adm.FakeAdminStore()
    ..users.addAll([
      adm.account('admin-2', 'Other Administrator', 'admin'),
      AdminUser.fromMap({
        'id': 'owner',
        'email': 'ecocycle081@gmail.com',
        'display_name': 'EcoCycle Owner',
        'role': 'admin',
        'status': 'active',
        'created_at': '2026-10-01T00:00:00Z',
        'admin': {
          'admin_id': 'owner-admin',
          'user_id': 'owner',
          'admin_role': 'owner',
          'permission_level': 'owner',
          'status': 'active',
        },
      }),
    ]);
  await mount(tester, AdminUsersPage(store: users), desktop: true);
  await snap(tester, '16-admin-role-protection');

  final wipeStore = hc.FakeCollectionStore(
    hc.serviceJob(
      'completed',
      extra: {
        'wipe_certificate_requested': true,
        'wipe_consented_at': '2026-11-02T01:00:00Z',
        'wipe_started_at': '2026-11-02T02:00:00Z',
        'wipe_started_by': 'admin',
        'wipe_note': 'Secure erasure in progress at facility.',
      },
    ),
  );
  await mount(tester, HomeCollectionAdminPage(store: wipeStore), desktop: true);
  await tap(tester, find.text('History'));
  await snap(tester, '17-admin-wipe-in-progress');
  final booking = BookingAppointment.fromMap(
    {
      'booking_id': 'a18e2401-0000-0000-0000-000000000001',
      'customer_id': 'customer-1',
      'item_id': 'item-1',
      'pickup_address': '18 Jalan Maju, Batu Pahat',
      'pickup_date': '2026-11-01',
      'pickup_time': '09:00-11:00',
      'booking_status': 'completed',
      'created_at': '2026-11-02T01:00:00Z',
    },
    item: {'brand': 'Apple', 'model': 'iPhone 15', 'capacity': '128GB'},
    wipeConsent: {
      'consented_at': '2026-11-02T01:00:00Z',
      'certificate_requested': true,
      'wipe_started_at': '2026-11-02T02:00:00Z',
    },
  );
  await mount(
    tester,
    ActivityPage(
      active: true,
      onBook: (_) {},
      bookingStore: ShotBookingStore(bookings: [booking]),
      appraisalStore: ShotAppraisalStore(quotes: []),
    ),
  );
  await snap(tester, '18-customer-wipe-progress');

  final orderStore = am.FakeAdminMarketStore();
  await mount(
    tester,
    AdminMarketplaceOrdersPage(store: orderStore),
    desktop: true,
  );
  await tap(tester, find.text('Cancel and refund'));
  await snap(tester, '19-admin-cancel-refund');
  await mount(
    tester,
    OnsiteInspectionPage(
      job: hc.jobWithStatus('arrived'),
      store: ShotOnsiteStore(),
      chooseProof: () async => null,
    ),
    scaffold: false,
  );
  final offer = find.widgetWithText(TextFormField, 'Final buyback offer (RM)');
  await tester.scrollUntilVisible(
    offer,
    350,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(offer, '680.00');
  await tester.pumpAndSettle();
  await snap(tester, '20-inspection-rm-spacing');

  final pending = DelayCollectionStore()..decision = Completer<void>();
  await mount(tester, HomeCollectionAdminPage(store: pending), desktop: true);
  await tester.tap(find.text('Confirm'));
  await tester.pump(const Duration(milliseconds: 350));
  await snap(tester, '21-booking-confirm-loading');
  pending.decision!.complete();
  await tester.pumpAndSettle();
  final refreshing = DelayCollectionStore();
  await mount(
    tester,
    AdminDashboardPage(store: refreshing, onOpenCollection: () {}),
    desktop: true,
  );
  refreshing.pendingLoad = Completer<List<CollectionJob>>();
  await tester.tap(find.byTooltip('Refresh dashboard'));
  await tester.pump(const Duration(milliseconds: 350));
  await snap(tester, '22-dashboard-refresh-loading');
  refreshing.pendingLoad!.complete([refreshing.job]);
  await tester.pumpAndSettle();
}

class DispatchDemoStore extends hc.FakeCollectionStore {
  DispatchDemoStore()
    : super(
        hc.serviceJob(
          'confirmed',
          pickupDate: scheduleDay,
          extra: {
            'collector_id': null,
            'pickup_task_id': null,
            'task_status': null,
          },
        ),
      );
  @override
  Future<List<CollectorAssignmentOption>> loadAssignmentOptions(
    String bookingId,
  ) async => [
    CollectorAssignmentOption(
      collector: collector,
      eligible: true,
      scheduleId: 'slot-1',
    ),
    const CollectorAssignmentOption(
      collector: CollectorAccount(
        collectorId: 'c2',
        userId: 'u2',
        name: 'Mei Collector',
        availabilityStatus: 'available',
        vehicleNo: 'JST 2248',
        assignedArea: 'Batu Pahat',
      ),
      eligible: false,
      reason: 'Off duty or no schedule',
    ),
  ];
}

Future<void> captureScheduleFlow(WidgetTester tester) async {
  await mount(
    tester,
    AdminShell(
      collectionStore: hc.FakeCollectionStore(hc.jobWithStatus('confirmed')),
      marketplaceStore: am.FakeAdminMarketStore(),
      adminStore: adm.FakeAdminStore(),
      scheduleStore: MemoryScheduleStore(),
    ),
    desktop: true,
    scaffold: false,
  );
  await tap(tester, find.text('Collectors').first);
  await tap(tester, find.text('Timetable'));
  await tap(tester, find.text('Week'));
  await snap(tester, '04-admin-week-navigation');
  final blocked = MemoryScheduleStore()
    ..saveError =
        'Reassign the pickup in 09:00-11:00 before changing this slot to off duty.';
  await mount(
    tester,
    CollectorTimetablePage(
      admin: true,
      store: blocked,
      initialDate: scheduleDay,
    ),
    desktop: true,
  );
  await tap(tester, find.text('Edit schedule').first);
  await tap(tester, find.widgetWithText(CheckboxListTile, '09:00-11:00'));
  await tap(tester, find.text('Save schedule'));
  await snap(tester, '05-protected-booked-slot');
  await mount(
    tester,
    HomeCollectionAdminPage(store: DispatchDemoStore()),
    desktop: true,
  );
  await tap(tester, find.text('Assign collector'));
  await snap(tester, '06-assignment-timetable-check');
  await mount(
    tester,
    BookingPage(
      active: true,
      onBooked: (_) {},
      onOpenProfile: () {},
      requestedQuote: quote,
      requestVersion: 1,
      accountStore: ShotAccountStore(),
      appraisalStore: ShotAppraisalStore(),
      bookingStore: ShotBookingStore(
        slots: const [
          SlotAvailability(
            slot: '09:00-11:00',
            capacity: 2,
            booked: 1,
            available: 1,
          ),
          SlotAvailability(
            slot: '11:00-13:00',
            capacity: 1,
            booked: 1,
            available: 0,
          ),
          SlotAvailability(
            slot: '14:00-16:00',
            capacity: 0,
            booked: 0,
            available: 0,
          ),
          SlotAvailability(
            slot: '16:00-18:00',
            capacity: 1,
            booked: 0,
            available: 1,
          ),
        ],
      ),
    ),
  );
  await tap(tester, find.byKey(const Key('booking-date')));
  await tap(tester, find.text('OK'));
  await tester.ensureVisible(find.text('No service'));
  await tester.pumpAndSettle();
  await snap(tester, '23-customer-slot-capacity');
  await tap(tester, find.widgetWithText(ChoiceChip, '09:00 - 11:00'));
  for (final key in ['wipe-removal', 'wipe-reset', 'booking-acknowledge']) {
    await tap(tester, find.byKey(Key(key)));
  }
  await tap(tester, find.text('Bank'));
  await tap(tester, find.byKey(const Key('payout-bank')));
  await tap(tester, find.text('Maybank').last);
  await tester.enterText(find.byKey(const Key('payout-name')), 'Demo Customer');
  await tester.enterText(find.byKey(const Key('payout-account')), '12.3456');
  await tap(tester, find.byKey(const Key('confirm-booking')));
  await tester.ensureVisible(find.byKey(const Key('payout-account')));
  await tester.pumpAndSettle();
  await snap(tester, '27-bank-account-validation');
  await mount(
    tester,
    HomeCollectionCollectorPage(
      view: 4,
      store: hc.FakeCollectionStore(hc.jobWithStatus('assigned')),
      scheduleStore: MemoryScheduleStore()..onlySelf = true,
    ),
  );
  await snap(tester, '24-collector-schedule-entry');
}

Future<void> captureEmailAndReturns(WidgetTester tester) async {
  final fixture = ShotEmailFixture()
    ..owner = true
    ..rows = [
      delivery('demo-sent', 'sent'),
      delivery(
        'demo-retry',
        'failed',
        error: 'SMTP rejected the message or connection.',
      ),
    ];
  await tester.runAsync(fixture.signIn);
  await mount(
    tester,
    SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: NotificationEmailAdminPanel(client: fixture.client),
    ),
    desktop: true,
  );
  await snap(tester, '25-email-delivery-panel');
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(fixture.client.dispose);
  final returned = am.FakeAdminMarketStore()
    ..orderStatus = 'refunded'
    ..paymentStatus = 'refunded'
    ..request = ReturnRequest(
      returnId: 'return-1',
      orderId: '12345678-0000-0000-0000-000000000000',
      requestType: 'return',
      reasonCode: 'defective',
      details: 'Screen flickers at low brightness.',
      status: 'refunded',
      requestedAt: DateTime(2026, 11, 1),
      refundState: 'succeeded',
      refundAmount: 1199,
      refundRef: 're_demo_refund',
      refundedAt: DateTime(2026, 11, 2),
      receivedAt: DateTime(2026, 11, 2),
    );
  await mount(
    tester,
    AdminMarketplaceOrdersPage(store: returned),
    desktop: true,
  );
  await snap(tester, '26-return-inspection-before-relist');
}
