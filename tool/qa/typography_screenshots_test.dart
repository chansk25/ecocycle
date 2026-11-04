// Real production widgets with isolated fixtures. No Supabase writes.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/models/pickup_exception_data.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/screens/admin/home_collection_admin_page.dart';
import 'package:ecocycle/src/screens/collector/home_collection_collector_page.dart';
import 'package:ecocycle/src/screens/customer/booking_confirmation_page.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import 'package:ecocycle/src/screens/customer/pickup_exception_page.dart';
import 'package:ecocycle/src/screens/customer/profile_page.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/pickup_exception_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/theme/appearance.dart';
import '../../test/home_collection_test.dart' as collection;
import '../../test/marketplace_page_test.dart' as market;
import '../../test/profile_page_test.dart' as profile;
import '../../test/support/fake_auth_service.dart';
import '../../test/support/notice_helpers.dart';
import 'design_screenshots_test.dart' as fonts;

const address = '33 Jalan S/J 12, Taman Setia Jaya, 83000 Batu Pahat, Johor';
const explanation =
    'The customer cancelled before inspection. Please arrange a suitable '
    'collection time before returning. No device was handed over and no '
    'payment was made during this visit.';
final tablet = MarketplaceProduct(
  productId: 'typography-tablet',
  itemId: 'item',
  refurbishmentId: 'refurbishment',
  productName: '[DEMO] Xiaomi Pad 6 128GB',
  price: 699,
  productStatus: 'available',
  stockQuantity: 1,
  category: 'Tablet',
  brand: 'Xiaomi',
  grade: 'B',
  capacity: '128GB',
  warrantyMonths: 1,
  batteryHealth: 88,
  diagnostics:
      'Minor back-cover marks; display, speakers and charging tested. '
      'DEMO representative image; not the actual device.',
  listedAt: DateTime(2026, 10, 18),
  imageAsset: 'assets/marketplace/tablet_silver.png',
);

class ExceptionFixture implements PickupExceptionStore {
  @override
  Future<PickupExceptionCase?> customerDetails(String bookingId) async =>
      PickupExceptionCase.fromMap({
        'booking_id': bookingId,
        'booking_status': 'cancelled',
        'pickup_task_id': 'typography-task',
        'reason_code': 'customer_cancelled',
        'reported_at': '2026-10-25T01:12:00Z',
        'case_status': 'closed',
        'resolution': 'customer_cancelled',
        'pickup_address': address,
        'device_name': 'Samsung S23 256GB',
        'customer_note': explanation,
        'contact_attempts': <Object>[],
      });
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final boundaryKey = GlobalKey();
final output = Directory(
  '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/typography-review-2026-11-04/screenshots',
);

Future<void> mount(
  WidgetTester tester,
  Widget page,
  ThemeMode mode, {
  double width = 430,
  double height = 1160,
  double scale = 1,
  bool scaffold = true,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, height);
  final appearance = AppearanceController(initialMode: mode);
  addTearDown(appearance.dispose);
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundaryKey,
      child: AuthScope(
        service: FakeAuthService(),
        child: AppearanceScope(
          controller: appearance,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: mode == ThemeMode.dark ? AppTheme.dark : AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: scaffold ? Scaffold(body: page) : page,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> snap(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: name);
  final boundary =
      boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.4);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await output.create(recursive: true);
    await File(
      '${output.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  // This screenshot runner is a widget test kept alongside other QA tools.
  // ignore: invalid_use_of_visible_for_testing_member
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('real pages with ${mode.name} typography', (tester) async {
      await mount(
        tester,
        PickupExceptionPage(bookingId: 'booking', store: ExceptionFixture()),
        mode,
        scaffold: false,
        height: 1000,
      );
      expect(find.text(explanation), findsOneWidget);
      await snap(tester, '${mode.name}-01-pickup-exception');

      final marketplace = market.FakeMarketplaceStore(listings: [tablet]);
      await mount(
        tester,
        MarketplacePage(
          store: marketplace,
          requestedProductId: tablet.productId,
          requestVersion: 1,
        ),
        mode,
      );
      await tester.runAsync(
        () => precacheImage(
            AssetImage(tablet.imageAsset),
          tester.element(find.byType(MarketplacePage)),
        ),
      );
      expect(find.text('1 month'), findsOneWidget);
      await snap(tester, '${mode.name}-02-product-detail');
      await market.tapVisible(tester, find.byKey(const Key('market-add-cart')));
      await dismissNotice(tester);
      await market.tapVisible(
        tester,
        find.byKey(const Key('market-open-cart')),
      );
      await market.tapVisible(tester, find.byKey(const Key('market-checkout')));
      await snap(tester, '${mode.name}-03-review-order');

      await mount(
        tester,
        BookingConfirmationPage(
          bookingId: 'aabbccdd-1234',
          deviceName: 'Samsung S23 256GB',
          pickupAddress: address,
          pickupDate: DateTime(2026, 11, 10),
          pickupTime: '09:00-11:00',
          payout: const PayoutDetails.cash(),
          certificateRequested: true,
          estimatedPrice: 788,
        ),
        mode,
        scaffold: false,
      );
      await snap(tester, '${mode.name}-04-booking-confirmation');

      await mount(
        tester,
        ProfilePage(
          subsystem: Subsystem.homeCollection,
          store: profile.MemoryAccountStore(
            profile.record('customer', 'Chan Soon Kit'),
          ),
        ),
        mode,
      );
      await snap(tester, '${mode.name}-05-profile');

      await mount(
        tester,
        HomeCollectionAdminPage(
          store: collection.FakeCollectionStore(
            collection.jobWithStatus('confirmed'),
          ),
        ),
        mode,
        width: 1440,
        height: 1080,
      );
      await snap(tester, '${mode.name}-06-admin-collection');

      await mount(
        tester,
        HomeCollectionCollectorPage(
          view: 2,
          store: collection.FakeCollectionStore(
            collection.jobWithStatus('assigned'),
          ),
          trackingStore: collection.FakeTrackingStore(),
        ),
        mode,
      );
      await snap(tester, '${mode.name}-07-collector-verification');

      // Stress cases: actual exception page, narrow screen and enlarged text.
      await mount(
        tester,
        PickupExceptionPage(bookingId: 'booking', store: ExceptionFixture()),
        mode,
        scaffold: false,
        width: 320,
        height: 1500,
        scale: 1.6,
      );
      await snap(tester, '${mode.name}-08-narrow-large-text');
      await tester.pumpWidget(const SizedBox.shrink());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }
}
