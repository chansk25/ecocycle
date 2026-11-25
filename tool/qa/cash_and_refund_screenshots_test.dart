import 'package:ecocycle/src/screens/customer/booking_page.dart';
import 'package:ecocycle/src/models/collector_schedule.dart'
    show kualaLumpurToday;
import 'package:ecocycle/src/models/booking_data.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/screens/customer/activity_page.dart';
import 'package:ecocycle/src/screens/customer/my_orders_page.dart';
import 'screenshot_fixtures.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/screens/shared/buyback_payment_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import '../../test/order_returns_test.dart' as returns;
import '../../test/marketplace_page_test.dart' as market;
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import '../../test/buyback_accounts_test.dart' as cash;
import 'preview_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final dark in [false, true]) {
    testWidgets(
      'Return details and cash acknowledgement on a phone dark=$dark',
      (t) async {
        await t.runAsync(loadPreviewFonts);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final theme = dark ? AppTheme.dark : AppTheme.light;
        final mode = dark ? 'dark' : 'light';
        final root = Directory(
          Platform.environment['ECOCYCLE_QA_SCREENSHOT_DIR'] ??
              previewDirectory('review-fixes'),
        );
        Future<void> render(
          String name,
          Widget page, {
          String? focus,
          Future<void> Function()? prepare,
        }) async {
          final key = GlobalKey();
          await t.pumpWidget(
            RepaintBoundary(
              key: key,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme,
                home: page,
              ),
            ),
          );
          await t.pumpAndSettle();
          if (prepare != null) await prepare();
          if (focus != null) {
            await Scrollable.ensureVisible(
              t.element(find.text(focus).first),
              alignment: .48,
            );
            await t.pumpAndSettle();
          }
          expect(t.takeException(), isNull);
          final box =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await t.runAsync(() async {
            await root.create(recursive: true);
            final image = await box.toImage(pixelRatio: 1.5);
            try {
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File(
                '${root.path}/$mode-$name.png',
              ).writeAsBytes(bytes!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }

        await render(
          'before-stripe',
          Scaffold(
            body: MarketplacePage(
              store: market.FakeMarketplaceStore(),
              requestedProductId: 'p1',
              requestVersion: 1,
            ),
          ),
          prepare: () async {
            await market.tapVisible(t, find.text('Buy now'));
          },
          focus: 'Secure checkout with Stripe',
        );
        final reconciliation = market.FakeMarketplaceStore(
          syncState: MarketplaceCheckoutState(
            kind: MarketplaceCheckoutStateKind.open,
            checkoutId: 'qa-checkout',
            url: Uri.parse('https://checkout.stripe.com/test'),
          ),
          orders: [
            MarketplaceOrder(
              orderId: '12345678-qa',
              checkoutId: 'qa-checkout',
              totalAmount: 12,
              status: 'refunded',
              createdAt: DateTime.utc(2026, 11, 25),
              deliveryAddress: 'QA address',
              items: const [],
            ),
          ],
        );
        await render(
          'reconciled-payment',
          Scaffold(body: MarketplacePage(store: reconciliation)),
          prepare: () async {
            reconciliation.syncState = const MarketplaceCheckoutState(
              kind: MarketplaceCheckoutStateKind.paid,
              checkoutId: 'qa-checkout',
            );
            await market.tapVisible(
              t,
              find.byKey(const Key('market-recover-payment')),
            );
            expect(
              find.text('ORD-12345678 has been refunded.'),
              findsOneWidget,
            );
          },
        );
        final value = returns.order(
          status: 'refunded',
          paymentStatus: 'refunded',
          completedAt: DateTime.utc(2026, 11, 22),
          request: ReturnRequest(
            returnId: 'sample',
            orderId: returns.orderId,
            requestType: 'return',
            reasonCode: 'defective',
            details: 'Device does not charge.',
            status: 'refunded',
            requestedAt: DateTime.utc(2026, 11, 23),
            refundAmount: 1299,
            refundRef: 'QA-REFUND-01',
            refundedAt: DateTime.utc(2026, 11, 25, 2),
          ),
        );
        await render(
          'refund',
          OrderDetailPage(order: value, store: returns.ReturnStore(value)),
        );
        expect(
          find.text('Refunded to original payment method').hitTestable(),
          findsOneWidget,
        );
        expect(find.text('Original delivery'), findsOneWidget);
        await render(
          'orders-after-return',
          MyOrdersPage(store: market.FakeMarketplaceStore(orders: [value])),
        );
        final day = DateTime(2026, 11, 27);
        await render(
          'cancelled-certificate',
          Scaffold(
            body: ActivityPage(
              active: true,
              onBook: (_) {},
              bookingStore: ShotBookingStore(
                bookings: [
                  BookingAppointment(
                    bookingId: '4a272e65-qa',
                    customerId: 'qa',
                    itemId: 'qa-phone',
                    deviceName: 'Asus ROG Phone 9 Pro 512GB',
                    pickupAddress: 'Segamat, Johor',
                    pickupDate: day,
                    pickupTime: '11:00-13:00',
                    bookingStatus: 'cancelled',
                    createdAt: day,
                    wipeConsent: DataWipeConsent(
                      consentedAt: day,
                      certificateRequested: true,
                    ),
                  ),
                ],
              ),
              appraisalStore: ShotAppraisalStore(),
            ),
          ),
          focus: 'Certificate not issued · pickup cancelled',
        );
        expect(find.textContaining('waiting for device'), findsNothing);
        await render(
          'malaysia-calendar',
          Scaffold(
            body: BookingPage(
              active: true,
              onBooked: (_) {},
              onOpenProfile: () {},
              requestedQuote: makeQuote(),
              bookingStore: ShotBookingStore(),
              accountStore: ShotAccountStore(),
              appraisalStore: ShotAppraisalStore(),
            ),
          ),
          prepare: () async {
            await market.tapVisible(t, find.byKey(const Key('booking-date')));
            final calendar = t.widget<CalendarDatePicker>(
              find.byType(CalendarDatePicker),
            );
            expect(calendar.currentDate, kualaLumpurToday());
            expect(
              calendar.firstDate,
              kualaLumpurToday().add(const Duration(days: 1)),
            );
          },
        );
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        final payouts = cash.MemoryPayoutStore()..paid();
        payouts.data.addAll({
          'method': 'cash',
          'collection_status': 'awaiting_customer',
          'proof_path': null,
          'receipt': {...cash.qaReceipt(), 'method': 'cash'},
        });
        await render(
          'confirm-cash',
          BuybackPaymentPage(bookingId: cash.qaBooking, store: payouts),
          focus: 'Confirm cash received',
        );
        expect(
          find.text('Confirm cash received').hitTestable(),
          findsOneWidget,
        );
        payouts.data['collection_status'] = 'completed';
        await render(
          'historical-cash',
          BuybackPaymentPage(
            bookingId: cash.qaBooking,
            store: payouts,
            readOnly: true,
          ),
          focus: 'Not recorded for this past collection',
        );
      },
    );
  }
}
