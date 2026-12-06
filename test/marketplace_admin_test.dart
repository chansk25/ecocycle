import 'support/notice_helpers.dart';
import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/screens/admin/marketplace_admin_page.dart';
import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const listing = MarketplaceProduct(
  productId: 'product-1',
  itemId: 'item-1',
  refurbishmentId: 'refurb-1',
  productName: 'iPhone 13 128GB',
  price: 1199,
  productStatus: 'available',
  stockQuantity: 1,
  category: 'Smartphone',
  brand: 'Apple',
  grade: 'A',
  capacity: '128GB',
  warrantyMonths: 3,
  batteryHealth: 90,
  diagnostics: 'All basic checks passed',
);

class FakeAdminMarketStore implements MarketplaceStore {
  String orderStatus = 'processing';
  String? courier;
  String? tracking;
  String paymentStatus = 'paid';
  ReturnRequest? request;
  final calls = <String>[];
  List<MarketplaceProduct> listings = [listing];
  MarketplaceListingDraft? draft;
  Map<String, Object?>? published;
  Map<String, ListingCost> costs = const {};
  RefurbishmentNotes? notes;

  @override
  Future<Map<String, ListingCost>> loadListingCosts() async => costs;

  @override
  Future<RefurbishmentNotes?> loadRefurbishmentNotes(String productId) async =>
      notes;

  @override
  Future<MarketplaceListingDraft?> loadListingDraft(String itemId) async =>
      draft;

  @override
  Future<void> publish({
    required String itemId,
    required String conditionAfter,
    required String repairNote,
    required double refurbishmentCost,
    required String productName,
    required double price,
    required String grade,
    required int? batteryHealth,
    required String diagnostics,
    required int warrantyMonths,
    String? imagePath,
    List<String>? extraImagePaths,
    List<String>? expectedExtraImagePaths,
  }) async {
    published = {
      'itemId': itemId,
      'conditionAfter': conditionAfter,
      'repairNote': repairNote,
      'cost': refurbishmentCost,
      'name': productName,
      'price': price,
      'grade': grade,
      'battery': batteryHealth,
      'diagnostics': diagnostics,
      'warranty': warrantyMonths,
      'image': imagePath,
    };
  }

  @override
  Future<List<MarketplaceProduct>> loadProducts({bool admin = false}) async =>
      listings;

  @override
  Future<List<RefurbishmentCandidate>> loadCandidates() async => const [
    RefurbishmentCandidate(
      itemId: 'item-2',
      deviceName: 'Samsung Galaxy S22 128GB',
      conditionBefore: 'Scratched screen, working battery',
    ),
  ];

  @override
  Future<List<MarketplaceOrder>> loadOrders({
    bool admin = false,
    String? orderId,
    String? returnId,
  }) async => [
    MarketplaceOrder(
      orderId: '12345678-0000-0000-0000-000000000000',
      totalAmount: 1199,
      status: orderStatus,
      createdAt: DateTime(2026, 10, 18),
      deliveryAddress: '33 Jalan Setia Jaya',
      courierName: courier,
      trackingNo: tracking,
      returnRequest: request,
      payment: MarketplacePayment(
        paymentId: 'payment-1',
        orderId: '12345678-0000-0000-0000-000000000000',
        paymentMethod: 'stripe_card',
        amount: 1199,
        paymentStatus: paymentStatus,
        paidAt: null,
        transactionRef: 'pi_test_1',
      ),
      items: const [
        MarketplaceOrderItem(
          productId: 'product-1',
          productName: 'iPhone 13 128GB',
          quantity: 1,
          price: 1199,
          subtotal: 1199,
        ),
      ],
    ),
  ];

  @override
  Future<void> confirmDelivery(
    MarketplaceOrder order,
    DateTime deliveredAt,
    String basis,
  ) async {
    const status = 'completed';
    calls.add('advance:$status');
    orderStatus = status;
  }

