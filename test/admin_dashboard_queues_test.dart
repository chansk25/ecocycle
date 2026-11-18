import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/screens/admin/admin_shell.dart';
import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'buyback_accounts_test.dart' show MemoryPayoutStore;
import 'home_collection_test.dart' show FakeCollectionStore;
import 'marketplace_admin_test.dart' show FakeAdminMarketStore;

CollectionJob dashboardJob(
  int index,
  String name,
  String device,
  String address,
  String status, {
  int dayOffset = 0,
  String time = '09:00–11:00',
  String? collector,
  String? method,
  bool wipe = false,
}) {
  final now = DateTime.now().toUtc();
  final malaysia = now.add(const Duration(hours: 8));
  final day = DateTime.utc(
    malaysia.year,
    malaysia.month,
    malaysia.day + dayOffset,
  );
  final completed = now.subtract(Duration(hours: index * 3));
  return CollectionJob.fromMap({
    'booking_id': '0000000$index-7600-4200-8900-000000000000',
    'customer_id': 'customer-$index',
    'item_id': 'item-$index',
    'pickup_address': address,
    'pickup_date': day.toIso8601String().split('T').first,
    'pickup_time': time,
    'booking_status': status,
    'created_at': now.subtract(const Duration(days: 4)).toIso8601String(),
    'customer_name': name,
    'device_name': device,
    'collector_name': collector,
    if (collector != null) 'collector_id': 'collector-$index',
    if (status == 'completed') 'completed_at': completed.toIso8601String(),
    if (method != null) ...{
      'payout_method': method,
      'payout_status': 'pending',
      'payout_amount': 180,
    },
    if (wipe) ...{
      'wipe_consented_at': completed.toIso8601String(),
      'wipe_started_at': now
          .subtract(const Duration(hours: 2))
          .toIso8601String(),
      'wipe_certificate_requested': true,
    },
  });
}

FakeCollectionStore dashboardCollections() =>
    FakeCollectionStore(
        dashboardJob(
          1,
          'Aina Rahman',
          'iPhone 13',
          'Bandar Utama, Segamat',
          'confirmed',
        ),
      )
      ..otherJobs = [
        dashboardJob(
          2,
          'Daniel Lee',
          'Samsung Galaxy S22',
          'Bukit Siput, Segamat',
          'assigned',
          time: '11:00–13:00',
          collector: 'Nur Farah',
        ),
        dashboardJob(
          3,
          'Priya Kumar',
          'iPad Air',
          'Taman Yayasan, Segamat',
          'en_route',
          time: '14:00–16:00',
          collector: 'Amir Hakim',
        ),
        dashboardJob(
          4,
          'Mei Tan',
          'Oppo Reno 8',
          'Taman Segamat Baru',
          'pending',
          dayOffset: 1,
        ),
        dashboardJob(
          5,
          'Arif Zain',
          'iPad mini',
          'Kampung Abdullah, Segamat',
          'completed',
          dayOffset: -1,
          method: 'duitnow',
          wipe: true,
        ),
        dashboardJob(
          6,
          'Maya Lim',
          'iPhone 14',
          'Bandar Utama, Segamat',
          'completed',
          dayOffset: -1,
          method: 'bank_transfer',
        ),
        dashboardJob(
          7,
          'Jia Hui',
          'Galaxy Tab S8',
          'Bukit Siput, Segamat',
          'completed',
          dayOffset: -2,
          method: 'cash',
        ),
      ];

