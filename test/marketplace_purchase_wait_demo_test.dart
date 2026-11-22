import 'dart:async';
import 'dart:convert';
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/models/marketplace_purchase_points.dart';
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/services/reward_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/marketplace_purchase_points.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'marketplace_purchase_points_test.dart' show purchaseRow;
import 'reward_store_test.dart' show RewardHttpFixture;
import 'support/reward_fixtures.dart';

Map<String, dynamic> demoPurchaseRow({bool credited = false}) => {
  ...purchaseRow(state: credited ? 'credited' : 'pending'),
  'demo_wait_skipped_at': credited ? '2026-11-22T01:00:00Z' : null,
  'demo_skip_available': !credited,
  'can_skip_demo_wait': !credited,
};

class DemoPurchaseStore extends MemoryRewardStore
    implements MarketplacePurchaseDemoStore {
  DemoPurchaseStore() {
    purchase = MarketplacePurchasePoints.fromMap(demoPurchaseRow());
  }
  final skips = <String>[];
  Completer<MarketplacePurchasePoints>? pendingSkip;
  Object? skipFailure;
  @override
  Future<MarketplacePurchasePoints> skipPurchaseWait(String orderId) async {
    skips.add(orderId);
    if (skipFailure != null) throw skipFailure!;
    return pendingSkip != null
        ? pendingSkip!.future
        : MarketplacePurchasePoints.fromMap(demoPurchaseRow(credited: true));
  }
}

