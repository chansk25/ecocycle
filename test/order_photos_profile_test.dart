import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import 'package:ecocycle/src/screens/customer/my_orders_page.dart';
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/screens/customer/profile_page.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/order_item_thumbnail.dart';
import 'package:ecocycle/src/widgets/marketplace_product_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'marketplace_page_test.dart' show FakeMarketplaceStore;
import 'marketplace_refund_store_test.dart' show clientAnswering;
import 'profile_page_test.dart' show MemoryAccountStore, record;
import 'support/fake_auth_service.dart';

Map<String, dynamic> orderRow() => {
  'order_id': 'abcdef12-0000-4000-8000-000000000001',
  'customer_id': 'customer-1',
  'total_amount': 699,
  'order_status': 'completed',
  'created_at': '2026-11-03T04:00:00Z',
  'shipped_at': '2026-11-04T04:00:00Z',
  'completed_at': '2026-11-05T04:00:00Z',
  'payment': {
    'payment_id': 'payment-1',
    'order_id': 'order-1',
    'payment_method': 'Card',
    'amount': 699,
    'payment_status': 'paid',
    'paid_at': '2026-11-03T04:01:00Z',
    'transaction_ref': 'demo-payment',
  },
  'delivery_address': '33 Jalan Setia Jaya, Batu Pahat',
  'order_item': [
    <String, dynamic>{
      'order_item_id': 'item-1',
      'order_id': 'order-1',
      'product_id': 'ec0c0000-0000-4000-8000-000000000603',
      'quantity': 1,
      'price': 699,
      'subtotal': 699,
      'product_snapshot': <String, dynamic>{
        'product_name': 'Xiaomi Pad 6 128GB',
        'grade': 'B',
        'capacity': '128GB',
        'warranty_months': 1,
      },
      'marketplace_product': <String, dynamic>{
        'product_name': 'Renamed after resale',
        'grade': 'A',
        'image_path': 'admin/device.jpg',
        'category': 'Tablet',
      },
    },
  ],
};

MarketplaceOrder photoOrder() {
  final row = orderRow();
  (row['order_item'] as List).first['marketplace_product']['image_path'] = null;
  return MarketplaceOrder.fromMap(row);
}

AccountDetails pointsAccount() {
  final old = record('customer', 'EcoCycle customer');
  return AccountDetails(
    user: UserAccountData(
      userId: old.user.userId,
      fullName: old.user.fullName,
      email: old.user.email,
      phoneNo: null,
      address: null,
      userType: 'customer',
      status: 'active',
      createdAt: old.user.createdAt,
      rewardPoints: 1200,
    ),
    customer: old.customer,
  );
}

Future<void> mountPage(
  WidgetTester tester,
  Widget page, {
  bool dark = false,
}) async {
  tester.view.physicalSize = const Size(390, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    AuthScope(
      service: FakeAuthService(),
      child: MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        home: Scaffold(body: page),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class RetryOrdersStore extends FakeMarketplaceStore {
  RetryOrdersStore() : super(orders: [photoOrder()]);
  bool fail = true;
  @override
  Future<List<MarketplaceOrder>> loadOrders({
    bool admin = false,
    String? orderId,
    String? returnId,
  }) async {
    if (fail) {
      throw const MarketplaceCheckoutException('Connection interrupted');
    }
    return orders;
  }
}

void main() {
  test(
    'order query includes sold product photo, preserves purchase snapshot',
    () async {
      final client = await clientAnswering((request) {
        expect(request.url.path, endsWith('/rest/v1/orders'));
        expect(
          request.url.queryParameters['select'],
          contains('image_path,category'),
        );
        return http.Response(
          jsonEncode([orderRow()]),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(client.dispose);
      final order = (await SupabaseMarketplaceStore(
        client,
      ).loadOrders()).single;
      final item = order.items.single;
      expect(item.productName, 'Xiaomi Pad 6 128GB');
      expect(item.grade, 'B');
      expect(
        item.imageUrl,
        'https://example.supabase.co/storage/v1/object/public/ecocycle-marketplace/admin/device.jpg',
      );
      expect(item.imageAsset, 'assets/marketplace/tablet_graphite.png');
      expect(item.category, 'Tablet');
    },
  );

  test(
    'snapshot photo wins and older orders tolerate absent product relations',
    () {
      final row = orderRow();
      final item = (row['order_item'] as List).first as Map<String, dynamic>;
      item['product_snapshot']['image_path'] = 'original.jpg';
      expect(MarketplaceOrderItem.fromMap(item).imagePath, 'original.jpg');
      item['marketplace_product'] = null;
      item['product_snapshot'].remove('image_path');
      final old = MarketplaceOrderItem.fromMap(item);
      expect(old.imageUrl, isNull);
      expect(old.imageAsset, isNotEmpty);
      expect(old.productName, 'Xiaomi Pad 6 128GB');
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'profile orders and details retain photo; back returns to profile ($dark)',
      (tester) async {
        final store = FakeMarketplaceStore(orders: [photoOrder()]);
        await mountPage(
          tester,
          ProfilePage(
            subsystem: Subsystem.homeCollection,
            store: MemoryAccountStore(pointsAccount()),
            marketplaceStore: store,
          ),
          dark: dark,
        );
        expect(find.text('1200 points'), findsOneWidget);
        await tester.tap(find.byKey(const Key('profile-orders')));
        await tester.pumpAndSettle();
        expect(find.byType(MyOrdersPage), findsOneWidget);
        expect(find.byType(OrderItemThumbnail), findsOneWidget);
        expect(
          tester
              .widget<MarketplaceImage>(find.byType(MarketplaceImage))
              .imageAsset,
          'assets/marketplace/tablet_graphite.png',
        );
        await tester.tap(find.text('Details & receipt'));
        await tester.pumpAndSettle();
        expect(find.byType(OrderDetailPage), findsOneWidget);
        expect(find.byType(OrderItemThumbnail), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('My account'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('Market My orders also displays purchased product photos', (
    tester,
  ) async {
    await mountPage(
      tester,
      MarketplacePage(store: FakeMarketplaceStore(orders: [photoOrder()])),
    );
    await tester.tap(find.byTooltip('My orders'));
    await tester.pumpAndSettle();
    expect(find.byType(OrderItemThumbnail), findsOneWidget);
    expect(find.text('Xiaomi Pad 6 128GB'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('orders can retry a failed load and refresh', (tester) async {
    final store = RetryOrdersStore();
    await mountPage(tester, MyOrdersPage(store: store));
    expect(find.text('Connection interrupted'), findsOneWidget);
    expect(find.text('No paid orders yet.'), findsNothing);
    store.fail = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.byType(OrderItemThumbnail), findsOneWidget);
    await tester.tap(find.byTooltip('Refresh orders'));
    await tester.pumpAndSettle();
    expect(find.byType(OrderItemThumbnail), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed network and asset photo render a stable placeholder', (
    tester,
  ) async {
    await mountPage(
      tester,
      const SizedBox.square(
        dimension: 80,
        child: MarketplaceImage(
          imageUrl: 'https://example.invalid/missing.jpg',
          imageAsset: 'assets/marketplace/missing.png',
        ),
      ),
    );
    // Widget tests block HTTP and the fallback asset also does not exist.
    await tester.pumpAndSettle();
    expect(find.byType(Icon), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
