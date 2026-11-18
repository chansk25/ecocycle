import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/booking_data.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/screens/customer/activity_page.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/services/notification_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import '../../test/marketplace_page_test.dart' show FakeMarketplaceStore;
import 'screenshot_fixtures.dart';
import 'preview_support.dart';

class _Paged extends ShotNotificationStore
    implements NotificationHistorySource {
  _Paged(super.rows);
  bool marked = false;
  @override
  Future<NotificationPageData> loadPage(AppNotification? before) async {
    if (before == null) {
      return NotificationPageData(rows, marked ? 0 : 1, hasMore: true);
    }
    return NotificationPageData([
      AppNotification(
        id: 'old',
        category: 'collection',
        eventKey: 'booking_confirmed',
        title: 'Pickup confirmed',
        body: 'Your pickup slot has been confirmed.',
        createdAt: DateTime(2026, 10, 18),
        readAt: marked ? DateTime(2026, 11, 18) : null,
      ),
    ], marked ? 0 : 1);
  }

  @override
  Future<void> markAllRead() async {
    marked = true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadPreviewFonts);
  final output = Directory(
    '${previewDirectory("presentation-fixes-2026-11-18")}/screenshots',
  );
  final key = GlobalKey();
  Future<void> mount(WidgetTester t, Widget page, {double height = 820}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(400, height);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: page,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> capture(WidgetTester t, String name) async {
    expect(t.takeException(), isNull);
    final box = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await t.runAsync(() async {
      final image = await box.toImage(pixelRatio: 1.5);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await output.create(recursive: true);
        await File(
          '${output.path}/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });
  }

  final date = DateTime(2026, 10, 25, 10, 30);
  final devices = [
    'Apple iPhone 15 Pro 256GB',
    'Samsung Galaxy S23 256GB',
    'Xiaomi Pad 6 128GB',
  ];
  final bookings = List.generate(
    3,
    (i) => BookingAppointment(
      bookingId: 'ec0c0000-0000-4000-8000-00000000030${i + 1}',
      customerId: 'customer',
      itemId: 'item-$i',
      pickupAddress: 'Segamat, Johor',
      pickupDate: date,
      pickupTime: '09:00-11:00',
      bookingStatus: 'completed',
      createdAt: date,
      deviceName: devices[i],
      wipeConsent: DataWipeConsent(
        consentedAt: date,
        certificateRequested: true,
        certifiedAt: date.add(const Duration(days: 3)),
      ),
    ),
  );
  testWidgets(
    'Three legacy booking cards and issued certificate without timestamps',
    (t) async {
      await mount(
        t,
        Scaffold(
          body: ActivityPage(
            active: true,
            onBook: (_) {},
            bookingStore: ShotBookingStore(bookings: bookings),
            appraisalStore: ShotAppraisalStore(),
          ),
        ),
        height: 1230,
      );
      for (var n = 301; n <= 303; n++) {
        expect(find.textContaining('BK-DEMO-$n'), findsWidgets);
      }
      await capture(t, 'bookings');
      await t.tap(find.text('View wipe certificate').first);
      await t.pumpAndSettle();
      expect(find.text('Not recorded'), findsNWidgets(2));
      await capture(t, 'legacy-certificate');
    },
  );
  testWidgets(
    'Older unread alert counts on first page, and confirmed mark all clears it',
    (t) async {
      final store = _Paged(
        List.generate(
          100,
          (i) => AppNotification(
            id: 'message-$i',
            category: 'collection',
            eventKey: 'booking_confirmed',
            title: [
              'Pickup confirmed',
              'Collector assigned',
              'Inspection ready',
            ][i % 3],
            body: [
              'Your pickup slot has been confirmed.',
              'View your collection in Activity.',
              'Your inspection report is available.',
            ][i % 3],
            createdAt: date,
            readAt: date,
          ),
        ),
      );
      await mount(t, NotificationCenterPage(store: store));
      expect(find.text('1 new'), findsOneWidget);
      await capture(t, 'notification-unread');
      await t.tap(find.text('Older notifications'));
      await t.pumpAndSettle();
      expect(find.text('Pickup confirmed'), findsOneWidget);
      await t.tap(find.text('Mark all read'));
      await t.pumpAndSettle();
      expect(find.text('All read'), findsOneWidget);
      await capture(t, 'notification-read');
      await t.tap(find.text('Newer notifications'));
      await t.pumpAndSettle();
      expect(find.text('All read'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('Demo iPhone detail loads its bundled device image', (t) async {
    const id = 'ec0c0000-0000-4000-8000-000000000601';
    final phone = MarketplaceProduct(
      productId: id,
      itemId: 'item',
      refurbishmentId: 'refurb',
      productName: '[DEMO] Apple iPhone 15 Pro 256GB',
      price: 2499,
      productStatus: 'available',
      stockQuantity: 1,
      category: 'Smartphone',
      brand: 'Apple',
      grade: 'A',
      capacity: '256GB',
      warrantyMonths: 3,
      batteryHealth: 91,
      diagnostics:
          'Display and buttons tested; battery replaced; all radios pass.',
      imageAsset: marketplaceDemoImage(id),
    );
    await mount(
      t,
      Scaffold(
        body: MarketplacePage(store: FakeMarketplaceStore(listings: [phone])),
      ),
    );
    await t.runAsync(
      () => precacheImage(
        AssetImage(phone.imageAsset),
        t.element(find.byType(MarketplacePage)),
      ),
    );
    await t.tap(find.byKey(const Key('market-product-$id')));
    await t.pumpAndSettle();
    expect(find.text('Product detail'), findsOneWidget);
    expect(find.image(AssetImage(phone.imageAsset)), findsWidgets);
    await capture(t, 'demo-iphone');
  });
}
