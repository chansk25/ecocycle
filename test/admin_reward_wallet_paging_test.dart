import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/screens/admin/admin_rewards_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/admin_reward_wallet_card.dart';
import 'support/reward_fixtures.dart';
import 'support/voucher_fixtures.dart';

class PagedWalletStore extends MemoryRewardStore {
  final requests = <({String? after, String search, int limit})>[];
  Completer<RewardPage<RewardAccount>>? delayed;
  Object? walletFailure;
  int ruleReads = 0;
  List<RewardAccount> get all => List.generate(
    13,
    (i) => RewardAccount.fromMap({
      ...walletRow(
        id: 'wallet-${i.toString().padLeft(2, '0')}',
        customer: 'customer-$i',
      ),
      'display_name': 'Customer $i',
    }),
  );
  @override
  Future<RewardPage<RewardAccount>> accounts({
    String? after,
    String search = '',
    int limit = 5,
  }) async {
    requests.add((after: after, search: search, limit: limit));
    if (delayed != null) {
      final response = delayed!;
      delayed = null;
      return response.future;
    }
    if (walletFailure != null) throw walletFailure!;
    final query = search.toLowerCase();
    final filtered = all.indexed
        .where(
          (entry) =>
              (after == null ||
                  entry.$2.rewardAccountId.compareTo(after) > 0) &&
              (entry.$2.displayName.toLowerCase().contains(query) ||
                  'person${entry.$1}@example.invalid'.contains(query)),
        )
        .map((entry) => entry.$2)
        .toList();
    return RewardPage(filtered.take(limit).toList(), filtered.length > limit);
  }

  @override
  Future<RewardPage<RewardRule>> rules({RewardRule? before}) async {
    ruleReads++;
    return super.rules(before: before);
  }
}

