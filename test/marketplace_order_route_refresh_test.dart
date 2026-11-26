import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/screens/customer/my_orders_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'marketplace_page_test.dart' show FakeMarketplaceStore;
import 'order_returns_test.dart' show order;

class _CopyingStore extends FakeMarketplaceStore {
  _CopyingStore(List<MarketplaceOrder> source) : super(orders: source);
  int reads = 0;
  @override
  Future<List<MarketplaceOrder>> loadOrders({
    bool admin = false,
    String? orderId,
    String? returnId,
  }) async {
    reads++;
    return orders.toList();
  }
}

void main() {
  for (final nested in [false, true]) {
    testWidgets(
      'My orders reloads an external refund after a root route closes (nested=$nested)',
      (t) async {
        final orders = [order()];
        final store = _CopyingStore(orders);
        final list = MyOrdersPage(store: store);
        final nav = GlobalKey<NavigatorState>();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: nav,
            navigatorObservers: [RouteObserver<PageRoute<dynamic>>()],
            home: nested
                ? Navigator(
                    observers: [RouteObserver<PageRoute<dynamic>>()],
                    onGenerateRoute: (_) =>
                        MaterialPageRoute<void>(builder: (_) => list),
                  )
                : list,
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Processing'), findsWidgets);
        nav.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Order detail')),
          ),
        );
        await t.pumpAndSettle();
        final initialReads = store.reads;
        orders[0] = order(status: 'refunded', paymentStatus: 'refunded');
        nav.currentState!.pop();
        await t.pumpAndSettle();
        expect(store.reads, greaterThan(initialReads));
        expect(find.text('Refunded'), findsWidgets);
        expect(find.text('Processing'), findsNothing);
      },
    );
  }
}
