import 'dart:async';
import 'dart:convert';
import 'package:ecocycle/src/models/marketplace_purchase_points.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/screens/admin/admin_rewards_page.dart';
import 'package:ecocycle/src/services/reward_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/marketplace_purchase_points.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'support/reward_fixtures.dart';
import 'support/voucher_fixtures.dart';
import 'reward_store_test.dart' show RewardHttpFixture;

Map<String, dynamic> purchaseRow({
  String state = 'pending',
  bool hold = false,
}) => {
  'order_id': 'order-a',
  'rule_id': 'purchase-rule',
  'points': 80,
  'eligible_spend_cents': 80000,
  'points_per_rm10': 1,
  'created_at': '2026-11-22T00:00:00Z',
  'eligible_at': '2026-11-30T00:00:00Z',
  'state': state,
  'transaction_id': state == 'credited' ? 'movement-a' : null,
  'processed_at': state == 'pending' ? null : '2026-11-30T00:00:01Z',
  'hold_for_return': hold,
};

class PendingPurchaseStore extends MemoryRewardStore {
  final response = Completer<MarketplacePurchasePoints?>();
  @override
  Future<MarketplacePurchasePoints?> purchasePoints(String orderId) =>
      response.future;
}

void main() {
  late MemoryRewardStore store;
  setUp(
    () =>
        store = MemoryRewardStore()
          ..purchase = MarketplacePurchasePoints.fromMap(purchaseRow()),
  );
  tearDown(() => store.close());
  Future<void> open(
    WidgetTester t, {
    bool dark = false,
    double scale = 1,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: MarketplacePurchasePointsCard(
              orderId: 'order-a',
              store: store,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  test(
    'all ten receipt attributes and the computed return hold are retained',
    () {
      final r = MarketplacePurchasePoints.fromMap(
        purchaseRow(state: 'credited', hold: true),
      );
      expect(r.orderId, 'order-a');
      expect(r.ruleId, 'purchase-rule');
      expect(r.points, 80);
      expect(r.eligibleSpendCents, 80000);
      expect(r.pointsPerRm10, 1);
      expect(r.createdAt, DateTime.utc(2026, 11, 22));
      expect(r.eligibleAt, DateTime.utc(2026, 11, 30));
      expect(r.state, 'credited');
      expect(r.transactionId, 'movement-a');
      expect(r.processedAt, DateTime.utc(2026, 11, 30, 0, 0, 1));
      expect(r.holdForReturn, true);
    },
  );
  for (final entry in {
    'pending': '80 points pending',
    'credited': '80 points earned',
    'cancelled': 'Purchase points cancelled',
    'no_points': 'No purchase points',
  }.entries) {
    testWidgets(
      '${entry.key} purchase points have an explicit customer state',
      (t) async {
        store.purchase = MarketplacePurchasePoints.fromMap(
          purchaseRow(state: entry.key),
        );
        await open(t);
        expect(find.text(entry.value), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets('processing purchases explain delivery and the seven-day wait', (
    t,
  ) async {
    store.purchase = MarketplacePurchasePoints.fromMap({
      ...purchaseRow(),
      'eligible_at': null,
    });
    await open(t);
    expect(
      find.textContaining('after delivery and the seven-day return window'),
      findsOneWidget,
    );
  });
  testWidgets(
    'an open return shows a hold instead of promising an available date',
    (t) async {
      store.purchase = MarketplacePurchasePoints.fromMap(
        purchaseRow(hold: true),
      );
      await open(t);
      expect(find.textContaining('on hold'), findsOneWidget);
      expect(find.textContaining('Available after'), findsNothing);
    },
  );
  testWidgets(
    'refresh shows the authoritative credit without editing the wallet locally',
    (t) async {
      await open(t);
      store.purchase = MarketplacePurchasePoints.fromMap(
        purchaseRow(state: 'credited'),
      );
      await t.tap(find.byTooltip('Refresh purchase points'));
      await t.pumpAndSettle();
      expect(find.text('80 points earned'), findsOneWidget);
      expect(store.account.totalPoints, 0);
    },
  );
  testWidgets(
    'unavailable data offers retry without inventing a pending credit',
    (t) async {
      store.failure = StateError('Offline');
      await open(t);
      expect(find.text('Retry purchase points'), findsOneWidget);
      expect(find.text('80 points pending'), findsNothing);
      store.failure = null;
      await t.tap(find.text('Retry purchase points'));
      await t.pumpAndSettle();
      expect(find.text('80 points pending'), findsOneWidget);
    },
  );
  testWidgets('account changes hide the previous order reward', (t) async {
    await open(t);
    store.switchAccount('another-customer');
    await t.pumpAndSettle();
    expect(find.text('80 points pending'), findsNothing);
  });
  testWidgets(
    'a late response after an account change cannot expose purchase details',
    (t) async {
      final pending = PendingPurchaseStore();
      addTearDown(pending.close);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MarketplacePurchasePointsCard(
              orderId: 'order-a',
              store: pending,
            ),
          ),
        ),
      );
      pending.switchAccount(null);
      await t.pump();
      pending.response.complete(
        MarketplacePurchasePoints.fromMap(purchaseRow()),
      );
      await t.pumpAndSettle();
      expect(find.text('80 points pending'), findsNothing);
    },
  );
  testWidgets('order details includes the purchase-points card', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: OrderDetailPage(
          order: MarketplaceOrder(
            orderId: 'order-a',
            totalAmount: 800,
            status: 'completed',
            createdAt: DateTime.utc(2026, 11, 22),
            deliveryAddress: 'Fixture address',
            items: const [],
          ),
          rewards: store,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('80 points pending'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('purchase points fit a narrow dark screen with enlarged text', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await open(t, dark: true, scale: 1.5);
    expect(find.text('80 points pending'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets(
    'admin purchase rule has a simple editable rate and activation action',
    (t) async {
      store.ruleData = [
        RewardRule.fromMap({
          ...ruleRow(),
          'source_type': 'marketplace_order',
          'item_category': 'purchase',
          'rule_key': 'marketplace_purchase',
          'base_points': 1,
          'max_points': 2147483647,
          'is_active': true,
        }),
      ];
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: AdminRewardsPage(
              store: store,
              voucherStore: MemoryAdminOfferStore(store)..catalogue = [],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.byTooltip('Edit rule'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.ensureVisible(find.byTooltip('Edit rule'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Edit rule'));
      await t.pumpAndSettle();
      expect(find.text('Points per RM10 spent'), findsOneWidget);
      expect(find.text('Item type'), findsNothing);
      expect(find.text('Effective from'), findsNothing);
      expect(find.text('Deactivate rule'), findsNothing);
      await t.enterText(
        find.widgetWithText(TextFormField, 'Points per RM10 spent'),
        '2',
      );
      await t.tap(find.text('Save changes'));
      await t.pumpAndSettle();
      expect(find.text('2 points per RM10 spent'), findsOneWidget);
      await t.tap(find.text('Confirm changes'));
      await t.pumpAndSettle();
      expect(store.editedRules.single.$2['source_type'], 'marketplace_order');
      expect(store.editedRules.single.$2['base_points'], 2);
      expect(store.editedRules.single.$2['max_points'], 2147483647);
      await t.tap(find.text('Got it'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byTooltip('More rule actions'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('More rule actions'));
      await t.pumpAndSettle();
      expect(find.text('Deactivate rule'), findsOneWidget);
      expect(find.text('Delete rule'), findsNothing);
      await t.tap(find.text('Deactivate rule'));
      await t.pumpAndSettle();
      expect(find.text('Confirm deactivation'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(store.stateChanges, isEmpty);
    },
  );
  test(
    'purchase read transport sends only the order identity and handles absent legacy receipts',
    () async {
      final f = RewardHttpFixture();
      addTearDown(f.client.dispose);
      await f.signIn();
      var absent = false;
      f.extraResponder = (r) async =>
          r.url.path.endsWith('get_marketplace_purchase_points')
          ? http.Response(
              jsonEncode(absent ? null : purchaseRow()),
              200,
              headers: {'content-type': 'application/json'},
              request: r,
            )
          : null;
      final service = SupabaseRewardStore(f.client);
      expect((await service.purchasePoints('order-a'))!.points, 80);
      expect(jsonDecode(f.requests.last.body), {'p_order_id': 'order-a'});
      absent = true;
      expect(await service.purchasePoints('order-a'), isNull);
    },
  );
}
