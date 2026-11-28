// Real screens using local order fixtures and sample device photos.
import 'dart:ui' as ui;
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/screens/collector/onsite_inspection_page.dart';
import 'package:ecocycle/src/screens/admin/marketplace_admin_page.dart';
import 'package:ecocycle/src/screens/shared/buyback_payment_page.dart';
import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/inspection_gallery.dart';
import '../../test/buyback_accounts_test.dart' as payments;
import '../../test/marketplace_admin_test.dart' as admin;
import '../../test/order_returns_test.dart' as orders;
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import '../../test/onsite_appraisal_flow_test.dart' as inspection;
import '../../test/home_collection_test.dart' as jobs;
import 'design_screenshots_test.dart' as fonts;
import 'onsite_appraisal_screenshots_test.dart' as capture;

class ReviewFixture extends admin.FakeAdminMarketStore
    implements CheckoutReviewStore {
  @override
  Future<List<Map<String, dynamic>>> reviewQueue() async => [];
  @override
  Future<String> checkPayment(String id, {String? sessionId}) async =>
      'No change.';
}

class ParcelFixture extends orders.ReturnStore implements ParcelIssueStore {
  ParcelFixture(super.current);
  @override
  Future<void> reviewParcel(String orderId, {String? resolution}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  for (final dark in [false, true]) {
    testWidgets(
      'inspection evidence, transfer actions and admin payment queues dark=$dark',
      (t) async {
        final mode = dark ? 'dark' : 'light';
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        Future<void> mount(Widget screen, Size size) async {
          t.view.physicalSize = size;
          await t.pumpWidget(
            RepaintBoundary(
              key: capture.boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: dark ? AppTheme.dark : AppTheme.light,
                home: screen,
              ),
            ),
          );
          await t.pumpAndSettle();
        }

        Future<Uint8List> photo(String name) async => (await rootBundle.load(
          'assets/marketplace/$name',
        )).buffer.asUint8List();
        final screenSample = Platform.environment['ECOCYCLE_QA_SCREEN_PHOTO'];
        final primary = screenSample == null
            ? await photo('iphone_15_pro.png')
            : (await t.runAsync(() => File(screenSample).readAsBytes()))!;
        final supporting = await photo('iphone15pro_camera.jpg');
        for (final bytes in [primary, supporting]) {
          final decoded = await t.runAsync(
            () => ui.instantiateImageCodec(bytes).then((codec) async {
              final frame = await codec.getNextFrame();
              codec.dispose();
              return frame.image;
            }),
          );
          final url = bytes == primary
              ? 'https://example.invalid/screen.jpg'
              : 'https://example.invalid/handover.jpg';
          PaintingBinding.instance.imageCache.putIfAbsent(
            NetworkImage(url),
            () => OneFrameImageStreamCompleter(
              Future.value(ImageInfo(image: decoded!.clone())),
            ),
          );
          PaintingBinding.instance.imageCache.putIfAbsent(
            MemoryImage(bytes),
            () => OneFrameImageStreamCompleter(
              Future.value(ImageInfo(image: decoded!)),
            ),
          );
        }
        await mount(
          OnsiteInspectionPage(
            job: jobs.jobWithStatus('arrived'),
            store: inspection.PriceInspectionStore(),
            chooseProof: () async => primary,
            chooseSupporting: (_) async => [supporting],
            photoAnalyzer: inspection.InspectionAnalyzer()
              ..prediction = 'no_obvious_crack',
          ),
          const Size(390, 860),
        );
        await inspection.fillInspection(t);
        await inspection.inspectionTap(t, find.text('Add screen photo'));
        await inspection.inspectionTap(
          t,
          find.textContaining('Add supporting photos'),
        );
        await capture.show(t, find.text('Change screen photo'));
        expect(find.text('Supporting photo 1'), findsOneWidget);
        await capture.snap(t, '$mode-collector-photos');
        await mount(
          InspectionGallery(
            paths: const ['screen', 'handover'],
            evidence: const [
              {'stage': 'handover'},
            ],
            resolve: (path) async => 'https://example.invalid/$path.jpg',
            fullscreen: true,
          ),
          const Size(1000, 660),
        );
        await t.tap(find.byTooltip('Next photo'));
        await t.pumpAndSettle();
        expect(find.text('Handover photo · 2/2'), findsOneWidget);
        await t.tap(find.byTooltip('Zoom in'));
        await t.pumpAndSettle();
        expect(
          t
              .widget<InteractiveViewer>(find.byType(InteractiveViewer))
              .transformationController!
              .value
              .getMaxScaleOnAxis(),
          1.5,
        );
        await capture.snap(t, '$mode-admin-gallery');
        final payouts = payments.MemoryPayoutStore()..paid();
        payouts.data['receipt_due_at'] = '2026-11-30T08:00:00Z';
        await mount(
          BuybackPaymentPage(
            bookingId: payouts.data['booking_id'] as String,
            store: payouts,
          ),
          const Size(390, 860),
        );
        await capture.show(t, find.text('Automatic confirmation'));
        await capture.snap(t, '$mode-transfer-receipt');
        final delivered = DateTime.utc(2026, 11, 27, 8);
        final sample = orders.order(
          status: 'completed',
          completedAt: delivered,
        );
        final parcel = MarketplaceOrder(
          orderId: sample.orderId,
          totalAmount: sample.totalAmount,
          status: sample.status,
          createdAt: delivered.subtract(const Duration(days: 2)),
          shippedAt: delivered.subtract(const Duration(days: 1)),
          deliveryAddress: sample.deliveryAddress,
          items: sample.items,
          payment: sample.payment,
          completedAt: delivered,
          receiptDueAt: delivered.add(const Duration(hours: 72)),
          courierName: 'J&T Express',
          trackingNo: 'QA123456789',
        );
        await mount(
          OrderDetailPage(order: parcel, store: ParcelFixture(parcel)),
          const Size(390, 860),
        );
        await capture.show(t, find.text('Automatic confirmation'));
        expect(find.text('Parcel not received'), findsOneWidget);
        await capture.snap(t, '$mode-parcel-receipt');
        await mount(
          Scaffold(
            body: AdminMarketplaceOrdersPage(
              store: ReviewFixture(),
              initialFilter: 'reconcile',
            ),
          ),
          const Size(1120, 620),
        );
        expect(find.text('Payments'), findsOneWidget);
        await capture.snap(t, '$mode-admin-payments');
      },
    );
  }
}
