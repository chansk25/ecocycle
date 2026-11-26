import 'dart:async';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/models/reward_voucher_data.dart';
import 'package:ecocycle/src/screens/customer/rewards_page.dart';
import 'package:ecocycle/src/screens/admin/admin_rewards_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart' show SurfaceCard;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/reward_fixtures.dart';
import 'support/voucher_fixtures.dart';

void main() {
  late MemoryRewardStore store;
  late MemoryAdminOfferStore offers;
  setUp(() {
    store = MemoryRewardStore();
    offers = MemoryAdminOfferStore(store)..catalogue = [];
  });
  tearDown(() => store.close());
  for (final (source, sourceLabel, original, title) in [
    (
      'smart_bin_disposal',
      'Smart Bin disposal',
      'original-earn',
      'Points reversed',
    ),
    (
      'marketplace_order',
      'Marketplace purchase',
      'original-purchase',
      'Points reversed',
    ),
    ('smart_bin_disposal', 'Smart Bin disposal', null, 'Points adjustment'),
  ]) {
    testWidgets('$title shows $source as context for a debit', (tester) async {
      final tx = RewardTransaction.fromMap({
        ...transactionRow(1, source: source),
        'transaction_type': 'adjust',
        'points': -100,
        'reverses_transaction_id': original,
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RewardTransactionCard(transaction: tx, store: store),
          ),
        ),
      );
      expect(find.text(title), findsOneWidget);
      expect(find.textContaining('$sourceLabel · '), findsOneWidget);
      expect(find.text('-100'), findsOneWidget);
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.text('Source'), findsOneWidget);
      expect(find.text(sourceLabel), findsOneWidget);
    });
  }
  testWidgets('marketplace reward shows the purchase in history and details', (
    tester,
  ) async {
    final transaction = RewardTransaction.fromMap({
      ...transactionRow(3, source: 'marketplace_order'),
      'marketplace_items': ['Xiaomi Pad 6', 'USB adapter × 2'],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RewardTransactionCard(transaction: transaction, store: store),
        ),
      ),
    );
    expect(find.textContaining('Xiaomi Pad 6 +1 more · '), findsOneWidget);
    await tester.tap(find.text('Marketplace purchase'));
    await tester.pumpAndSettle();
    expect(find.text('Items purchased'), findsOneWidget);
    expect(find.text('Xiaomi Pad 6\nUSB adapter × 2'), findsOneWidget);
  });
  testWidgets(
    'voucher redemption identifies the voucher and the points spent',
    (tester) async {
      final transaction = RewardTransaction.fromMap({
        ...transactionRow(3, source: 'reward_redemption'),
        'transaction_type': 'redeem',
        'points': -10,
        'voucher_title': 'RM5 Marketplace voucher',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RewardTransactionCard(transaction: transaction, store: store),
          ),
        ),
      );
      expect(find.textContaining('RM5 Marketplace voucher · '), findsOneWidget);
      expect(find.text('-10'), findsOneWidget);
      await tester.tap(find.text('Voucher redemption'));
      await tester.pumpAndSettle();
      expect(find.text('Voucher'), findsOneWidget);
      expect(find.text('RM5 Marketplace voucher'), findsOneWidget);
    },
  );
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
              ? AdminRewardsPage(store: store, voucherStore: offers)
              : RewardsPage(store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('admin groups rule guidance and catalogue on the Rewards page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    offers.catalogue = [RewardOffer.fromMap(offerRow())];
    await open(tester, admin: true);
    expect(
      tester.getTopLeft(find.text('Voucher catalogue')).dy,
      lessThan(tester.getTopLeft(find.text('Level benefits')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Level benefits')).dy,
      lessThan(tester.getTopLeft(find.text('Customer wallets')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Customer wallets')).dy,
      lessThan(tester.getTopLeft(find.text('Reward rules')).dy),
    );
    final note = find.text(
      'Set points for accepted items and Marketplace purchases.',
    );
    expect(
      tester.getTopLeft(note).dy,
      greaterThan(tester.getTopLeft(find.text('Reward rules')).dy),
    );
    await tester.ensureVisible(find.text('Voucher catalogue'));
    await tester.pumpAndSettle();
    expect(find.text('RM5 Marketplace voucher'), findsOneWidget);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('inline catalogue publishes a voucher without leaving Rewards', (
    tester,
  ) async {
    await open(tester, admin: true);
    await tester.ensureVisible(find.text('Create voucher'));
    await tester.tap(find.text('Create voucher'));
    await tester.pumpAndSettle();
    for (final entry in {
      'title': 'RM5 Marketplace voucher',
      'points_cost': '500',
      'discount_cents': '500',
      'minimum_spend_cents': '700',
      'validity_days': '30',
      'terms': 'One voucher per order.',
    }.entries) {
      final field = find.byKey(ValueKey('voucher-field-${entry.key}'));
      await tester.ensureVisible(field);
      await tester.enterText(field, entry.value);
    }
    await tester.tap(find.text('Publish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm publishing'));
    await tester.pumpAndSettle();
    expect(offers.createdOffers.single['points_cost'], 500);
    expect(offers.publicationChanges, isEmpty);
    expect(find.byType(AdminRewardsPage), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Rewards refresh also refreshes the embedded voucher catalogue', (
    tester,
  ) async {
    await open(tester, admin: true);
    final before = offers.offerLoads;
    expect(find.byTooltip('Refresh rewards'), findsOneWidget);
    expect(find.byTooltip('Refresh offers'), findsNothing);
    await tester.tap(find.byTooltip('Refresh rewards'));
    await tester.pumpAndSettle();
    expect(offers.offerLoads, before + 1);
  });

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
        scrollable: find.byType(Scrollable).first,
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
    store.transactions = [
      RewardTransaction.fromMap({
        ...transactionRow(3),
        'disposal_item_type': 'computer_mouse',
      }),
    ];
    await open(tester);
    await tester.scrollUntilVisible(
      find.byType(RewardTransactionCard).hitTestable(),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Smart Bin disposal'), findsOneWidget);
    expect(find.textContaining('Computer mouse · '), findsOneWidget);
    await tester.tap(find.byType(RewardTransactionCard));
    await tester.pumpAndSettle();
    expect(find.text('30 points'), findsOneWidget);
    expect(find.text('Item disposed'), findsOneWidget);
    expect(find.text('transaction-3'), findsNothing);
    expect(find.text('Disposal ID'), findsNothing);
    expect(find.text('Type'), findsNothing);
    store.switchAccount(null);
    await tester.pumpAndSettle();
    expect(find.text('transaction-3'), findsNothing);
    expect(find.text('30 points'), findsNothing);
    expect(
      find.text('Your account changed. Close this window.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'wallet expands and collapses in place and keeps filters in a separate view',
    (tester) async {
      store.transactions = List.generate(
        25,
        (i) => RewardTransaction.fromMap(transactionRow(i)),
      );
      await open(tester);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(find.text('Adjustments'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('View all').hitTestable(),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.byType(RewardTransactionCard), findsNWidgets(3));
      Future<void> tapVisible(Finder action) async {
        await tester.ensureVisible(action);
        await tester.pumpAndSettle();
        await tester.tap(action);
        await tester.pumpAndSettle();
      }

      await tapVisible(find.text('View all'));
      expect(find.byType(RewardTransactionCard), findsNWidgets(20));
      await tapVisible(find.text('Load more'));
      expect(find.byType(RewardTransactionCard), findsNWidgets(25));
      await tapVisible(find.text('Show less'));
      expect(find.byType(RewardTransactionCard), findsNWidgets(3));
      await tapVisible(find.byTooltip('Filter reward history'));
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
      scrollable: find.byType(Scrollable).first,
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
      expect(find.text('0–99 qualifying earned points'), findsOneWidget);
      expect(find.text('100–199 qualifying earned points'), findsOneWidget);
      expect(
        find.text('Next level: Silver at 100 qualifying earned points.'),
        findsOneWidget,
      );
      expect(find.text('200 or more qualifying earned points'), findsOneWidget);
      expect(
        find.textContaining(
          'Verified eligible activity earnings count towards your level.',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Reversed earnings are removed'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'reduces your available balance, while you remain Silver',
        ),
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
        ...walletRow(points: 0, earned: 150),
        'tier_level': 'silver',
      });
      await open(tester);
      await tester.tap(find.byTooltip('View tier details'));
      await tester.pumpAndSettle();
      expect(find.text('Current level: Silver'), findsOneWidget);
      expect(find.text('Total earned points: 150'), findsOneWidget);
      expect(
        find.text('Next level: Gold at 200 qualifying earned points.'),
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
      expect(find.text('200 or more qualifying earned points'), findsOneWidget);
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
      await tester.scrollUntilVisible(
        find.text('Test Customer'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Test Customer'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Inactive'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Inactive'), findsOneWidget);
      expect(find.text('Adjust balance'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  Future<void> openRuleMenu(WidgetTester tester) async {
    final menu = find.byTooltip('More rule actions');
    await tester.scrollUntilVisible(
      menu.hitTestable(),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(menu);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'admin activation from the menu requires confirmation; cancel causes no write',
    (tester) async {
      store.ruleData = [RewardRule.fromMap(ruleRow())];
      await open(tester, admin: true);
      await openRuleMenu(tester);
      await tester.tap(find.text('Activate rule'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Activate this rule for accepted items? The item must be supported by the Smart Bin.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.stateChanges, isEmpty);
      await openRuleMenu(tester);
      await tester.tap(find.text('Activate rule'));
      await tester.pumpAndSettle();
      expect(find.text('Activate this rule?'), findsOneWidget);
      store.ruleData = [
        RewardRule.fromMap({...ruleRow(), 'is_active': true}),
      ];
      await tester.tap(find.text('Confirm activation'));
      await tester.pumpAndSettle();
      expect(store.stateChanges.single, ('rule-1', true));
      expect(find.text('Rule activated successfully!'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.text('Active'), findsOneWidget);
    },
  );
  Future<void> openEdit(WidgetTester tester) async {
    await open(tester, admin: true);
    await tester.scrollUntilVisible(
      find.byTooltip('Edit rule').hitTestable(),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit rule'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'unsupported activation shows a clear message and leaves the rule inactive',
    (tester) async {
      store.ruleData = [
        RewardRule.fromMap({
          ...ruleRow(),
          'item_category': 'laptop',
          'base_points': 70,
        }),
      ];
      await open(tester, admin: true);
      await openRuleMenu(tester);
      await tester.tap(find.text('Activate rule'));
      await tester.pumpAndSettle();
      store.failure = const PostgrestException(
        message: 'This item is not supported by the Smart Bin yet.',
        code: '22023',
      );
      await tester.tap(find.text('Confirm activation'));
      await tester.pumpAndSettle();
      expect(find.text('Rule activation unsuccessful'), findsOneWidget);
      expect(
        find.text(
          'This item is not supported by the Smart Bin yet. The rule stays inactive.',
        ),
        findsWidgets,
      );
      expect(store.stateChanges, isEmpty);
      expect(store.ruleData.single.isActive, false);
    },
  );

  testWidgets(
    'a new manual unsupported item rule is created inactive without advanced fields',
    (tester) async {
      await open(tester, admin: true);
      await tester.scrollUntilVisible(
        find.text('New rule').hitTestable(),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('New rule'));
      await tester.pumpAndSettle();
      expect(find.text('Reward source'), findsNothing);
      for (final label in [
        'Rule key',
        'Maximum points per activity',
        'Campaign bonus points',
        'Optional points per kg',
        'Effective from',
        'Effective until (optional)',
        'Campaign start (optional)',
        'Campaign end (optional)',
      ]) {
        expect(find.widgetWithText(TextFormField, label), findsNothing);
      }
      expect(find.text('Copy to new version'), findsNothing);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Item type'),
            )
            .controller!
            .text,
        isEmpty,
      );
      await tester.tap(find.text('Create rule'));
      await tester.pumpAndSettle();
      expect(store.createdRules, isEmpty);
      expect(
        find.text('Enter a valid whole number of points.'),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Item type'),
        ' LAPTOP ',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Points per accepted item'),
        '10',
      );
      await tester.tap(find.text('Create rule'));
      await tester.pumpAndSettle();
      expect(store.createdRules, isEmpty);
      expect(find.text('Create rule?'), findsOneWidget);
      await tester.tap(find.text('Create rule'));
      await tester.pumpAndSettle();
      final created = store.createdRules.single;
      expect(created['_request_id'], matches(r'^[0-9a-f-]{36}$'));
      expect({...created}..remove('_request_id'), {
        'source_type': 'smart_bin_disposal',
        'item_category': 'laptop',
        'base_points': 10,
      });
      expect(find.text('Rule created successfully!'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.text('Inactive'), findsOneWidget);
      expect(store.ruleData.single.isActive, false);
      expect(store.stateChanges, isEmpty);
    },
  );
  for (final active in [true, false]) {
    testWidgets(
      'new manual item rejects a duplicate ${active ? 'active' : 'inactive'} rule',
      (tester) async {
        store.ruleData = [
          RewardRule.fromMap({...ruleRow(), 'is_active': active}),
        ];
        await open(tester, admin: true);
        await tester.scrollUntilVisible(
          find.text('New rule').hitTestable(),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('New rule'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Item type'),
          ' USB--CABLE ',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Points per accepted item'),
          '50',
        );
        await tester.tap(find.text('Create rule'));
        await tester.pumpAndSettle();
        expect(
          find.text('This item already has a rule. Edit the existing rule.'),
          findsOneWidget,
        );
        expect(store.createdRules, isEmpty);
        expect(find.text('Create rule?'), findsNothing);
      },
    );
  }
  for (final cancel in [true, false]) {
    testWidgets(
      cancel
          ? 'cancel creating a manual rule writes nothing'
          : 'server duplicate rejection does not claim creation success',
      (tester) async {
        await open(tester, admin: true);
        await tester.scrollUntilVisible(
          find.text('New rule').hitTestable(),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('New rule'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Item type'),
          'AA battery',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Points per accepted item'),
          '15',
        );
        await tester.tap(find.text('Create rule'));
        await tester.pumpAndSettle();
        expect(find.text('Create rule?'), findsOneWidget);
        if (!cancel) {
          store.failure = const PostgrestException(
            message: 'This item already has a rule. Edit the existing rule.',
            code: '22023',
          );
        }
        await tester.tap(find.text(cancel ? 'Cancel' : 'Create rule'));
        await tester.pumpAndSettle();
        expect(store.createdRules, isEmpty);
        expect(find.text('Rule created successfully!'), findsNothing);
        if (!cancel) {
          expect(find.text('Rule creation unsuccessful'), findsOneWidget);
          expect(
            find.text('This item already has a rule. Edit the existing rule.'),
            findsWidgets,
          );
        }
      },
    );
  }
  testWidgets(
    'existing inactive Smart Bin rule edits its points without creating another rule',
    (tester) async {
      store.ruleData = [RewardRule.fromMap(ruleRow())];
      await openEdit(tester);
      expect(find.widgetWithText(TextFormField, 'Rule key'), findsNothing);
      expect(find.text('Reward source'), findsNothing);
      expect(
        find.widgetWithText(TextFormField, 'Points per accepted item'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(TextFormField, 'Effective from'),
        findsNothing,
      );
      expect(find.text('New inactive rule version'), findsNothing);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Points per accepted item'),
        '25',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(store.createdRules, isEmpty);
      expect(store.editedRules.single.$1.ruleId, 'rule-1');
      expect(store.editedRules.single.$2['base_points'], 25);
      expect(store.editedRules.single.$2['rule_key'], ruleRow()['rule_key']);
      expect(find.text('Rule updated successfully!'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'published rule edit has one confirmation and keeps earlier awards',
    (tester) async {
      store.ruleData = [
        RewardRule.fromMap({...ruleRow(), 'is_active': true}),
      ];
      await openEdit(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Points per accepted item'),
        '30',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(store.editedRules, isEmpty);
      expect(find.text('Save rule changes?'), findsOneWidget);
      await tester.tap(find.text('Confirm changes'));
      await tester.pumpAndSettle();
      expect(store.editedRules.single.$2['base_points'], 30);
      expect(find.text('Rule updated successfully!'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets('cancel published rule confirmation performs no write', (
    tester,
  ) async {
    store.ruleData = [
      RewardRule.fromMap({...ruleRow(), 'is_active': true}),
    ];
    await openEdit(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Points per accepted item'),
      '30',
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.editedRules, isEmpty);
  });
  testWidgets(
    'Smart Bin rule cards omit version, cap, campaign and scheduling text',
    (tester) async {
      store.ruleData = [RewardRule.fromMap(ruleRow())];
      await open(tester, admin: true);
      await tester.scrollUntilVisible(
        find.byTooltip('Edit rule').hitTestable(),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('10 points'), findsOneWidget);
      expect(find.text('per accepted item'), findsOneWidget);
      expect(find.textContaining('cap 100'), findsNothing);
      expect(find.textContaining('Campaign bonus:'), findsNothing);
      expect(find.textContaining(' · v1'), findsNothing);
      expect(find.text('Copy to new version'), findsNothing);
    },
  );
  testWidgets('Home Collection edits retain their rate and scheduling values', (
    tester,
  ) async {
    store.ruleData = [
      RewardRule.fromMap({
        ...ruleRow(),
        'source_type': 'home_collection',
        'weight_points_per_kg': 2.5,
      }),
    ];
    await openEdit(tester);
    expect(
      find.widgetWithText(TextFormField, 'Optional points per kg'),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(TextFormField, 'Effective from'),
      findsOneWidget,
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(store.editedRules.single.$2['weight_points_per_kg'], 2.5);
    expect(
      store.editedRules.single.$2['effective_from'],
      '2026-12-01T00:00:00.000Z',
    );
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets('rule editor closes without saving when the account changes', (
    tester,
  ) async {
    store.ruleData = [RewardRule.fromMap(ruleRow())];
    await openEdit(tester);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Points per accepted item'),
      '25',
    );
    store.switchAccount(null);
    await tester.pumpAndSettle();
    expect(find.text('Save changes'), findsNothing);
    expect(store.editedRules, isEmpty);
  });
  testWidgets(
    'failed edits show an unsuccessful popup and do not claim success',
    (tester) async {
      store.ruleData = [RewardRule.fromMap(ruleRow())];
      await openEdit(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Points per accepted item'),
        '25',
      );
      store.failure = const PostgrestException(
        message: 'This rule changed.',
        code: '40001',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Rule update unsuccessful'), findsOneWidget);
      expect(
        find.text('This rule changed. Refresh the page and try again.'),
        findsWidgets,
      );
      expect(find.text('Rule updated successfully!'), findsNothing);
      expect(store.editedRules, isEmpty);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets('simple editor fits a narrow dark screen without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    store.ruleData = [RewardRule.fromMap(ruleRow())];
    await open(tester, admin: true, dark: true);
    await tester.scrollUntilVisible(
      find.byTooltip('Edit rule').hitTestable(),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit rule'));
    await tester.pumpAndSettle();
    expect(find.text('Save changes'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });
  testWidgets('card has pencil and more icons; Delete requires confirmation', (
    tester,
  ) async {
    store.ruleData = [
      RewardRule.fromMap({...ruleRow(), 'is_active': true}),
    ];
    await open(tester, admin: true);
    await tester.scrollUntilVisible(
      find.byTooltip('More rule actions').hitTestable(),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Edit rule'), findsOneWidget);
    expect(find.text('Deactivate'), findsNothing);
    await tester.tap(find.byTooltip('More rule actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete rule'));
    await tester.pumpAndSettle();
    expect(find.text('Delete rule?'), findsOneWidget);
    expect(store.deletedRules, isEmpty);
    await tester.tap(find.text('Confirm delete'));
    await tester.pumpAndSettle();
    expect(store.deletedRules.single.ruleId, 'rule-1');
    expect(find.text('Rule deleted successfully!'), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('More rule actions'), findsNothing);
  });
  testWidgets('cancel delete keeps the rule and makes no request', (
    tester,
  ) async {
    store.ruleData = [RewardRule.fromMap(ruleRow())];
    await open(tester, admin: true);
    await tester.scrollUntilVisible(
      find.byTooltip('More rule actions').hitTestable(),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More rule actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete rule'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.deletedRules, isEmpty);
    expect(find.byTooltip('Edit rule'), findsOneWidget);
  });
  testWidgets(
    'deactivation is in the menu and editing contains no state action',
    (tester) async {
      store.ruleData = [
        RewardRule.fromMap({...ruleRow(), 'is_active': true}),
      ];
      await openEdit(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Points per accepted item'),
        '30',
      );
      expect(find.text('Deactivate rule'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await openRuleMenu(tester);
      await tester.tap(find.text('Deactivate rule'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm deactivation'));
      await tester.pumpAndSettle();
      expect(store.editedRules, isEmpty);
      expect(store.stateChanges.single, ('rule-1', false));
      expect(find.text('Rule deactivated successfully!'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'failed delete leaves the rule visible and shows the failure popup',
    (tester) async {
      store.ruleData = [RewardRule.fromMap(ruleRow())];
      await open(tester, admin: true);
      await tester.scrollUntilVisible(
        find.byTooltip('More rule actions').hitTestable(),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More rule actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete rule'));
      await tester.pumpAndSettle();
      store.failure = const PostgrestException(
        message: 'This rule changed.',
        code: '40001',
      );
      await tester.tap(find.text('Confirm delete'));
      await tester.pumpAndSettle();
      expect(find.text('Rule deletion unsuccessful'), findsOneWidget);
      expect(store.deletedRules, isEmpty);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Edit rule'), findsOneWidget);
    },
  );
}
