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
  @override
  Future<List<MarketplaceProduct>> loadProducts({bool admin = false}) async => [
    listing,
  ];

  @override
  Future<List<RefurbishmentCandidate>> loadCandidates() async => const [
    RefurbishmentCandidate(
      itemId: 'item-2',
      deviceName: 'Samsung Galaxy S22 128GB',
      conditionBefore: 'Scratched screen, working battery',
    ),
  ];

  @override
  Future<List<MarketplaceOrder>> loadOrders({bool admin = false}) async => [
    MarketplaceOrder(
      orderId: '12345678-0000-0000-0000-000000000000',
      totalAmount: 1199,
      status: orderStatus,
      createdAt: DateTime(2026, 10, 18),
      deliveryAddress: '33 Jalan Setia Jaya',
      payment: const MarketplacePayment(
        paymentId: 'payment-1',
        orderId: '12345678-0000-0000-0000-000000000000',
        paymentMethod: 'stripe_card',
        amount: 1199,
        paymentStatus: 'paid',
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
  Future<void> advanceOrder(String orderId, String status) async {
    orderStatus = status;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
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
    await tester.tap(find.text('Ready to refurbish'));
    await tester.pumpAndSettle();
    expect(find.text('Samsung Galaxy S22 128GB'), findsOneWidget);
    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();
    expect(find.text('Refurbish and list'), findsOneWidget);
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Complete all required fields'), findsOneWidget);
  });

  testWidgets('Paid order can progress to shipped', (tester) async {
    final store = FakeAdminMarketStore();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: AdminMarketplaceOrdersPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('pi_test_1', findRichText: true), findsNothing);
    expect(find.text('Mark shipped'), findsOneWidget);
    await tester.tap(find.text('Mark shipped'));
    await tester.pumpAndSettle();
    expect(find.text('Mark order as shipped?'), findsOneWidget);
    expect(store.orderStatus, 'processing');
    await tester.tap(find.widgetWithText(FilledButton, 'Mark shipped').last);
    await tester.pumpAndSettle();
    expect(store.orderStatus, 'shipped');
    expect(find.text('Mark delivered'), findsOneWidget);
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
          body: AdminMarketplacePage(store: FakeAdminMarketStore()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