  @override
  Future<List<String>> saveShipment(
    MarketplaceOrder order,
    String courier,
    String trackingNo, {
    String? reason,
    List<String> checked = const [],
  }) async {
    calls.add('ship:$courier:$trackingNo');
    orderStatus = 'shipped';
    this.courier = courier;
    tracking = trackingNo.toUpperCase();
    return [];
  }

  ReturnRequest _withStatus(String status, {String? note}) => ReturnRequest(
    returnId: request!.returnId,
    orderId: request!.orderId,
    requestType: request!.requestType,
    reasonCode: request!.reasonCode,
    details: request!.details,
    status: status,
    requestedAt: request!.requestedAt,
    adminNote: note ?? request!.adminNote,
    refundAmount: status == 'refunded' ? 1199 : null,
    refundRef: status == 'refunded' ? 're_test_1' : null,
    refundedAt: status == 'refunded' ? DateTime(2026, 10, 21) : null,
  );

  @override
  Future<void> issueReturnInstructions(
    ReturnRequest r,
    String address,
    String note,
  ) async {
    calls.add('instructions');
    request = ReturnRequest(
      returnId: r.returnId,
      orderId: r.orderId,
      requestType: r.requestType,
      reasonCode: r.reasonCode,
      details: r.details,
      status: 'approved',
      requestedAt: r.requestedAt,
      returnAddress: address,
      shipBy: DateTime.now().add(const Duration(days: 7)),
    );
  }

  @override
  Future<void> decideReturn(String returnId, bool approve, String? note) async {
    calls.add('decide:$approve:${note ?? ''}');
    request = _withStatus(approve ? 'approved' : 'rejected', note: note);
  }

  @override
  Future<String> cancelPaidOrder(String orderId, String reason) async {
    calls.add('cancel:$reason');
    request = returnRequest('cancel');
    request = _withStatus('approved', note: reason);
    return request!.returnId;
  }

  @override
  Future<void> receiveReturn(String returnId) async {
    calls.add('receive:$returnId');
  }

  @override
  Future<void> inspectReturn(String returnId, bool passed, String note) async {
    calls.add('inspect:$passed:$note');
  }

  bool refundPending = false;

  @override
  Future<bool> refundReturn(String returnId) async {
    calls.add('refund');
    if (refundPending) return false;
    request = _withStatus('refunded');
    orderStatus = 'refunded';
    paymentStatus = 'refunded';
    return true;
  }