class DashboardMarket extends FakeAdminMarketStore {
  bool offline = false;
  @override
  Future<List<MarketplaceOrder>> loadOrders({
    bool admin = false,
    String? orderId,
    String? returnId,
  }) async {
    if (offline) throw const MarketplaceCheckoutException('Market offline');
    final now = DateTime.now().toUtc();
    MarketplaceOrder order(
      int id, {
      String? request,
      String payment = 'paid',
    }) => MarketplaceOrder.fromMap({
      'order_id': '0000000$id-aaa0-4567-8888-000000000000',
      'order_status': 'processing',
      'total_amount': 699,
      'delivery_address': 'Segamat',
      'created_at': now.subtract(Duration(hours: id + 1)).toIso8601String(),
      'payment': {
        'payment_id': 'p$id',
        'order_id': 'o$id',
        'payment_method': 'stripe_checkout',
        'amount': 699,
        'payment_status': payment,
        'paid_at': now.subtract(Duration(hours: id)).toIso8601String(),
      },
      if (request != null)
        'return_request': {
          'return_id': 'r$id',
          'order_id': 'o$id',
          'request_type': 'cancel',
          'reason_code': 'other',
          'details': 'Test request',
          'status': request,
          'requested_at': now
              .subtract(const Duration(hours: 3))
              .toIso8601String(),
        },
    });
    return [
      order(1),
      order(2, request: 'rejected'),
      order(3, request: 'requested'),
      order(4, request: 'approved'),
      order(5, payment: 'pending'),
    ];
  }
}

AdminShell dashboardShell({DashboardMarket? market}) => AdminShell(
  collectionStore: dashboardCollections(),
  marketplaceStore: market ?? DashboardMarket(),
  payoutStore: MemoryPayoutStore(),
);

void main() {
  Future<void> mount(WidgetTester t, {DashboardMarket? market}) async {
    t.view.physicalSize = const Size(1500, 1100);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(MaterialApp(home: dashboardShell(market: market)));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder.first);
    await t.tap(finder.first);
    await t.pumpAndSettle();
  }

  testWidgets(
    'queues open their matching filters and Today assigns the displayed booking',
    (t) async {
      await mount(t);
      for (final (label, count) in [
        ('Buyback transfers', '2'),
        ('Orders to ship', '2'),
        ('Refund requests', '1'),
        ('Wipe certificates', '1'),
      ]) {
        final row = find.widgetWithText(ListTile, label);
        expect(
          find.descendant(of: row, matching: find.text(count)),
          findsOneWidget,
        );
      }
      expect(find.textContaining('Aina Rahman'), findsOneWidget);
      expect(find.textContaining('Mei Tan'), findsNothing);
      await tap(t, find.text('Upcoming'));
      expect(find.textContaining('Mei Tan'), findsOneWidget);
      expect(find.textContaining('Aina Rahman'), findsNothing);
      expect(find.textContaining('Arif Zain'), findsNothing);
      await tap(t, find.text('Today'));
      await tap(t, find.text('Assign collector'));
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.text('Assign'), findsOneWidget);
      await tap(t, find.text('Cancel'));
      for (final (label, filter) in [
        ('Orders to ship', 'ship'),
        ('Refund requests', 'review'),
      ]) {
        await tap(t, find.text('Dashboard'));
        await tap(t, find.text(label));
        expect(
          t
              .widget<ChoiceChip>(find.byKey(ValueKey('order-filter-$filter')))
              .selected,
          isTrue,
        );
      }
      await tap(t, find.text('Dashboard'));
      await tap(t, find.text('Buyback transfers'));
      expect(
        t
            .widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, 'Transfers to pay'),
            )
            .selected,
        isTrue,
      );
      await tap(t, find.text('Dashboard'));
      await tap(t, find.text('Wipe certificates'));
      expect(
        t
            .widget<FilterChip>(
              find.widgetWithText(FilterChip, 'Awaiting wipe confirmation'),
            )
            .selected,
        isTrue,
      );
      expect(find.text('Complete wipe & issue certificate'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'market outage keeps pickup schedule and transfer counts usable, then refresh recovers',
    (t) async {
      final market = DashboardMarket()..offline = true;
      await mount(t, market: market);
      expect(find.text('Market offline'), findsOneWidget);
      expect(find.text('Count unavailable'), findsNWidgets(2));
      expect(find.textContaining('Aina Rahman'), findsOneWidget);
      market.offline = false;
      await tap(t, find.byTooltip('Refresh dashboard'));
      expect(find.text('Count unavailable'), findsNothing);
      expect(find.text('Market offline'), findsNothing);
    },
  );
}
