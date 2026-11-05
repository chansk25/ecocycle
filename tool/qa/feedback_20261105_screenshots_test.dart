// Actual Flutter pages with isolated fixtures. No Supabase/Stripe writes.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/admin/marketplace_admin_page.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/services/notification_store.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import '../../test/marketplace_admin_test.dart' as market;
import '../../test/support/notice_helpers.dart';
import 'typography_screenshots_test.dart' as harness;
import 'design_screenshots_test.dart' as fonts;

class NoticeFixture implements NotificationStore {
  @override
  Stream<List<AppNotification>> watch() => Stream.value(
    List.generate(
      100,
      (i) => AppNotification(
        id: '$i',
        category: i.isEven ? 'market' : 'collection',
        eventKey: i.isEven ? 'refund_completed' : 'collector_arrived',
        title: i.isEven ? 'Refund sent' : 'Your collector has arrived',
        body: i.isEven
            ? 'RM 599.00 was refunded to your original payment method. Open your order for the refund details.'
            : 'Your collector is at the pickup point. Open Activity to show your handover code.',
        createdAt: DateTime(2026, 11, 5).subtract(Duration(hours: i)),
      ),
    ),
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> screenshot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final boundary =
      harness.boundaryKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final folder = Directory(
      '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/feedback-2026-11-05/screenshots',
    );
    await folder.create(recursive: true);
    await File(
      '${folder.path}/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('Feedback pages ${mode.name}', (tester) async {
      final store = market.FakeAdminMarketStore()
        ..draft = const MarketplaceListingDraft(
          product: MarketplaceProduct(
            productId: 'returned',
            itemId: 'item-2',
            refurbishmentId: 'refurb',
            productName: 'Samsung Galaxy S22 128GB',
            price: 599,
            productStatus: 'archived',
            stockQuantity: 1,
            category: 'Phone',
            brand: 'Samsung',
            grade: 'B',
            capacity: '128GB',
            warrantyMonths: 3,
            batteryHealth: 88,
            diagnostics:
                'Display, cameras, charging and connectivity checked. All functions passed.',
            imagePath: 'original/photo.jpg',
            imageAsset: 'assets/marketplace/phone_graphite.png',
            returnState: 'passed',
          ),
          conditionAfter:
              'Clean housing with minor marks. All functions working.',
          repairNote:
              'Battery checked, device cleaned and factory reset completed.',
          refurbishmentCost: 75,
        );
      await harness.mount(
        tester,
        AdminMarketplacePage(store: store),
        mode,
        width: 1200,
        height: 1120,
      );
      await tapAfterNotice(tester, find.text('Ready to refurbish'));
      await tester.pumpAndSettle();
      await tapAfterNotice(tester, find.text('List'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => precacheImage(
          const AssetImage('assets/marketplace/phone_graphite.png'),
          tester.element(find.byType(AdminMarketplacePage)),
        ),
      );
      await screenshot(tester, '${mode.name}-01-relist');
      await tester.tap(find.byKey(const Key('dialog-cancel')));
      await tester.pumpAndSettle();
      AppNotice.show(
        tester.element(find.byType(AdminMarketplacePage)),
        'The product has been added to your cart.',
        title: 'Added to cart',
        kind: NoticeKind.success,
      );
      await screenshot(tester, '${mode.name}-02-small-dialog');
      await tester.tap(find.byTooltip('Close dialog'));
      await tester.pumpAndSettle();
      await harness.mount(
        tester,
        NotificationCenterPage(store: NoticeFixture()),
        mode,
        width: 390,
        height: 844,
        scaffold: false,
      );
      await screenshot(tester, '${mode.name}-03-notifications');
      await tester.fling(find.byType(ListView), const Offset(0, 350), 1000);
      await tester.pumpAndSettle();
      await screenshot(tester, '${mode.name}-04-after-refresh');
      await tester.pumpWidget(const SizedBox());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }
}