void main() {
  late PagedWalletStore store;
  setUp(() => store = PagedWalletStore());
  tearDown(() => store.close());
  Finder customer(String name) => find.descendant(
    of: find.byType(AdminRewardWalletCard),
    matching: find.text(name),
  );
  Future<void> open(WidgetTester t) async {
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
  }

  Future<void> reveal(
    WidgetTester t,
    Finder target, {
    double delta = 200,
  }) async {
    if (target.evaluate().isEmpty) {
      await t.scrollUntilVisible(
        target,
        delta,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await t.ensureVisible(target);
    await t.pump(const Duration(milliseconds: 100));
  }

  Future<void> page(WidgetTester t, String key) async {
    final button = find.byKey(ValueKey(key));
    await reveal(t, button);
    await t.tap(button);
    await t.pumpAndSettle();
  }

  Future<void> search(WidgetTester t, String value) async {
    final field = find.byKey(const ValueKey('wallet-search'));
    await reveal(t, field, delta: -200);
    await t.enterText(field, value);
    await t.pump(const Duration(milliseconds: 350));
    await t.pump();
  }

  testWidgets(
    'five rows replace each page and Previous restores the correct cursor',
    (t) async {
      await open(t);
      await reveal(t, find.byKey(const ValueKey('wallet-next')));
      expect(find.byType(AdminRewardWalletCard), findsNWidgets(5));
      final rulesBefore = store.ruleReads;
      await page(t, 'wallet-next');
      expect(find.byType(AdminRewardWalletCard), findsNWidgets(5));
      expect(store.requests.last.after, 'wallet-04');
      expect(customer('Customer 0'), findsNothing);
      expect(find.text('Page 2'), findsOneWidget);
      await page(t, 'wallet-next');
      expect(find.byType(AdminRewardWalletCard), findsNWidgets(3));
      expect(
        t
            .widget<OutlinedButton>(find.byKey(const ValueKey('wallet-next')))
            .onPressed,
        isNull,
      );
      await page(t, 'wallet-previous');
      expect(store.requests.last.after, 'wallet-04');
      expect(find.byType(AdminRewardWalletCard), findsNWidgets(5));
      expect(store.ruleReads, rulesBefore);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'search finds off-page customers by name or email and resets pagination',
    (t) async {
      await open(t);
      await page(t, 'wallet-next');
      await search(t, 'Customer 12');
      expect(store.requests.last.after, isNull);
      expect(customer('Customer 12'), findsOneWidget);
      expect(find.byType(AdminRewardWalletCard), findsOneWidget);
      await search(t, 'PERSON11@EXAMPLE.INVALID');
      expect(customer('Customer 11'), findsOneWidget);
      await search(t, 'nobody');
      expect(find.text('No customers match your search.'), findsOneWidget);
      expect(find.byType(AdminRewardWalletCard), findsNothing);
      await reveal(t, find.byTooltip('Clear customer search'), delta: -200);
      await t.tap(find.byTooltip('Clear customer search'));
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      expect(store.requests.last.search, isEmpty);
      expect(find.byType(AdminRewardWalletCard), findsNWidgets(5));
    },
  );

  testWidgets('a newer search cannot be replaced by an older response', (
    t,
  ) async {
    await open(t);
    final response = Completer<RewardPage<RewardAccount>>();
    store.delayed = response;
    await search(t, 'Customer 1');
    await search(t, 'Customer 12');
    expect(customer('Customer 12'), findsOneWidget);
    response.complete(RewardPage(store.all.take(5).toList(), true));
    await t.pumpAndSettle();
    expect(customer('Customer 12'), findsOneWidget);
    expect(customer('Customer 0'), findsNothing);
  });

  testWidgets(
    'account changes cancel pending searches and clear previous wallet rows',
    (t) async {
      await open(t);
      final response = Completer<RewardPage<RewardAccount>>();
      store.delayed = response;
      await search(t, 'Customer 1');
      store.switchAccount(null);
      await t.pumpAndSettle();
      response.complete(RewardPage(store.all.take(5).toList(), true));
      await t.pumpAndSettle();
      expect(find.byType(AdminRewardWalletCard), findsNothing);
      expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('wallet-search')))
            .controller!
            .text,
        isEmpty,
      );
    },
  );

  testWidgets('retry repeats the failed next or previous wallet page', (
    t,
  ) async {
    await open(t);
    for (final forward in [true, false]) {
      store.walletFailure = StateError('Connection lost');
      await page(t, forward ? 'wallet-next' : 'wallet-previous');
      final attempted = store.requests.last;
      store.walletFailure = null;
      await reveal(t, find.text('Retry wallets'), delta: -200);
      await t.tap(find.text('Retry wallets'));
      await t.pumpAndSettle();
      expect(store.requests.last, attempted);
      expect(find.text(forward ? 'Page 2' : 'Page 1'), findsOneWidget);
      expect(customer(forward ? 'Customer 5' : 'Customer 0'), findsOneWidget);
    }
  });

  testWidgets('a new search clears a failed page target', (t) async {
    await open(t);
    store.walletFailure = StateError('Not connected');
    await page(t, 'wallet-next');
    store.walletFailure = null;
    await search(t, 'Customer 12');
    expect(store.requests.last.after, isNull);
    expect(customer('Customer 12'), findsOneWidget);
    expect(find.text('Retry wallets'), findsNothing);
  });

  testWidgets('wallet failure offers retry while reward rules remain usable', (
    t,
  ) async {
    store.walletFailure = StateError('Unavailable');
    await open(t);
    await reveal(t, find.text('Retry wallets'));
    expect(find.text('No customer wallets yet.'), findsNothing);
    expect(store.ruleReads, 1);
    store.walletFailure = null;
    await t.tap(find.text('Retry wallets'));
    await t.pumpAndSettle();
    expect(find.byType(AdminRewardWalletCard), findsNWidgets(5));
    expect(find.text('Retry wallets'), findsNothing);
  });
}