void main() {
  late DemoPurchaseStore store;
  setUp(() => store = DemoPurchaseStore());
  tearDown(() => store.close());
  Future<void> open(
    WidgetTester t, {
    String order = 'order-a',
    bool dark = false,
    double scale = 1,
    VoidCallback? onEnded,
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
              orderId: order,
              store: store,
              onDemoWindowEnded: onEnded,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester t) async {
    await t.tap(find.byKey(const Key('skip-purchase-wait-demo')));
    await t.pumpAndSettle();
    await t.tap(find.text('Confirm skip'));
    await t.pumpAndSettle();
  }

  test(
    'the original ten attributes remain and optional demo fields default off',
    () {
      final legacy = MarketplacePurchasePoints.fromMap(purchaseRow());
      expect(legacy.demoWaitSkippedAt, isNull);
      expect(legacy.demoSkipAvailable, false);
      expect(legacy.canSkipDemoWait, false);
      final demo = MarketplacePurchasePoints.fromMap(
        demoPurchaseRow(credited: true),
      );
      expect(demo.demoWaitSkippedAt, DateTime.utc(2026, 11, 22, 1));
      expect(demo.orderId, legacy.orderId);
      expect(demo.ruleId, legacy.ruleId);
      expect(demo.eligibleSpendCents, legacy.eligibleSpendCents);
    },
  );

  testWidgets('normal and older API responses do not show the demo action', (
    t,
  ) async {
    store.purchase = MarketplacePurchasePoints.fromMap(purchaseRow());
    await open(t);
    expect(find.text('Skip 7 days (demo)'), findsNothing);
    expect(find.text('80 points pending'), findsOneWidget);
  });
  testWidgets('undelivered demo purchases explain why skipping is disabled', (
    t,
  ) async {
    store.purchase = MarketplacePurchasePoints.fromMap({
      ...demoPurchaseRow(),
      'eligible_at': null,
      'can_skip_demo_wait': false,
    });
    await open(t);
    expect(
      t
          .widget<OutlinedButton>(
            find.byKey(const Key('skip-purchase-wait-demo')),
          )
          .onPressed,
      isNull,
    );
    expect(
      find.text('Complete delivery first to try this demo.'),
      findsOneWidget,
    );
  });
  testWidgets('held demo purchases require the return to be resolved', (
    t,
  ) async {
    store.purchase = MarketplacePurchasePoints.fromMap({
      ...demoPurchaseRow(),
      'hold_for_return': true,
      'can_skip_demo_wait': false,
    });
    await open(t);
    expect(
      t
          .widget<OutlinedButton>(
            find.byKey(const Key('skip-purchase-wait-demo')),
          )
          .onPressed,
      isNull,
    );
    expect(
      find.text('Resolve the return or refund before trying this demo.'),
      findsOneWidget,
    );
  });
  testWidgets('cancelling the consequence review does not release points', (
    t,
  ) async {
    await open(t);
    await t.tap(find.text('Skip 7 days (demo)'));
    await t.pumpAndSettle();
    expect(
      find.textContaining(
        'normal Rewards wallet now and ends the return window',
      ),
      findsOneWidget,
    );
    expect(store.skips, isEmpty);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(store.skips, isEmpty);
    expect(find.text('80 points pending'), findsOneWidget);
    expect(
      t
          .widget<OutlinedButton>(
            find.byKey(const Key('skip-purchase-wait-demo')),
          )
          .onPressed,
      isNotNull,
    );
  });
  testWidgets(
    'confirmed demo uses the server result and reports success once',
    (t) async {
      var ended = 0;
      await open(t, onEnded: () => ended++);
      await confirm(t);
      expect(store.skips, ['order-a']);
      expect(
        find.text('Points credited successfully!'),
        findsOneWidget,
        reason: t
            .widgetList<Text>(find.byType(Text))
            .map((v) => v.data)
            .join(' | '),
      );
      expect(find.text('80 points earned'), findsOneWidget);
      expect(find.text('Skip 7 days (demo)'), findsNothing);
      expect(store.account.totalPoints, 0); // No client-side wallet arithmetic.
      expect(ended, 1);
      await t.tap(find.text('Got it'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Refresh purchase points'));
      store.purchase = MarketplacePurchasePoints.fromMap(
        demoPurchaseRow(credited: true),
      );
      await t.pumpAndSettle();
      expect(ended, 1);
    },
  );
  testWidgets('a pending release disables refresh and repeat submission', (
    t,
  ) async {
    store.pendingSkip = Completer();
    await open(t);
    await confirm(t);
    expect(store.skips, ['order-a']);
    expect(find.text('Checking demo…'), findsOneWidget);
    expect(
      t
          .widget<OutlinedButton>(
            find.byKey(const Key('skip-purchase-wait-demo')),
          )
          .onPressed,
      isNull,
    );
    expect(
      t
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Refresh purchase points',
            ),
          )
          .onPressed,
      isNull,
    );
    store.pendingSkip!.complete(
      MarketplacePurchasePoints.fromMap(demoPurchaseRow(credited: true)),
    );
    await t.pumpAndSettle();
    expect(store.skips, ['order-a']);
  });
  testWidgets(
    'uncertain results do not invent a credit and allow authoritative refresh',
    (t) async {
      store.skipFailure = const RewardException(
        'Refresh purchase points before trying again.',
      );
      await open(t);
      await confirm(t);
      expect(find.text('Demo release unsuccessful'), findsOneWidget);
      expect(find.text('80 points earned'), findsNothing);
      await t.tap(find.text('Got it'));
      await t.pumpAndSettle();
      store.purchase = MarketplacePurchasePoints.fromMap(
        demoPurchaseRow(credited: true),
      );
      await t.tap(find.byTooltip('Refresh purchase points'));
      await t.pumpAndSettle();
      expect(find.text('80 points earned'), findsOneWidget);
      expect(store.skips.length, 1);
    },
  );
  testWidgets('a response for another order is never shown as successful', (
    t,
  ) async {
    store.pendingSkip = Completer();
    await open(t);
    await confirm(t);
    store.pendingSkip!.complete(
      MarketplacePurchasePoints.fromMap({
        ...demoPurchaseRow(credited: true),
        'order_id': 'wrong-order',
      }),
    );
    await t.pumpAndSettle();
    expect(find.text('Demo release unsuccessful'), findsOneWidget);
    expect(find.text('80 points earned'), findsNothing);
  });
  testWidgets(
    'account changes invalidate an open confirmation before submission',
    (t) async {
      await open(t);
      await t.tap(find.text('Skip 7 days (demo)'));
      await t.pumpAndSettle();
      store.switchAccount('another-customer');
      await t.pumpAndSettle();
      expect(
        find.textContaining('This action is no longer available.'),
        findsOneWidget,
      );
      expect(find.text('80 purchase points'), findsNothing);
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Confirm skip'),
            )
            .onPressed,
        isNull,
      );
      expect(store.skips, isEmpty);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
    },
  );
  testWidgets(
    'a late release after sign-out does not expose the prior credit',
    (t) async {
      store.pendingSkip = Completer();
      await open(t);
      await confirm(t);
      store.switchAccount(null);
      store.pendingSkip!.complete(
        MarketplacePurchasePoints.fromMap(demoPurchaseRow(credited: true)),
      );
      await t.pumpAndSettle();
      expect(find.text('80 points earned'), findsNothing);
      expect(find.text('Points credited successfully!'), findsNothing);
    },
  );
  testWidgets('a late release for the old order cannot replace a new order', (
    t,
  ) async {
    store.pendingSkip = Completer();
    await open(t);
    await confirm(t);
    store.purchase = MarketplacePurchasePoints.fromMap({
      ...demoPurchaseRow(),
      'order_id': 'order-b',
      'points': 25,
    });
    await open(t, order: 'order-b');
    store.pendingSkip!.complete(
      MarketplacePurchasePoints.fromMap(demoPurchaseRow(credited: true)),
    );
    await t.pumpAndSettle();
    expect(find.text('25 points pending'), findsOneWidget);
    expect(find.text('80 points earned'), findsNothing);
    expect(find.text('Points credited successfully!'), findsNothing);
    // Changing orders during the review also invalidates the root dialog,
    // without asking that separate route to rebuild during its parent's build.
    await t.tap(find.text('Skip 7 days (demo)'));
    await t.pumpAndSettle();
    store.purchase = MarketplacePurchasePoints.fromMap({
      ...demoPurchaseRow(),
      'order_id': 'order-c',
      'points': 10,
    });
    await open(t, order: 'order-c');
    expect(
      find.textContaining('This action is no longer available.'),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(store.skips, ['order-a']);
  });

  for (final alreadySkipped in [false, true]) {
    testWidgets(
      'order return action follows the authoritative demo marker: $alreadySkipped',
      (t) async {
        t.view.physicalSize = const Size(800, 1800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        store.purchase = MarketplacePurchasePoints.fromMap(
          demoPurchaseRow(credited: alreadySkipped),
        );
        final now = DateTime.now();
        await t.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: OrderDetailPage(
              order: MarketplaceOrder(
                orderId: 'order-a',
                totalAmount: 800,
                status: 'completed',
                createdAt: now,
                completedAt: now.subtract(const Duration(hours: 1)),
                deliveryAddress: 'Fixture only',
                items: const [],
                payment: MarketplacePayment(
                  paymentId: 'payment-a',
                  orderId: 'order-a',
                  paymentMethod: 'stripe_checkout',
                  amount: 800,
                  paymentStatus: 'paid',
                  paidAt: now,
                  transactionRef: 'fixture',
                ),
              ),
              rewards: store,
            ),
          ),
        );
        await t.pumpAndSettle();
        if (!alreadySkipped) {
          expect(find.byKey(const Key('request-return')), findsOneWidget);
          await confirm(t);
        }
        expect(find.byKey(const Key('request-return')), findsNothing);
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'demo action and consequence review fit narrow dark enlarged text',
    (t) async {
      t.view.physicalSize = const Size(320, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await open(t, dark: true, scale: 1.5);
      await t.tap(find.text('Skip 7 days (demo)'));
      await t.pumpAndSettle();
      expect(find.text('Skip the seven-day wait?'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
    },
  );

  test(
    'demo transport sends only an order ID and safely retries the same identity',
    () async {
      final f = RewardHttpFixture();
      addTearDown(f.client.dispose);
      await f.signIn();
      f.extraResponder = (r) async =>
          r.url.path.endsWith('demo_skip_marketplace_purchase_wait')
          ? http.Response(
              jsonEncode(demoPurchaseRow(credited: true)),
              200,
              headers: {'content-type': 'application/json'},
              request: r,
            )
          : null;
      final service = SupabaseRewardStore(f.client);
      expect((await service.skipPurchaseWait('order-a')).state, 'credited');
      expect((await service.skipPurchaseWait('order-a')).state, 'credited');
      final calls = f.requests
          .where(
            (r) => r.url.path.endsWith('demo_skip_marketplace_purchase_wait'),
          )
          .toList();
      expect(calls.length, 2);
      expect(
        calls.every(
          (r) => jsonEncode(jsonDecode(r.body)) == '{"p_order_id":"order-a"}',
        ),
        true,
      );
    },
  );
  test(
    'demo transport handles an absent migration without a raw backend error',
    () async {
      final f = RewardHttpFixture();
      addTearDown(f.client.dispose);
      await f.signIn();
      f.missing = 'demo_skip_marketplace_purchase_wait';
      await expectLater(
        SupabaseRewardStore(f.client).skipPurchaseWait('order-a'),
        throwsA(
          isA<RewardException>().having(
            (e) => e.message,
            'message',
            'The purchase demo update is not available yet.',
          ),
        ),
      );
    },
  );
  test(
    'demo transport rejects a late mutation result after sign-out',
    () async {
      final f = RewardHttpFixture();
      addTearDown(f.client.dispose);
      await f.signIn();
      final wait = Completer<void>();
      final started = Completer<void>();
      f.extraResponder = (r) async {
        if (!r.url.path.endsWith('demo_skip_marketplace_purchase_wait')) {
          return null;
        }
        started.complete();
        await wait.future;
        return http.Response(
          jsonEncode(demoPurchaseRow(credited: true)),
          200,
          headers: {'content-type': 'application/json'},
          request: r,
        );
      };
      final result = SupabaseRewardStore(f.client).skipPurchaseWait('order-a');
      final checked = expectLater(result, throwsA(isA<RewardException>()));
      await started.future;
      await f.client.auth.signOut();
      wait.complete();
      await checked;
    },
  );
}
