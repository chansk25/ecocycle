import 'dart:async';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/screens/customer/rewards_page.dart';
import 'package:ecocycle/src/screens/admin/admin_rewards_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart' show SurfaceCard;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/reward_fixtures.dart';

void main() {
  late MemoryRewardStore store;
  setUp(() => store = MemoryRewardStore());
  tearDown(() => store.close());
  Future<void> open(
    WidgetTester tester, {
    bool admin = false,
    bool dark = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        home: Scaffold(
          body: admin
              ? AdminRewardsPage(store: store)
              : RewardsPage(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'customer shows real name/zero wallet and removes prototype points/voucher',
    (tester) async {
      await open(tester);
      expect(find.text('Test Customer'), findsOneWidget);
      expect(find.text('0 points'), findsOneWidget);
      expect(find.textContaining('1,860'), findsNothing);
      expect(find.textContaining('RM 5'), findsNothing);
      await tester.scrollUntilVisible(
        find.textContaining('No reward transactions yet.'),
        200,
      );
      expect(
        find.textContaining('No reward transactions yet.'),
        findsOneWidget,
      );
    },
  );
  testWidgets('absent backend displays unavailable without a fake wallet', (
    tester,
  ) async {
    store.failure = const PostgrestException(
      message: 'missing',
      code: 'PGRST202',
    );
    await open(tester);
    expect(find.textContaining('not available yet'), findsOneWidget);
    expect(find.text('0 points'), findsNothing);
  });

  testWidgets(
    'wallet separates available balance and authoritative lifetime earnings',
    (tester) async {
      store.account = RewardAccount.fromMap(
        walletRow(points: 100, earned: 600),
      );
      await open(tester);
      expect(find.text('100 points'), findsOneWidget);
      expect(find.text('Total earned points'), findsOneWidget);
      expect(find.text('600 points'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'older wallet response leaves lifetime total unavailable rather than inventing zero',
    (tester) async {
      await open(tester);
      expect(
        find.byKey(const ValueKey('lifetime-earned-points')),
        findsOneWidget,
      );
      expect(find.text('Not available yet'), findsOneWidget);
      expect(find.text('0 points'), findsOneWidget);
    },
  );

  testWidgets(
    'earned-points info opens on a normal phone tap and clears on account change',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      store.account = RewardAccount.fromMap(
        walletRow(points: 100, earned: 600),
      );
      await open(tester, dark: true);
      final info = find.byKey(const ValueKey('earned-points-info'));
      await tester.ensureVisible(info);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: info, matching: find.byIcon(Icons.info_outline)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.textContaining('Redeeming points does not reduce this total.'),
        findsOneWidget,
      );
      store.switchAccount(null);
      await tester.pumpAndSettle();
      expect(
        find.text('Your account changed. Close this window.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Redeeming points does not reduce this total.'),
        findsNothing,
      );
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'missing backend stops automatic retries but manual retry works',
    (tester) async {
      store.failure = const PostgrestException(
        message: 'missing',
        code: 'PGRST202',
      );
      await open(tester);
      final calls = store.loads;
      await tester.pump(const Duration(seconds: 90));
      await tester.pumpAndSettle();
      expect(store.loads, calls);
      expect(find.byType(AppLoadingIndicator), findsNothing);
      store.failure = null;
      await tester.tap(find.byTooltip('Refresh rewards'));
      await tester.pumpAndSettle();
      expect(find.text('0 points'), findsOneWidget);
      expect(find.textContaining('not available yet'), findsNothing);
    },
  );
  testWidgets('parent rebuild during silent retry never shows a stuck spinner', (
    tester,
  ) async {
    store.failure = Exception('offline');
    await open(tester);
    store.failure = null;
    final pending = Completer<RewardAccount>();
    store.pending = pending;
    await tester.pump(const Duration(seconds: 30));
    // Rebuild while the request is pending, as tab/lifecycle/theme changes can.
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: RewardsPage(store: store)),
      ),
    );
    expect(find.byType(AppLoadingIndicator), findsNothing);
    pending.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.byType(AppLoadingIndicator), findsNothing);
    expect(find.textContaining('Unable to load'), findsOneWidget);
  });
  testWidgets(
    'hung initial request times out and late result cannot overwrite retry',
    (tester) async {
      final pending = Completer<RewardAccount>();
      store.pending = pending;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: RewardsPage(store: store)),
        ),
      );
      await tester.pump(const Duration(seconds: 16));
      await tester.pumpAndSettle();
      expect(find.byType(AppLoadingIndicator), findsNothing);
      expect(find.textContaining('took too long'), findsOneWidget);
      store.pending = null;
      await tester.tap(find.byTooltip('Refresh rewards'));
      await tester.pumpAndSettle();
      pending.complete(RewardAccount.fromMap(walletRow(points: 500)));
      await tester.pumpAndSettle();
      expect(find.text('0 points'), findsOneWidget);
      expect(find.text('500 points'), findsNothing);
    },
  );
  testWidgets(
    'manual reload keeps wallet visible and shows shared loading indicator',
    (tester) async {
      await open(tester);
      final pending = Completer<RewardAccount>();
      store.pending = pending;
      await tester.tap(find.byTooltip('Refresh rewards'));
      await tester.pump();
      expect(find.text('0 points'), findsOneWidget);
      expect(find.byType(AppLoadingIndicator), findsOneWidget);
      pending.complete(store.account);
      await tester.pumpAndSettle();
      expect(find.byType(AppLoadingIndicator), findsNothing);
    },
  );
  testWidgets(
    'manual refresh joins a silent request and clears progress on unchanged data',
    (tester) async {
      await open(tester);
      final pending = Completer<RewardAccount>();
      store.pending = pending;
      await tester.pump(const Duration(seconds: 30));
      final calls = store.loads;
      expect(find.byType(AppLoadingIndicator), findsNothing);
      await tester.tap(find.byTooltip('Refresh rewards'));
      await tester.pump();
      expect(find.byType(AppLoadingIndicator), findsOneWidget);
      expect(store.loads, calls);
      pending.complete(store.account);
      await tester.pumpAndSettle();
      expect(find.byType(AppLoadingIndicator), findsNothing);
      expect(find.text('0 points'), findsOneWidget);
    },
  );
  testWidgets('idle polling is seamless, tab inactivity suspends polling', (
    tester,
  ) async {
    await open(tester);
    final calls = store.loads;
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(store.loads, calls + 1);
    expect(find.byType(AppLoadingIndicator), findsNothing);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: RewardsPage(store: store, active: false)),
      ),
    );
    final pausedCalls = store.loads;
    await tester.pump(const Duration(seconds: 30));
    expect(store.loads, pausedCalls);
  });
  testWidgets('sign out clears the previous customer data', (tester) async {
    await open(tester);
    store.switchAccount(null);
    await tester.pumpAndSettle();
    expect(find.text('Test Customer'), findsNothing);
    expect(find.text('0 points'), findsNothing);
    expect(find.textContaining('Please sign in'), findsOneWidget);
  });
  testWidgets('history details use real movement, date and resulting balance', (
    tester,
  ) async {
    store.transactions = [RewardTransaction.fromMap(transactionRow(3))];
    await open(tester);
    await tester.scrollUntilVisible(
      find.byType(RewardTransactionCard).hitTestable(),
      200,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(RewardTransactionCard));
    await tester.pumpAndSettle();
    expect(find.text('Balance afterwards: 30 points'), findsOneWidget);
    expect(find.text('Reference: transaction-3'), findsOneWidget);
    store.switchAccount(null);
    await tester.pumpAndSettle();
    expect(find.text('Reference: transaction-3'), findsNothing);
    expect(find.text('Balance afterwards: 30 points'), findsNothing);
    expect(
      find.text('Your account changed. Close this window.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'wallet previews three movements and View all opens independent full history',
    (tester) async {
      store.transactions = List.generate(
        25,
        (i) => RewardTransaction.fromMap(transactionRow(i)),
      );
      await open(tester);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.text('Adjustments'), findsNothing);
      await tester.scrollUntilVisible(find.text('View all').hitTestable(), 160);
      await tester.pumpAndSettle();
      await tester.tap(find.text('View all'));
      await tester.pumpAndSettle();
      expect(find.text('Points earned'), findsOneWidget);
      expect(find.text('Points used'), findsOneWidget);
      await tester.tap(find.text('Points used'));
      await tester.pumpAndSettle();
      expect(store.requestedType, 'redeem');
      expect(find.text('No transactions match these filters.'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('View all'), findsOneWidget);
      expect(find.text('Points used'), findsNothing);
      expect(store.requestedType, isNull);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'level badge reads the server tier without deriving it from spendable balance',
    (tester) async {
      store.account = RewardAccount.fromMap({
        ...walletRow(points: 0),
        'tier_level': 'gold',
      });
      await open(tester);
      expect(find.text('Level: Gold'), findsOneWidget);
      expect(find.text('0 points'), findsOneWidget);
    },
  );
  testWidgets('available points and redeem button stay on one row on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await open(tester);
    final points = find.byKey(const ValueKey('wallet-available-points'));
    final button = find.byKey(const ValueKey('wallet-redeem-rewards'));
    expect(
      tester.getCenter(button).dy,
      closeTo(tester.getCenter(points).dy, 1),
    );
    expect(
      tester.getTopLeft(button).dx,
      greaterThan(tester.getTopRight(points).dx),
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('voucher entry is honest about the missing fulfilment service', (
    tester,
  ) async {
    await open(tester);
    final button = find.byKey(const ValueKey('wallet-redeem-rewards'));
    final walletCard = find.ancestor(
      of: find.text('Available points'),
      matching: find.byType(SurfaceCard),
    );
    expect(find.descendant(of: walletCard, matching: button), findsOneWidget);
    expect(
      find.descendant(of: button, matching: find.byType(Icon)),
      findsNothing,
    );
    final panel = find
        .ancestor(of: button, matching: find.byType(LayoutBuilder))
        .first;
    expect(
      tester.getRect(button).right,
      closeTo(tester.getRect(panel).right, 1),
    );
    expect(
      find.text('Use your points for marketplace vouchers and coupons.'),
      findsNothing,
    );
    expect(find.text('Redeem rewards'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Redeem rewards').hitTestable(),
      180,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Redeem rewards'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Voucher options are being configured'),
      findsOneWidget,
    );
    expect(find.text('Redeem Voucher'), findsNothing);
    expect(store.account.totalPoints, 0);
  });
  testWidgets(
    'tier details explains approved thresholds, qualifying earnings and spending',
    (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('View tier details'));
      await tester.pumpAndSettle();
      expect(find.text('How reward levels work'), findsOneWidget);
      expect(find.text('Current level: Basic'), findsOneWidget);
      expect(find.text('You are here'), findsOneWidget);
      expect(find.text('0–499 qualifying earned points'), findsOneWidget);
      expect(find.text('500–1,999 qualifying earned points'), findsOneWidget);
      expect(
        find.text('2,000 or more qualifying earned points'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'Opening balances and manual balance adjustments do not count',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Reversed earnings are removed'),
        findsOneWidget,
      );
      expect(
        find.textContaining('100 available points, while remaining Silver'),
        findsOneWidget,
      );
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.text('Level: Basic'), findsOneWidget);
      expect(store.account.totalPoints, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'tier journey highlights server Silver even when available points are zero',
    (tester) async {
      store.account = RewardAccount.fromMap({
        ...walletRow(points: 0, earned: 600),
        'tier_level': 'silver',
      });
      await open(tester);
      await tester.tap(find.byTooltip('View tier details'));
      await tester.pumpAndSettle();
      expect(find.text('Current level: Silver'), findsOneWidget);
      expect(find.text('Total earned points: 600'), findsOneWidget);
      expect(
        find.text('Next level: Gold at 2,000 qualifying earned points.'),
        findsOneWidget,
      );
      expect(find.text('Reached'), findsOneWidget);
      expect(find.text('You are here'), findsOneWidget);
      expect(find.byKey(const ValueKey('tier-node-silver')), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      store.switchAccount(null);
      await tester.pumpAndSettle();
      expect(find.text('Current level: Silver'), findsNothing);
      expect(
        find.text('Your account changed. Close this window.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'tier details show server zero distinctly from an unavailable total',
    (tester) async {
      store.account = RewardAccount.fromMap(walletRow(earned: 0));
      await open(tester);
      await tester.tap(find.byTooltip('View tier details'));
      await tester.pumpAndSettle();
      expect(find.text('Total earned points: 0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Gold journey identifies the highest level with all earlier milestones reached',
    (tester) async {
      store.account = RewardAccount.fromMap({
        ...walletRow(points: 0),
        'tier_level': 'gold',
      });
      await open(tester);
      await tester.tap(find.byTooltip('View tier details'));
      await tester.pumpAndSettle();
      expect(find.text('Current level: Gold'), findsOneWidget);
      expect(find.text('You have reached the highest level.'), findsOneWidget);
      expect(find.text('Reached'), findsNWidgets(2));
      expect(find.text('You are here'), findsOneWidget);
    },
  );
  testWidgets('narrow dark wallet supports large text without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(body: RewardsPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'tier popup remains scrollable on a narrow dark screen with large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.4)),
            child: child!,
          ),
          home: Scaffold(body: RewardsPage(store: store)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('View tier details'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        find.text('2,000 or more qualifying earned points'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  testWidgets(
    'admin has real wallets and inactive rules; no balance adjustment action',
    (tester) async {
      store.ruleData = [RewardRule.fromMap(ruleRow())];
      await open(tester, admin: true);
      expect(find.text('Customer wallets'), findsOneWidget);
      expect(find.text('Test Customer'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Inactive'), 200);
      expect(find.text('Inactive'), findsOneWidget);
      expect(find.text('Adjust balance'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('admin publish requires confirmation; cancel causes no write', (
    tester,
  ) async {
    store.ruleData = [RewardRule.fromMap(ruleRow())];
    await open(tester, admin: true);
    await tester.scrollUntilVisible(find.text('Publish').hitTestable(), 200);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Publish only after'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.stateChanges, isEmpty);
  });
  testWidgets('admin new version validates fields before write', (
    tester,
  ) async {
    await open(tester, admin: true);
    await tester.scrollUntilVisible(find.text('New version'), 200);
    await tester.tap(find.text('New version'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save inactive version'));
    await tester.pumpAndSettle();
    expect(store.createdRules, isEmpty);
    expect(find.textContaining('Enter 1–100 characters.'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
