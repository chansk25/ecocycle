import 'dart:async';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/models/reward_voucher_data.dart';
import 'package:ecocycle/src/screens/customer/redeem_rewards_page.dart';
import 'package:ecocycle/src/screens/customer/voucher_picker_page.dart';
import 'package:ecocycle/src/services/reward_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/reward_fixtures.dart';
import 'support/voucher_fixtures.dart';

void main() {
  late MemoryRewardStore rewards;
  late MemoryVoucherStore vouchers;
  setUp(() {
    rewards = MemoryRewardStore();
    vouchers = MemoryVoucherStore(rewards);
  });
  tearDown(() => rewards.close());
  testWidgets(
    'notification destination shows owned vouchers without redemption controls',
    (tester) async {
      vouchers.owned = [RewardVoucher.fromMap(voucherRow())];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: RedeemRewardsPage(
              rewards: rewards,
              vouchers: vouchers,
              ownedOnly: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('My vouchers'), findsOneWidget);
      expect(find.text('RM5 Marketplace voucher'), findsOneWidget);
      expect(find.text('Voucher options'), findsNothing);
      expect(find.text('Redeem voucher'), findsNothing);
    },
  );
  Future<void> open(WidgetTester tester, {int points = 2000}) async {
    rewards.account = RewardAccount.fromMap(walletRow(points: points));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: RedeemRewardsPage(rewards: rewards, vouchers: vouchers),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester) async {
    await tester.tap(find.text('RM5 Marketplace voucher').first);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Redeem voucher').hitTestable(),
      100,
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'actual catalogue and balance; insufficient points cannot redeem',
    (tester) async {
      await open(tester, points: 0);
      await choose(tester);
      final button = tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Redeem voucher'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(button.onPressed, isNull);
      expect(vouchers.redemptions, 0);
      expect(find.textContaining('not have enough points'), findsOneWidget);
    },
  );
  testWidgets(
    'confirmation and server success refresh real balance and owned voucher',
    (tester) async {
      await open(tester);
      await choose(tester);
      await tester.tap(find.text('Redeem voucher'));
      await tester.pumpAndSettle();
      expect(vouchers.redemptions, 0);
      await tester.tap(find.text('Confirm redemption'));
      await tester.pumpAndSettle();
      expect(vouchers.redemptions, 1);
      expect(find.text('1500 points'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Status: issued'), 120);
      expect(find.text('Status: issued'), findsOneWidget);
    },
  );
  testWidgets(
    'unknown failure never fabricates a voucher or changes displayed points',
    (tester) async {
      vouchers.failure = const RewardException(
        'Response unavailable. Retry the same request.',
      );
      await open(tester);
      await choose(tester);
      await tester.tap(find.text('Redeem voucher'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm redemption'));
      await tester.pumpAndSettle();
      expect(find.text('2000 points'), findsOneWidget);
      expect(vouchers.owned, isEmpty);
      expect(find.textContaining('Response unavailable'), findsOneWidget);
    },
  );
  testWidgets(
    'cancelling voucher confirmation preserves the wallet and sends no redemption',
    (tester) async {
      await open(tester);
      await choose(tester);
      await tester.tap(find.text('Redeem voucher'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(vouchers.redemptions, 0);
      expect(find.text('2000 points'), findsOneWidget);
    },
  );
  testWidgets(
    'an account change while confirming redemption sends no request',
    (tester) async {
      await open(tester);
      await choose(tester);
      await tester.tap(find.text('Redeem voucher'));
      await tester.pumpAndSettle();
      rewards.switchAccount(null);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm redemption'));
      await tester.pumpAndSettle();
      expect(vouchers.redemptions, 0);
    },
  );
  testWidgets('pending redemption disables repeated actions until response', (
    tester,
  ) async {
    final pending = Completer<void>();
    vouchers.pending = pending;
    await open(tester);
    await choose(tester);
    await tester.tap(find.text('Redeem voucher'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm redemption'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(vouchers.redemptions, 1);
    expect(find.text('Redeeming…'), findsOneWidget);
    pending.complete();
    await tester.pumpAndSettle();
    expect(vouchers.redemptions, 1);
  });
  testWidgets(
    'account switch clears wallet and catalogue before a late response',
    (tester) async {
      await open(tester);
      rewards.switchAccount(null);
      await tester.pumpAndSettle();
      expect(find.text('2000 points'), findsNothing);
      expect(find.text('RM5 Marketplace voucher'), findsNothing);
    },
  );
  testWidgets('voucher picker cannot use a voucher below the payable minimum', (
    tester,
  ) async {
    vouchers.owned = [...[]]; // explicitly empty until redeemed in the fixture
    await vouchers.redeem('offer-1');
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: VoucherPickerPage(store: vouchers, subtotalCents: 600),
      ),
    );
    await tester.pumpAndSettle();
    final button = tester.widget<TextButton>(
      find.ancestor(
        of: find.text('Use voucher'),
        matching: find.byType(TextButton),
      ),
    );
    expect(button.onPressed, isNull);
    rewards.switchAccount(null);
    await tester.pumpAndSettle();
    expect(find.text('RM5 Marketplace voucher'), findsNothing);
  });
}
