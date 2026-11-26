import 'dart:async';
import 'dart:convert';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/services/reward_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/reward_fixtures.dart';

class RewardHttpFixture {
  Future<http.Response?> Function(http.Request)? extraResponder;
  static const user = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  final requests = <http.Request>[];
  Completer<void>? pending;
  String? missing;
  List<Map<String, dynamic>>? historyRows;
  String get token {
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    return '${part({'alg': 'HS256'})}.${part({'sub': user, 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.fixture';
  }

  late final client = SupabaseClient(
    'https://example.supabase.co',
    'fixture-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      requests.add(request);
      final extra = await extraResponder?.call(request);
      if (extra != null) return extra;
      final path = request.url.path.split('/').last;
      if (path == missing) {
        return http.Response(
          jsonEncode({'code': 'PGRST202', 'message': 'Function absent'}),
          404,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }
      Object? body;
      switch (path) {
        case 'token':
          body = {
            'access_token': token,
            'refresh_token': 'fixture-refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': user,
              'email': 'fixture@example.invalid',
              'aud': 'authenticated',
              'app_metadata': {},
              'user_metadata': {},
              'created_at': '2026-01-01T00:00:00Z',
            },
          };
        case 'payment_reward_wallet':
          if (pending != null) await pending!.future;
          body = walletRow();
        case 'get_reward_history':
          body = {'rows': historyRows ?? List.generate(21, transactionRow)};
        case 'order_item':
          body = [
            {
              'order_id': 'activity-3',
              'quantity': 1,
              'product_snapshot': {'product_name': 'Xiaomi Pad 6'},
              'marketplace_product': {'product_name': 'Renamed listing'},
            },
            {
              'order_id': 'activity-3',
              'quantity': 2,
              'marketplace_product': {'product_name': 'USB adapter'},
            },
          ];
        case 'disposal_record':
          body = [
            {'disposal_id': 'activity-0', 'item_type': 'computer_mouse'},
          ];
        case 'admin_search_reward_accounts':
          body = [walletRow()];
        case 'admin_list_reward_rules':
          body = [ruleRow()];
        case 'get_reward_tier_benefits':
          body = {'silver_percent': 5, 'gold_percent': 10, 'revision': 1};
        case 'admin_get_reward_tier_benefits':
        case 'admin_save_reward_tier_benefits':
          body = {
            'policy_id': true,
            'silver_percent': 5,
            'gold_percent': 10,
            'revision': 1,
            'updated_at': '2026-11-21T00:00:00Z',
            'updated_by': null,
          };
        case 'admin_create_reward_rule':
        case 'admin_save_reward_rule':
          body = 'rule-1';
        case 'admin_delete_reward_rule':
        case 'admin_change_reward_rule_state':
          body = 'rule-1';
        case 'admin_set_reward_rule_active':
          body = null;
        case 'logout':
          body = null;
        default:
          throw StateError('Unexpected request: $path');
      }
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }),
  );
  Future<void> signIn() async {
    await client.auth.signInWithPassword(
      email: 'fixture@example.invalid',
      password: 'fixture',
    );
  }
}