  @override
  Future<void> recordManualRefund(String returnId, String reference) async {
    calls.add('manual:$reference');
    request = _withStatus('refunded');
    orderStatus = 'refunded';
    paymentStatus = 'refunded';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ReturnRequest returnRequest(String type) => ReturnRequest(
  returnId: 'return-1',
  orderId: '12345678-0000-0000-0000-000000000000',
  requestType: type,
  reasonCode: type == 'cancel' ? 'changed_mind' : 'defective',
  details: 'The screen flickers when the brightness is low.',
  status: 'requested',
  requestedAt: DateTime(2026, 10, 20, 9),
);

Future<void> pumpOrders(WidgetTester tester, FakeAdminMarketStore store) async {
  // Tall enough that every order action is laid out without scrolling.
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: AdminMarketplaceOrdersPage(store: store)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Admin initiated cancellation requires reason and starts existing refund flow',
    (tester) async {
      final store = FakeAdminMarketStore()..refundPending = true;
      await pumpOrders(tester, store);
      await tapAfterNotice(tester, find.text('Cancel and refund'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const Key('confirm-marketplace-action')),
            )
            .onPressed,
        isNull,
      );
      await enterAfterNotice(
        tester,
        find.byKey(const Key('marketplace-action-note')),
        'Device damaged before shipping',
      );
      await tester.pumpAndSettle();
      await tapAfterNotice(
        tester,
        find.byKey(const Key('confirm-marketplace-action')),
      );
      await tester.pumpAndSettle();
      expect(store.calls, ['cancel:Device damaged before shipping', 'refund']);
      expect(store.orderStatus, 'processing');
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(
                const ValueKey('advance-12345678-0000-0000-0000-000000000000'),
              ),
            )
            .onPressed,
        isNull,
      );
    },
  );
  testWidgets('Shipped orders do not offer cancellation', (tester) async {
    await pumpOrders(tester, FakeAdminMarketStore()..orderStatus = 'shipped');
    expect(find.text('Cancel and refund'), findsNothing);
  });
  testWidgets(
    'Returned inventory exposes explicit receipt and inspection states',
    (tester) async {
      final store = FakeAdminMarketStore()..orderStatus = 'refunded';
      store.request = ReturnRequest(
        returnId: 'return-1',
        orderId: 'order-1',
        requestType: 'return',
        reasonCode: 'defective',
        details: 'Device needs return inspection',
        status: 'refunded',
        requestedAt: DateTime(2026),
      );
      await pumpOrders(tester, store);
      expect(find.text('Return: awaiting physical receipt'), findsOneWidget);
      await tapAfterNotice(
        tester,
        find.byKey(const ValueKey('receive-return-1')),
      );
      await tester.pumpAndSettle();
      await tapAfterNotice(
        tester,
        find.byKey(const Key('confirm-return-received')),
      );
      await tester.pumpAndSettle();
      expect(store.calls, ['receive:return-1']);
    },
  );
  testWidgets('Inventory status filters are obvious and filter rows', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AdminMarketplacePage(store: FakeAdminMarketStore()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final status in [
      'available',
      'reserved',
      'sold',
      'archived',
      'returns',
    ]) {
      expect(find.byKey(ValueKey('inventory-filter-$status')), findsOneWidget);
    }
    await tapAfterNotice(
      tester,
      find.byKey(const ValueKey('inventory-filter-archived')),
    );
    await tester.pumpAndSettle();
    expect(find.text('iPhone 13 128GB'), findsNothing);
    await tapAfterNotice(
      tester,
      find.byKey(const ValueKey('inventory-filter-available')),
    );
    await tester.pumpAndSettle();
    expect(find.text('iPhone 13 128GB'), findsOneWidget);
  });

  testWidgets('Admin sees inventory and eligible refurbishment candidates', (
    tester,
  ) async {
    final store = FakeAdminMarketStore();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: AdminMarketplacePage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('iPhone 13 128GB'), findsOneWidget);
    await tapAfterNotice(tester, find.text('Ready to refurbish'));
    await tester.pumpAndSettle();
    expect(find.text('Samsung Galaxy S22 128GB'), findsOneWidget);
    await tapAfterNotice(tester, find.text('List'));
    await tester.pumpAndSettle();
    expect(find.text('Refurbish and list'), findsOneWidget);
    await tapAfterNotice(tester, find.text('Publish'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Complete all required fields'), findsOneWidget);
  });

  testWidgets(
    'Relisting restores every editable field and reuses the original photo',
    (tester) async {
      final product = MarketplaceProduct.fromMap({
        'product_id': 'returned-product',
        'item_id': 'item-2',
        'refurbishment_id': 'existing-refurb',
        'product_name': 'Original listing name',
        'price': 599,
        'product_status': 'archived',
        'stock_quantity': 1,
        'category': 'Phone',
        'brand': 'Samsung',
        'grade': 'C',
        'capacity': '128GB',
        'warranty_months': 6,
        'battery_health_pct': 84,
        'diagnostics': 'Original diagnostics summary',
        'image_path': 'another-admin/existing.jpg',
        'return_state': 'passed',
      });
      final store = FakeAdminMarketStore()
        ..draft = MarketplaceListingDraft(
          product: product,
          conditionAfter: 'Original restored condition',
          repairNote: 'Original repair work and notes',
          refurbishmentCost: 75.50,
        );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(body: AdminMarketplacePage(store: store)),
        ),
      );
      await tester.pumpAndSettle();
      await tapAfterNotice(tester, find.text('Ready to refurbish'));
      await tester.pumpAndSettle();
      await tapAfterNotice(tester, find.text('List'));
      await tester.pumpAndSettle();
      expect(find.text('Review and relist'), findsOneWidget);
      final expected = [
        'Original restored condition',
        'Original repair work and notes',
        '75.50',
        'Original listing name',
        '599.00',
        'Original diagnostics summary',
        '6',
        '84',
      ];
      final fields = tester
          .widgetList<TextField>(find.byType(TextField))
          .toList();
      expect(fields.map((field) => field.controller!.text), expected);
      expect(find.text('Replace photo'), findsOneWidget);
      // Changing only the price must leave all remaining fields/photo untouched.
      await tester.enterText(
        find.widgetWithText(TextField, 'Resale price (RM)'),
        '649',
      );
      await tapAfterNotice(tester, find.text('Publish'));
      await tester.pumpAndSettle();
      expect(store.published, {
        'itemId': 'item-2',
        'conditionAfter': expected[0],
        'repairNote': expected[1],
        'cost': 75.50,
        'name': expected[3],
        'price': 649,
        'grade': 'C',
        'battery': 84,
        'diagnostics': expected[5],
        'warranty': 6,
        'image': 'another-admin/existing.jpg',
      });
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Paid order ships with a courier and tracking number', (
    tester,
  ) async {
    final store = FakeAdminMarketStore();
    await pumpOrders(tester, store);
    expect(find.text('pi_test_1', findRichText: true), findsNothing);
    await tapAfterNotice(tester, find.text('Ship order'));
    await tester.pumpAndSettle();
    expect(find.text('Ship ORD-12345678'), findsOneWidget);
    await tapAfterNotice(tester, find.byKey(const Key('confirm-ship')));
    await tester.pumpAndSettle();
    expect(find.text('Choose a courier or enter its name.'), findsOneWidget);
    expect(store.calls, isEmpty);
    await tapAfterNotice(tester, find.text('Pos Laju'));
    await enterAfterNotice(
      tester,
      find.byKey(const Key('tracking-field')),
      'en123456789my',
    );
    await tapAfterNotice(tester, find.byKey(const Key('confirm-ship')));
    await tester.pumpAndSettle();
    expect(store.calls, ['ship:Pos Laju:en123456789my']);
    expect(find.text('Pos Laju'), findsOneWidget);
    expect(find.text('EN123456789MY'), findsOneWidget);
    await tapAfterNotice(tester, find.text('Confirm delivery'));
    await tester.pumpAndSettle();
    expect(find.text('How was delivery confirmed?'), findsOneWidget);
    await tapAfterNotice(tester, find.text('Courier proof of delivery'));
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.byKey(const Key('confirm-delivery')));
    await tester.pumpAndSettle();
    expect(store.orderStatus, 'completed');
    expect(find.text('Ship order'), findsNothing);
  });

  testWidgets('Open cancellation blocks shipping until it is decided', (
    tester,
  ) async {
    final store = FakeAdminMarketStore()..request = returnRequest('cancel');
    await pumpOrders(tester, store);
    expect(find.text('Cancellation request · Changed my mind'), findsOneWidget);
    final ship = tester.widget<FilledButton>(
      find.byKey(
        const ValueKey('advance-12345678-0000-0000-0000-000000000000'),
      ),
    );
    expect(ship.onPressed, isNull);
    expect(
      find.text('Decide the cancellation request before shipping.'),
      findsOneWidget,
    );
    await tapAfterNotice(tester, find.byKey(const ValueKey('reject-return-1')));
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.byKey(const Key('confirm-decision')));
    await tester.pumpAndSettle();
    expect(
      find.text('Give the customer a reason (5-500 characters).'),
      findsOneWidget,
    );
    await enterAfterNotice(
      tester,
      find.byKey(const Key('decision-note')),
      'Already packed for the courier.',
    );
    await tapAfterNotice(tester, find.byKey(const Key('confirm-decision')));
    await tester.pumpAndSettle();
    expect(store.calls, ['decide:false:Already packed for the courier.']);
    expect(find.text('Declined'), findsOneWidget);
    final enabled = tester.widget<FilledButton>(
      find.byKey(
        const ValueKey('advance-12345678-0000-0000-0000-000000000000'),
      ),
    );
    expect(enabled.onPressed, isNotNull);
  });

  testWidgets(
    'Physical return approval sends posting instructions before any refund',
    (tester) async {
      final store = FakeAdminMarketStore()
        ..orderStatus = 'completed'
        ..request = returnRequest('return');
      await pumpOrders(tester, store);
      await tapAfterNotice(tester, find.widgetWithText(ChoiceChip, 'Returns'));
      await tester.pumpAndSettle();
      await tapAfterNotice(
        tester,
        find.byKey(const ValueKey('order-filter-requests')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Return request · Faulty or not working'),
        findsOneWidget,
      );
      await tapAfterNotice(
        tester,
        find.byKey(const ValueKey('approve-return-1')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('return-destination')),
        'QA Service Desk, 12 Test Street, 85000 Segamat',
      );
      await tapAfterNotice(tester, find.byKey(const Key('confirm-decision')));
      await tester.pumpAndSettle();
      expect(find.text('Awaiting return shipment'), findsOneWidget);
      expect(find.byKey(const ValueKey('refund-return-1')), findsNothing);
      expect(store.calls, ['instructions']);
    },
  );

  testWidgets('a pending Stripe refund is not shown as refunded', (
    tester,
  ) async {
    final store = FakeAdminMarketStore()
      ..orderStatus = 'completed'
      ..refundPending = true;
    store.request = ReturnRequest(
      returnId: 'return-1',
      orderId: '12345678-0000-0000-0000-000000000000',
      requestType: 'return',
      reasonCode: 'defective',
      details: 'The screen flickers when the brightness is low.',
      status: 'approved',
      receivedAt: DateTime(2026, 10, 21),
      inspectedAt: DateTime(2026, 10, 21),
      inspectionPassed: true,
      requestedAt: DateTime(2026, 10, 20, 9),
    );
    await pumpOrders(tester, store);
    await tapAfterNotice(tester, find.byKey(const ValueKey('refund-return-1')));
    await tester.pumpAndSettle();
    await tapAfterNotice(
      tester,
      find.byKey(const Key('confirm-stripe-refund')),
    );
    await tester.pumpAndSettle();
    expect(store.calls, ['refund']);
    expect(
      find.textContaining('Stripe is still processing this refund.'),
      findsOneWidget,
    );
    expect(find.text('Approved · awaiting refund'), findsOneWidget);
  });

  testWidgets('Stripe Dashboard refund needs its reference', (tester) async {
    final store = FakeAdminMarketStore()
      ..orderStatus = 'completed'
      ..request = returnRequest('return');
    store.request = ReturnRequest(
      returnId: 'return-1',
      orderId: store.request!.orderId,
      requestType: 'return',
      reasonCode: 'defective',
      details: store.request!.details,
      status: 'approved',
      receivedAt: DateTime(2026, 10, 21),
      inspectedAt: DateTime(2026, 10, 21),
      inspectionPassed: true,
      requestedAt: store.request!.requestedAt,
    );
    await pumpOrders(tester, store);
    await tapAfterNotice(
      tester,
      find.byKey(const ValueKey('manual-refund-return-1')),
    );
    await tester.pumpAndSettle();
    await tapAfterNotice(
      tester,
      find.byKey(const Key('confirm-manual-refund')),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Enter the refund reference (4-100 characters).'),
      findsOneWidget,
    );
    await enterAfterNotice(
      tester,
      find.byKey(const Key('manual-refund-ref')),
      're_dashboard_42',
    );
    await tapAfterNotice(
      tester,
      find.byKey(const Key('confirm-manual-refund')),
    );
    await tester.pumpAndSettle();
    expect(store.calls, ['manual:re_dashboard_42']);
  });

  testWidgets('Admin inventory does not overflow a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AdminMarketplacePage(
            store: FakeAdminMarketStore()
              ..costs = const {
                'product-1': ListingCost(
                  buybackPrice: 1091,
                  refurbishmentCost: 80,
                ),
              },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('listing-cost-product-1')), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a listing shows what the device cost and the margin left', (
    tester,
  ) async {
    Future<void> show(FakeAdminMarketStore store) async {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.light,
          home: Scaffold(body: AdminMarketplacePage(store: store)),
        ),
      );
      await tester.pumpAndSettle();
    }

    String line() => tester
        .widget<Text>(find.byKey(const ValueKey('listing-cost-product-1')))
        .textSpan!
        .toPlainText();

    // RM 1,199.00 listed, bought for RM 900.00, RM 75.50 spent on it.
    await show(
      FakeAdminMarketStore()
        ..costs = const {
          'product-1': ListingCost(buybackPrice: 900, refurbishmentCost: 75.5),
        },
    );
    expect(
      line(),
      'Buyback RM 900.00 · Refurbishment RM 75.50 · Expected margin RM 223.50',
    );

    // A loss is shown as a loss; a sold device has a margin, not a forecast.
    await show(
      FakeAdminMarketStore()
        ..listings = [
          MarketplaceProduct(
            productId: listing.productId,
            itemId: listing.itemId,
            refurbishmentId: listing.refurbishmentId,
            productName: listing.productName,
            price: 1199,
            productStatus: 'sold',
            stockQuantity: 0,
            category: listing.category,
            brand: listing.brand,
            grade: listing.grade,
            capacity: listing.capacity,
            warrantyMonths: 3,
            batteryHealth: 90,
            diagnostics: listing.diagnostics,
          ),
        ]
        ..costs = const {
          'product-1': ListingCost(buybackPrice: 1200, refurbishmentCost: 99),
        },
    );
    expect(
      line(),
      'Buyback RM 1,200.00 · Refurbishment RM 99.00 · Margin -RM 100.00',
    );

    // A demo listing has no collection behind it.
    await show(
      FakeAdminMarketStore()
        ..costs = const {'product-1': ListingCost(refurbishmentCost: 25)},
    );
    expect(line(), startsWith('No buyback record · Refurbishment RM 25.00'));

    // Before the database update the inventory looks as it did.
    await show(FakeAdminMarketStore());
    expect(find.byKey(const ValueKey('listing-cost-product-1')), findsNothing);
    expect(find.text('iPhone 13 128GB'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing a listing shows its refurbishment record read only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Future<void> open(FakeAdminMarketStore store) async {
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: AppTheme.light,
          home: Scaffold(body: AdminMarketplacePage(store: store)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit listing'));
      await tester.pumpAndSettle();
    }

    await open(
      FakeAdminMarketStore()
        ..notes = const RefurbishmentNotes(
          conditionAfter: 'Cleaned and tested, light marks on the frame',
          repairNote: 'Battery replaced, ports cleaned',
        )
        ..costs = const {
          'product-1': ListingCost(buybackPrice: 900, refurbishmentCost: 75.5),
        },
    );
    final record = find.byKey(const ValueKey('refurbishment-record'));
    Finder inRecord(String text) =>
        find.descendant(of: record, matching: find.text(text));
    expect(inRecord('Refurbishment record'), findsOneWidget);
    expect(
      inRecord('Cleaned and tested, light marks on the frame'),
      findsOneWidget,
    );
    expect(inRecord('Battery replaced, ports cleaned'), findsOneWidget);
    expect(inRecord('RM 75.50'), findsOneWidget);
    // Nothing in it can be typed into.
    expect(
      find.descendant(of: record, matching: find.byType(TextField)),
      findsNothing,
    );

    // Before the database update the dialog looks as it did.
    await open(FakeAdminMarketStore());
    expect(record, findsNothing);
    expect(find.text('Edit listing'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
