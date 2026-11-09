import 'dart:async';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/services/reward_controller.dart';
import 'package:ecocycle/src/services/reward_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/reward_fixtures.dart';

void main() {
  late MemoryRewardStore store;
  late RewardController controller;
  setUp(() {
    store = MemoryRewardStore();
    controller = RewardController(store);
  });
  tearDown(() async {
    controller.dispose();
    await store.close();
  });
  test(
    'zero wallet is real; no fabricated transactions; unchanged silent reads do not notify',
    () async {
      await controller.refresh();
      expect(controller.account!.totalPoints, 0);
      expect(controller.transactions, isEmpty);
      var notifications = 0;
      controller.addListener(() => notifications++);
      await controller.refresh(silent: true);
      expect(notifications, 0);
      store.account = RewardAccount.fromMap(walletRow(points: 10));
      await controller.refresh(silent: true);
      expect(notifications, 1);
      expect(controller.account!.totalPoints, 10);
    },
  );
  test(
    'missing migration is unavailable, never presented as zero balance',
    () async {
      store.failure = const PostgrestException(
        message: 'Missing RPC',
        code: 'PGRST202',
      );
      await controller.refresh();
      expect(controller.account, isNull);
      expect(controller.error, contains('not available yet'));
    },
  );

  test(
    'earned total is optional and changes independently of spendable points',
    () async {
      await controller.refresh();
      expect(controller.account!.lifetimeEarnedPoints, isNull);
      store.account = RewardAccount.fromMap(
        walletRow(points: 100, earned: 600),
      );
      await controller.refresh();
      expect(controller.account!.totalPoints, 100);
      expect(controller.account!.lifetimeEarnedPoints, 600);
      var notifications = 0;
      controller.addListener(() => notifications++);
      store.account = RewardAccount.fromMap(
        walletRow(points: 100, earned: 700),
      );
      await controller.refresh(silent: true);
      expect(notifications, 1);
      expect(controller.account!.lifetimeEarnedPoints, 700);
    },
  );
  test(
    'account switch immediately clears history and ignores a late wallet response',
    () async {
      await controller.refresh();
      final pending = Completer<RewardAccount>();
      store.pending = pending;
      final old = controller.refresh();
      store.pending = null;
      store.account = RewardAccount.fromMap(
        walletRow(id: 'wallet-b', customer: 'customer-b'),
      );
      store.switchAccount('user-b');
      expect(controller.account, isNull);
      expect(controller.transactions, isEmpty);
      pending.complete(RewardAccount.fromMap(walletRow(points: 500)));
      await old;
      await Future<void>.delayed(Duration.zero);
      expect(controller.account!.rewardAccountId, 'wallet-b');
      expect(controller.account!.totalPoints, 0);
    },
  );
  test('keyset pages append and filters start a fresh page', () async {
    store.transactions = List.generate(
      25,
      (i) => RewardTransaction.fromMap(transactionRow(i)),
    );
    await controller.refresh();
    expect(controller.transactions.length, 20);
    expect(controller.hasMore, true);
    await controller.more();
    expect(store.cursor, 'transaction-19');
    expect(controller.transactions.length, 25);
    expect(controller.hasMore, false);
    await controller.filter(source: 'home_collection', type: 'earn');
    expect(store.cursor, isNull);
    expect(controller.transactions, isEmpty);
    expect(store.requestedSource, 'home_collection');
  });
  test(
    'failed background read preserves existing wallet and history with an error',
    () async {
      store.transactions = [RewardTransaction.fromMap(transactionRow(1))];
      await controller.refresh();
      store.failure = Exception('offline');
      await controller.refresh(silent: true);
      expect(controller.account, isNotNull);
      expect(controller.transactions.length, 1);
      expect(controller.error, isNotNull);
    },
  );
  test('safe error messages do not expose raw backend details', () {
    expect(
      rewardErrorMessage(
        const PostgrestException(message: 'secret-detail', code: 'XX000'),
      ),
      isNot(contains('secret-detail')),
    );
  });
  test(
    'background refresh updates wallet while preserving loaded history pages',
    () async {
      store.transactions = List.generate(
        25,
        (i) => RewardTransaction.fromMap(transactionRow(i)),
      );
      await controller.refresh();
      await controller.more();
      store.transactions.insert(
        0,
        RewardTransaction.fromMap(transactionRow(99)),
      );
      store.account = RewardAccount.fromMap(walletRow(points: 260));
      await controller.refresh(silent: true);
      expect(controller.account!.totalPoints, 260);
      expect(controller.transactions.length, 25);
      expect(
        controller.transactions.first.rewardTransactionId,
        'transaction-0',
      );
      expect(controller.newActivityAvailable, true);
      await controller.refresh();
      expect(
        controller.transactions.first.rewardTransactionId,
        'transaction-99',
      );
      expect(controller.newActivityAvailable, false);
    },
  );
}
