import 'dart:async';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/models/marketplace_purchase_points.dart';
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/screens/collector/home_collection_collector_page.dart';
import 'package:ecocycle/src/screens/customer/my_orders_page.dart';
import 'package:ecocycle/src/screens/customer/rewards_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'collector_timetable_test.dart' show showSchedule;
import 'home_collection_test.dart' as jobs;
import 'marketplace_page_test.dart' as market;
import 'marketplace_purchase_points_test.dart' show purchaseRow;
import 'support/reward_fixtures.dart';
import 'support/schedule_fixture.dart';

Future<void> pull(WidgetTester tester) async {
  await tester.dragFrom(const Offset(110, 160), const Offset(0, 420));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump();
}

class _Orders extends market.FakeMarketplaceStore {
  int reads = 0;
  @override
  Future<List<MarketplaceOrder>> loadOrders({
    bool admin = false,
    String? orderId,
    String? returnId,
  }) async {
    reads++;
    return [];
  }
}

class _Jobs extends jobs.FakeCollectionStore {
  _Jobs() : super(jobs.jobWithStatus('completed'));
  final feeds = <StreamController<List<CollectionJob>>>[];
  @override
  Stream<List<CollectionJob>> watchJobs() {
    final feed = StreamController<List<CollectionJob>>.broadcast();
    feeds.add(feed);
    return feed.stream;
  }
}

void main() {
  Future<void> phone(WidgetTester t, Widget page, {bool dark = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        home: Scaffold(body: page),
      ),
    );
    await t.pump();
  }

  testWidgets('short content refreshes once per pull and waits for the read', (
    t,
  ) async {
    final done = Completer<void>();
    var reads = 0;
    await phone(
      t,
      AppPage(
        onRefresh: () {
          reads++;
          return done.future;
        },
        children: const [Text('Empty')],
      ),
    );
    await t.pumpAndSettle();
    await pull(t);
    expect(reads, 1);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    await pull(t);
    expect(reads, 1);
    done.complete();
    await t.pumpAndSettle();
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });

  testWidgets('empty customer orders refresh without starting checkout', (
    t,
  ) async {
    final store = _Orders();
    await phone(t, MyOrdersPage(store: store));
    await t.pumpAndSettle();
    final before = store.reads;
    await pull(t);
    await t.pumpAndSettle();
    expect(store.reads, before + 1);
    expect(store.checkoutCalls, 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('an order pull also refreshes its earned points', (t) async {
    final order = MarketplaceOrder(
      orderId: 'order-a',
      totalAmount: 800,
      status: 'completed',
      createdAt: DateTime.utc(2026, 11, 22),
      deliveryAddress: 'Test address',
      items: const [],
    );
    final marketStore = market.FakeMarketplaceStore(orders: [order]);
    final rewards = MemoryRewardStore()
      ..purchase = MarketplacePurchasePoints.fromMap(purchaseRow());
    addTearDown(rewards.close);
    await phone(
      t,
      OrderDetailPage(order: order, store: marketStore, rewards: rewards),
    );
    await t.pumpAndSettle();
    expect(find.text('80 points pending'), findsOneWidget);
    rewards.purchase = MarketplacePurchasePoints.fromMap(
      purchaseRow(state: 'credited'),
    );
    await pull(t);
    await t.pumpAndSettle();
    expect(find.text('80 points earned'), findsOneWidget);
    expect(marketStore.checkoutCalls, 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('pulling the Smart Bin wallet rereads the account in dark mode', (
    t,
  ) async {
    final store = MemoryRewardStore();
    addTearDown(store.close);
    await phone(t, RewardsPage(store: store), dark: true);
    await t.pumpAndSettle();
    final before = store.loads;
    await pull(t);
    await t.pumpAndSettle();
    expect(store.loads, before + 1);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'collector pull reconnects once and later job events still update history',
    (t) async {
      final store = _Jobs();
      await phone(
        t,
        HomeCollectionCollectorPage(view: 3, store: store),
        dark: true,
      );
      await t.pump(const Duration(milliseconds: 600));
      store.feeds.single.add([]);
      await t.pumpAndSettle();
      await pull(t);
      expect(store.feeds, hasLength(2));
      expect(store.feeds.first.hasListener, isFalse);
      store.feeds.last.add([]);
      await t.pumpAndSettle();
      expect(find.text('No completed pickups yet.'), findsOneWidget);
      store.feeds.last.add([store.job]);
      await t.pumpAndSettle();
      expect(find.text('No completed pickups yet.'), findsNothing);
      expect(store.feeds, hasLength(2));
      await t.pumpWidget(const SizedBox());
      for (final feed in store.feeds) {
        await feed.close();
      }
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('only the collector timetable enables the pull gesture', (
    t,
  ) async {
    final store = MemoryScheduleStore();
    await showSchedule(t, store, admin: false);
    final before = store.calls.length;
    await pull(t);
    await t.pumpAndSettle();
    expect(store.calls.length, before + 1);
    await showSchedule(t, store, admin: true);
    expect(find.byType(RefreshIndicator), findsNothing);
  });
}