void main() {
  late RewardHttpFixture fixture;
  late SupabaseRewardStore store;
  setUp(() {
    fixture = RewardHttpFixture();
    store = SupabaseRewardStore(fixture.client);
  });
  tearDown(() => fixture.client.dispose());
  test(
    'all endpoints require authentication before issuing a request',
    () async {
      for (final call in <Future<Object?> Function()>[
        store.wallet,
        () => store.purchasePoints('order-a'),
        () => store.history('other'),
        store.accounts,
        store.rules,
        () => store.createRule({}),
        () => store.setRuleActive('rule', true),
        () => store.saveRule({}),
        () => store.createSmartBinRule(
          itemType: 'Battery',
          points: 10,
          requestId: '00000000-0000-4000-8000-000000000001',
        ),
        () => store.changeRuleState(RewardRule.fromMap(ruleRow()), true),
        () => store.deleteRule(RewardRule.fromMap(ruleRow())),
        store.tierBenefits,
        store.adminTierBenefits,
        () => store.saveTierBenefits(
          silverPercent: 5,
          goldPercent: 10,
          expectedRevision: 1,
        ),
      ]) {
        await expectLater(call(), throwsA(isA<RewardException>()));
      }
      expect(fixture.requests, isEmpty);
    },
  );
  test(
    'benefit settings read complete admin metadata and update only rates with a revision guard',
    () async {
      await fixture.signIn();
      final rates = await store.tierBenefits();
      expect(rates.silverPercent, 5);
      expect(rates.goldPercent, 10);
      final policy = await store.adminTierBenefits();
      expect(policy.policyId, true);
      expect(policy.updatedBy, isNull);
      await store.saveTierBenefits(
        silverPercent: 10,
        goldPercent: 20,
        expectedRevision: policy.revision,
      );
      expect(
        fixture.requests.last.url.path,
        '/rest/v1/rpc/admin_save_reward_tier_benefits',
      );
      expect(jsonDecode(fixture.requests.last.body), {
        'p_silver_percent': 10,
        'p_gold_percent': 20,
        'p_expected_revision': 1,
      });
    },
  );
  test(
    'wallet resolves identity on server with no customer/points request parameters',
    () async {
      await fixture.signIn();
      final account = await store.wallet();
      expect(account.customerId, 'customer-a');
      expect(account.customerId, isNot(RewardHttpFixture.user));
      final request = fixture.requests.last;
      expect(request.url.path, '/rest/v1/rpc/payment_reward_wallet');
      expect(jsonDecode(request.body), isEmpty);
    },
  );
  test(
    'creating an inactive manual rule normalizes the item and uses one RPC',
    () async {
      await fixture.signIn();
      fixture.extraResponder = (request) async =>
          request.url.path.endsWith('admin_create_smart_bin_reward_rule')
          ? http.Response(
              jsonEncode('00000000-0000-4000-8000-000000000002'),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            )
          : null;
      await store.createSmartBinRule(
        itemType: ' Phone--Charger ',
        points: 20,
        requestId: '00000000-0000-4000-8000-000000000001',
      );
      final request = fixture.requests.last;
      expect(
        request.url.path,
        '/rest/v1/rpc/admin_create_smart_bin_reward_rule',
      );
      expect(jsonDecode(request.body), {
        'p_item_type': 'phone_charger',
        'p_points': 20,
        'p_request_id': '00000000-0000-4000-8000-000000000001',
      });
    },
  );
  test(
    'wallet search sends the cursor and trims the sixth lookahead row',
    () async {
      await fixture.signIn();
      Map<String, dynamic>? sent;
      fixture.extraResponder = (request) async {
        if (!request.url.path.endsWith('admin_search_reward_accounts')) {
          return null;
        }
        sent = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
        return http.Response(
          jsonEncode(List.generate(6, (i) => walletRow(id: 'account-$i'))),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      };
      final result = await store.accounts(
        after: 'account-before',
        search: '  PERSON@example.invalid  ',
      );
      expect(sent, {
        'p_search': 'PERSON@example.invalid',
        'p_after': 'account-before',
        'p_limit': 5,
      });
      expect(result.rows.length, 5);
      expect(result.hasMore, true);
      expect(result.rows.last.rewardAccountId, 'account-4');
    },
  );
  test(
    'history uses bounded keyset RPC with server source/type/date filtering',
    () async {
      await fixture.signIn();
      final before = RewardTransaction.fromMap(transactionRow(40));
      final page = await store.history(
        'wallet-a',
        before: before,
        source: 'home_collection',
        type: 'earn',
        from: DateTime.utc(2026, 1, 1),
        to: DateTime.utc(2026, 2, 1),
      );
      expect(page.rows.length, 20);
      expect(page.hasMore, true);
      expect(page.rows.first.calculationBreakdown, isNull);
      final request = fixture.requests.singleWhere(
        (r) => r.url.path.endsWith('/get_reward_history'),
      );
      final params = jsonDecode(request.body) as Map;
      expect(params['p_account_id'], 'wallet-a');
      expect(params['p_before_id'], 'transaction-40');
      expect(params['p_limit'], 20);
      expect(params['p_source'], 'home_collection');
      expect(params['p_type'], 'earn');
      expect(params['p_from'], '2026-01-01T00:00:00.000Z');
    },
  );
  test(
    'history attaches item names only to matching disposals on the visible page',
    () async {
      await fixture.signIn();
      final page = await store.history('wallet-a');
      expect(page.rows.first.disposalItemType, 'computer_mouse');
      expect(page.rows[1].disposalItemType, isNull);
      final lookup = fixture.requests.singleWhere(
        (r) => r.url.path.endsWith('/disposal_record'),
      );
      expect(lookup.url.queryParameters['select'], 'disposal_id,item_type');
      expect(
        lookup.url.queryParameters['disposal_id'],
        contains('activity-19'),
      );
      expect(
        lookup.url.queryParameters['disposal_id'],
        isNot(contains('activity-20')),
      );
      fixture.missing = 'disposal_record';
      final fallback = await store.history('wallet-a');
      expect(fallback.rows.first.disposalItemType, isNull);
      expect(fallback.rows.first.points, page.rows.first.points);
    },
  );
  test(
    'marketplace rewards display purchased names from their own order',
    () async {
      await fixture.signIn();
      fixture.historyRows = [
        transactionRow(3, source: 'marketplace_order'),
        transactionRow(4, source: 'marketplace_order'),
        transactionRow(0),
      ];
      final page = await store.history('wallet-a');
      expect(page.rows[0].marketplaceItems, [
        'Xiaomi Pad 6',
        'USB adapter × 2',
      ]);
      expect(page.rows[1].marketplaceItems, isEmpty);
      expect(page.rows[2].disposalItemType, 'computer_mouse');
      fixture.missing = 'order_item';
      final fallback = await store.history('wallet-a');
      expect(fallback.rows[0].marketplaceItems, isEmpty);
      expect(fallback.rows[0].points, page.rows[0].points);
    },
  );
  test('late response after sign-out is rejected', () async {
    await fixture.signIn();
    final wait = Completer<void>();
    fixture.pending = wait;
    final result = store.wallet();
    final expectation = expectLater(result, throwsA(isA<RewardException>()));
    await Future<void>.delayed(Duration.zero);
    await fixture.client.auth.signOut();
    wait.complete();
    await expectation;
  });
  test(
    'missing migration is surfaced, and admin actions use only scoped RPCs',
    () async {
      await fixture.signIn();
      fixture.missing = 'payment_reward_wallet';
      await expectLater(store.wallet(), throwsA(isA<PostgrestException>()));
      fixture.missing = null;
      expect((await store.accounts()).rows.single.totalPoints, 0);
      expect((await store.rules()).rows.single.isActive, false);
      await store.createRule({'rule_key': 'approved-example'});
      await store.setRuleActive('rule-1', false);
      final paths = fixture.requests
          .where((r) => r.url.path.startsWith('/rest/'))
          .map((r) => r.url.path);
      expect(paths.every((p) => p.startsWith('/rest/v1/rpc/')), true);
      expect(
        paths.any((p) => p.contains('award') || p.contains('redeem')),
        false,
      );
    },
  );
  test(
    'editing and publication send complete expected rule snapshots through protected RPCs',
    () async {
      await fixture.signIn();
      final rule = RewardRule.fromMap(ruleRow());
      await store.saveRule({
        'rule_key': rule.ruleKey,
        'source_type': rule.sourceType,
        'item_category': rule.itemCategory,
        'base_points': 25,
      }, existing: rule);
      var request = fixture.requests.last;
      expect(request.url.path, '/rest/v1/rpc/admin_save_reward_rule');
      var params = jsonDecode(request.body) as Map;
      expect(params['p_rule_id'], rule.ruleId);
      expect(params['p_expected'], rule.toMap());
      expect((params['p_expected'] as Map).length, 18);
      await store.changeRuleState(rule, true);
      request = fixture.requests.last;
      expect(request.url.path, '/rest/v1/rpc/admin_change_reward_rule_state');
      params = jsonDecode(request.body) as Map;
      expect(params['p_expected'], rule.toMap());
      expect(params['p_active'], true);
      await store.deleteRule(rule);
      request = fixture.requests.last;
      expect(request.url.path, '/rest/v1/rpc/admin_delete_reward_rule');
      params = jsonDecode(request.body) as Map;
      expect(params['p_rule_id'], rule.ruleId);
      expect(params['p_expected'], rule.toMap());
    },
  );
}
