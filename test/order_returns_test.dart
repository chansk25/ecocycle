import 'support/notice_helpers.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/services/document_store.dart';
import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:ecocycle/src/services/receipt_pdf.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const orderId = 'abcdef12-0000-4000-8000-000000000001';

MarketplaceOrder order({
  String status = 'processing',
  DateTime? completedAt,
  DateTime? receivedAt,
  String paymentStatus = 'paid',
  String? courier,
  String? tracking,
  ReturnRequest? request,
}) => MarketplaceOrder(
  orderId: orderId,
  totalAmount: 1299,
  status: status,
  createdAt: DateTime(2026, 10, 10, 10),
  deliveryAddress: '18 Jalan Maju, Segamat',
  shippedAt: status == 'processing' ? null : DateTime(2026, 10, 11),
  completedAt: completedAt,
  customerReceivedAt: receivedAt,
  courierName: courier,
  trackingNo: tracking,
  returnRequest: request,
  payment: MarketplacePayment(
    paymentId: 'fedcba98-0000-4000-8000-000000000002',
    orderId: orderId,
    paymentMethod: 'stripe_checkout',
    amount: 1299,
    paymentStatus: paymentStatus,
    paidAt: DateTime(2026, 10, 10, 10, 5),
    transactionRef: 'pi_3Test',
  ),
  items: const [
    MarketplaceOrderItem(
      productId: 'product-1',
      productName: 'Refurbished iPhone 13',
      quantity: 1,
      price: 1299,
      subtotal: 1299,
      grade: 'A',
      capacity: '128GB',
      warrantyMonths: 3,
    ),
  ],
);

class ReturnStore implements MarketplaceStore {
  ReturnStore(this.current);

  MarketplaceOrder current;
  final calls = <String>[];
  bool failReload = false;

  @override
  Future<void> requestReturn(
    String orderId,
    String reasonCode,
    String details,
  ) async {
    calls.add('$orderId:$reasonCode:$details');
    current = order(
      status: current.status,
      completedAt: current.completedAt,
      request: ReturnRequest(
        returnId: 'return-1',
        orderId: orderId,
        requestType: current.status == 'processing' ? 'cancel' : 'return',
        reasonCode: reasonCode,
        details: details,
        status: 'requested',
        requestedAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<void> acknowledgeDelivery(String id) async {
    calls.add('received');
    current = order(
      status: current.status,
      completedAt: current.completedAt,
      receivedAt: DateTime.now(),
      request: current.returnRequest,
    );
  }

  @override
  Future<void> withdrawReturn(String id) async {
    calls.add('withdraw');
    final r = current.returnRequest!;
    current = order(
      status: current.status,
      completedAt: current.completedAt,
      receivedAt: current.customerReceivedAt,
      request: ReturnRequest(
        returnId: id,
        orderId: r.orderId,
        requestType: r.requestType,
        reasonCode: r.reasonCode,
        details: r.details,
        status: 'withdrawn',
        requestedAt: r.requestedAt,
      ),
    );
  }

  @override
  Future<List<MarketplaceOrder>> loadOrders({
    bool admin = false,
    String? orderId,
    String? returnId,
  }) async {
    if (failReload) throw StateError('offline');
    return [current];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryDocuments implements DocumentStore {
  String? fileName;
  Uint8List? bytes;
  String? mimeType;

  @override
  Future<void> saveAndOpen(
    String fileName,
    Uint8List bytes,
    String mimeType,
  ) async {
    this.fileName = fileName;
    this.bytes = bytes;
    this.mimeType = mimeType;
  }
}

Future<void> pumpDetail(
  WidgetTester tester,
  MarketplaceOrder value, {
  MarketplaceStore? store,
  DocumentStore? documents,
  VoidCallback? onChanged,
}) async {
  tester.view.physicalSize = const Size(600, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: OrderDetailPage(
        order: value,
        store: store,
        documents: documents,
        onChanged: onChanged,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'customer acknowledges delivered parcel, withdraws pending return and can reapply',
    (t) async {
      final now = DateTime.now();
      final store = ReturnStore(
        order(
          status: 'completed',
          completedAt: now,
          request: ReturnRequest(
            returnId: 'r',
            orderId: orderId,
            requestType: 'return',
            reasonCode: 'other',
            details: 'A test request.',
            status: 'requested',
            requestedAt: now,
          ),
        ),
      );
      await pumpDetail(t, store.current, store: store);
      Future<void> tap(String label) async {
        await dismissNotice(t);
        final f = find.text(label);
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('I have received my order');
      await tap('Confirm receipt');
      expect(find.text('Receipt confirmed by you'), findsOneWidget);
      await tap('Withdraw return request');
      await tap('Withdraw return');
      expect(store.calls, ['received', 'withdraw']);
      expect(find.text('Withdrawn by customer'), findsOneWidget);
      expect(find.text('Request a return'), findsOneWidget);
      expect(find.text('Withdraw return request'), findsNothing);
    },
  );
  testWidgets(
    'Return tracking stays usable on a phone with the keyboard open',
    (tester) async {
      final now = DateTime.now();
      final approved = order(
        status: 'completed',
        completedAt: now,
        request: ReturnRequest(
          returnId: 'physical-return',
          orderId: orderId,
          requestType: 'return',
          reasonCode: 'defective',
          details: 'Device loses power.',
          status: 'approved',
          requestedAt: now,
          returnAddress: 'EcoCycle Returns, Segamat',
          shipBy: now.add(const Duration(days: 7)),
        ),
      );
      await pumpDetail(tester, approved, store: ReturnStore(approved));
      tester.view.physicalSize = const Size(360, 720);
      await tester.pumpAndSettle();
      final add = find.byKey(const Key('add-return-tracking'));
      await tester.dragUntilVisible(
        add.hitTestable(),
        find.byType(Scrollable).first,
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      final number = find.byKey(const Key('return-number'));
      await tester.ensureVisible(number);
      await tester.pumpAndSettle();
      await tester.enterText(number, '?');
      tester.view.viewInsets = const FakeViewPadding(bottom: 254);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final save = find.byKey(const Key('submit-return-shipment'));
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.textContaining('4–60 letters'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test('return window follows delivery and payment state', () {
    final now = DateTime(2026, 10, 20);
    expect(order().requestTypeAvailable(now: now), 'cancel');
    expect(order(status: 'shipped').requestTypeAvailable(now: now), isNull);
    expect(
      order(
        status: 'completed',
        completedAt: DateTime(2026, 10, 14),
      ).requestTypeAvailable(now: now),
      'return',
    );
    expect(
      order(
        status: 'completed',
        completedAt: DateTime(2026, 10, 13),
      ).requestTypeAvailable(now: now),
      isNull,
    );
    expect(
      order(paymentStatus: 'refunded').requestTypeAvailable(now: now),
      isNull,
    );
  });

  test('a declined cancellation still allows one return', () {
    final now = DateTime(2026, 10, 20);
    ReturnRequest declined(String type, {String status = 'rejected'}) =>
        ReturnRequest(
          returnId: 'r-$type',
          orderId: orderId,
          requestType: type,
          reasonCode: 'other',
          details: 'Some reason text here.',
          status: status,
          requestedAt: DateTime(2026, 10, 12),
        );
    final delivered = DateTime(2026, 10, 18);
    expect(
      order(
        status: 'completed',
        completedAt: delivered,
        request: declined('cancel'),
      ).requestTypeAvailable(now: now),
      'return',
    );
    expect(
      order(request: declined('cancel')).requestTypeAvailable(now: now),
      isNull,
    );
    expect(
      order(
        status: 'completed',
        completedAt: delivered,
        request: declined('return'),
      ).requestTypeAvailable(now: now),
      isNull,
    );
    expect(
      order(
        status: 'completed',
        completedAt: delivered,
        request: declined('return', status: 'requested'),
      ).requestTypeAvailable(now: now),
      isNull,
    );
  });

  testWidgets('a saved request is not offered again if the refresh fails', (
    tester,
  ) async {
    final store = ReturnStore(order())..failReload = true;
    await pumpDetail(tester, store.current, store: store);
    await tester.tap(find.byKey(const Key('request-return')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('return-details')),
      'Ordered the wrong colour by mistake.',
    );
    await tester.tap(find.byKey(const Key('send-return')));
    await tester.pumpAndSettle();
    expect(store.calls, hasLength(1));
    expect(find.byKey(const Key('request-return')), findsNothing);
    expect(find.textContaining('Cancellation requested.'), findsOneWidget);
  });

  test('order rows map tracking and the return request', () {
    final mapped = MarketplaceOrder.fromMap({
      'order_id': orderId,
      'total_amount': 1299,
      'order_status': 'refunded',
      'created_at': '2026-10-10T02:00:00Z',
      'delivery_address': '18 Jalan Maju, Segamat',
      'courier_name': 'J&T Express',
      'tracking_no': 'JT630012345678',
      'order_item': [],
      'payment': {
        'payment_status': 'refunded',
        'amount': 1299,
        'transaction_ref': 'pi_1',
      },
      'return_request': {
        'return_id': 'return-1',
        'order_id': orderId,
        'request_type': 'return',
        'reason_code': 'defective',
        'details': 'Screen flickers all the time',
        'status': 'refunded',
        'requested_at': '2026-10-15T02:00:00Z',
        'refund_amount': 1299,
        'refund_ref': 're_1',
        'refunded_at': '2026-10-16T02:00:00Z',
      },
    });
    expect(mapped.courierName, 'J&T Express');
    expect(mapped.trackingNo, 'JT630012345678');
    expect(mapped.returnRequest!.statusLabel, 'Refunded');
    expect(mapped.returnRequest!.refundAmount, 1299);
  });

  testWidgets('a processing order can be cancelled with a reason', (
    tester,
  ) async {
    final store = ReturnStore(order());
    var changed = 0;
    await pumpDetail(
      tester,
      store.current,
      store: store,
      onChanged: () => changed++,
    );
    expect(
      find.text('Possible until EcoCycle ships the order.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('request-return')));
    await tester.pumpAndSettle();
    expect(find.text('Cancel this order?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('send-return')));
    await tester.pumpAndSettle();
    expect(
      find.text('Describe the problem (10-1000 characters).'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const Key('return-details')),
      'Ordered the wrong colour by mistake.',
    );
    await tester.tap(find.byKey(const Key('send-return')));
    await tester.pumpAndSettle();
    expect(store.calls, [
      '$orderId:changed_mind:Ordered the wrong colour by mistake.',
    ]);
    expect(changed, 1);
    expect(find.byKey(const Key('request-status')), findsOneWidget);
    expect(find.text('Waiting for review'), findsOneWidget);
    expect(find.byKey(const Key('request-return')), findsNothing);
  });

  testWidgets('a shipped order shows its courier and tracking number', (
    tester,
  ) async {
    await pumpDetail(
      tester,
      order(status: 'shipped', courier: 'Pos Laju', tracking: 'EN123456789MY'),
    );
    expect(find.text('Pos Laju'), findsOneWidget);
    expect(find.text('EN123456789MY'), findsOneWidget);
    expect(find.byKey(const Key('request-return')), findsNothing);
  });

  testWidgets('a declined request shows the admin reason', (tester) async {
    await pumpDetail(
      tester,
      order(
        status: 'completed',
        completedAt: DateTime.now().subtract(const Duration(days: 2)),
        request: ReturnRequest(
          returnId: 'return-1',
          orderId: orderId,
          requestType: 'return',
          reasonCode: 'changed_mind',
          details: 'I no longer need it.',
          status: 'rejected',
          requestedAt: DateTime.now(),
          adminNote: 'Change of mind is not covered after delivery.',
        ),
      ),
    );
    expect(find.text('Declined'), findsOneWidget);
    expect(
      find.text('Reason: Change of mind is not covered after delivery.'),
      findsOneWidget,
    );
  });

  testWidgets('only settled payments expose a receipt', (tester) async {
    for (final state in ['pending', 'failed']) {
      final value = order(paymentStatus: state);
      await tester.pumpWidget(const SizedBox());
      await pumpDetail(tester, value, store: ReturnStore(value));
      expect(find.byKey(const Key('view-receipt')), findsNothing);
      expect(find.text('Payment confirmed'), findsNothing);
    }
  });

  testWidgets('the receipt downloads as a PDF in the private folder', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final documents = MemoryDocuments();
    final value = order(
      status: 'completed',
      completedAt: DateTime(2026, 10, 12),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: PaymentReceiptPage(order: value, documents: documents),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('download-receipt')));
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('download-receipt')));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    expect(documents.fileName, 'receipts/RC-FEDCBA98.pdf');
    expect(documents.mimeType, 'application/pdf');
    expect(ascii.decode(documents.bytes!.sublist(0, 5)), '%PDF-');
  });

  test('the PDF receipt is built for refunded orders too', () async {
    final bytes = await buildReceiptPdf(
      order(
        status: 'refunded',
        paymentStatus: 'refunded',
        request: ReturnRequest(
          returnId: 'return-1',
          orderId: orderId,
          requestType: 'cancel',
          reasonCode: 'changed_mind',
          details: 'Ordered the wrong colour.',
          status: 'refunded',
          requestedAt: DateTime(2026, 10, 10),
          refundAmount: 1299,
          refundRef: 're_1',
          refundedAt: DateTime(2026, 10, 11),
        ),
      ),
      generatedAt: DateTime(2026, 10, 22),
    );
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(1000));
  });
}
