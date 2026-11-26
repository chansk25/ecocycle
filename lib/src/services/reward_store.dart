import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/reward_data.dart';
import '../models/reward_tier_benefits.dart';
import '../models/marketplace_purchase_points.dart';

String normalizeRewardItemType(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '_');

abstract class RewardStore {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<RewardAccount> wallet();
  Future<MarketplacePurchasePoints?> purchasePoints(String orderId);
  Future<RewardPage<RewardTransaction>> history(
    String accountId, {
    RewardTransaction? before,
    String? source,
    String? type,
    DateTime? from,
    DateTime? to,
  });
  Future<RewardPage<RewardAccount>> accounts({
    String? after,
    String search = '',
    int limit = 5,
  });
  Future<RewardPage<RewardRule>> rules({RewardRule? before});
  Future<void> createRule(Map<String, dynamic> rule);
  Future<void> setRuleActive(String ruleId, bool active);
  Future<void> saveRule(Map<String, dynamic> rule, {RewardRule? existing});
  Future<void> createSmartBinRule({
    required String itemType,
    required int points,
    required String requestId,
  });
  Future<void> changeRuleState(RewardRule rule, bool active);
  Future<void> deleteRule(RewardRule rule);
  Future<RewardTierBenefits> tierBenefits();
  Future<AdminRewardTierBenefits> adminTierBenefits();
  Future<void> saveTierBenefits({
    required int silverPercent,
    required int goldPercent,
    required int expectedRevision,
  });
}

abstract class MarketplacePurchaseDemoStore {
  Future<MarketplacePurchasePoints> skipPurchaseWait(String orderId);
}

class SupabaseRewardStore implements RewardStore, MarketplacePurchaseDemoStore {
  SupabaseRewardStore(this.client);
  final SupabaseClient client;
  @override
  Future<MarketplacePurchasePoints> skipPurchaseWait(String orderId) async {
    try {
      final result = await _rpc('demo_skip_marketplace_purchase_wait', {
        'p_order_id': orderId,
      }).timeout(const Duration(seconds: 15));
      return MarketplacePurchasePoints.fromMap(
        Map<String, dynamic>.from(result as Map),
      );
    } on PostgrestException catch (error) {
      if (['PGRST202', '42883'].contains(error.code)) {
        throw const RewardException(
          'The purchase demo update is not available yet.',
        );
      }
      if (error.code == '22023') throw RewardException(error.message);
      if (error.code == '42501') {
        throw const RewardException(
          'This demo needs Demo shortcuts enabled, an approved test account and a demo purchase.',
        );
      }
      rethrow;
    } on TimeoutException {
      throw const RewardException(
        'The demo result could not be confirmed. Refresh purchase points before trying again.',
      );
    }
  }

  @override
  Future<MarketplacePurchasePoints?> purchasePoints(String orderId) async {
    final row = await _rpc('get_marketplace_purchase_points', {
      'p_order_id': orderId,
    }).timeout(const Duration(seconds: 15));
    return row == null
        ? null
        : MarketplacePurchasePoints.fromMap(
            Map<String, dynamic>.from(row as Map),
          );
  }

  @override
  Future<RewardTierBenefits> tierBenefits() async => RewardTierBenefits.fromMap(
    Map<String, dynamic>.from(
      await _rpc(
            'get_reward_tier_benefits',
          ).timeout(const Duration(seconds: 15))
          as Map,
    ),
  );
  @override
  Future<AdminRewardTierBenefits> adminTierBenefits() async =>
      AdminRewardTierBenefits.fromMap(
        Map<String, dynamic>.from(
          await _rpc(
                'admin_get_reward_tier_benefits',
              ).timeout(const Duration(seconds: 15))
              as Map,
        ),
      );
  @override
  Future<void> saveTierBenefits({
    required int silverPercent,
    required int goldPercent,
    required int expectedRevision,
  }) async {
    await _rpc('admin_save_reward_tier_benefits', {
      'p_silver_percent': silverPercent,
      'p_gold_percent': goldPercent,
      'p_expected_revision': expectedRevision,
    }).timeout(const Duration(seconds: 15));
  }

  @override
  String? get userId => client.auth.currentUser?.id;
  @override
  Stream<String?> get accountChanges =>
      client.auth.onAuthStateChange.map((_) => userId).distinct();

  Future<dynamic> _rpc(
    String name, [
    Map<String, dynamic> params = const {},
  ]) async {
    final owner = userId;
    if (owner == null) {
      throw const RewardException('Please sign in to view rewards.');
    }
    final result = await client.rpc(name, params: params);
    if (userId != owner) {
      throw const RewardException('Your account changed. Please reload.');
    }
    return result;
  }

  @override
  Future<RewardAccount> wallet() async => RewardAccount.fromMap(
    Map<String, dynamic>.from(await _rpc('payment_reward_wallet') as Map),
  );
  @override
  Future<RewardPage<RewardTransaction>> history(
    String accountId, {
    RewardTransaction? before,
    String? source,
    String? type,
    DateTime? from,
    DateTime? to,
  }) async {
    final owner = userId;
    final data =
        await _rpc('get_reward_history', {
              'p_account_id': accountId,
              'p_before_at': before?.createdAt.toUtc().toIso8601String(),
              'p_before_id': before?.rewardTransactionId,
              'p_source': source,
              'p_type': type,
              'p_from': from?.toUtc().toIso8601String(),
              'p_to': to?.toUtc().toIso8601String(),
              'p_limit': 20,
            })
            as Map;
    final rows = data['rows'] as List;
    final visible = rows
        .take(20)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    final disposalIds = {
      for (final row in visible)
        if (row['source_type'] == 'smart_bin_disposal' &&
            row['source_id'] is String)
          row['source_id'] as String,
    };
    final orderIds = {
      for (final row in visible)
        if (row['source_type'] == 'marketplace_order' &&
            row['source_id'] is String)
          row['source_id'] as String,
    };
    final (items, purchases) = await (
      _disposalItems(disposalIds),
      _marketplaceItems(orderIds),
    ).wait;
    if (owner == null || userId != owner) {
      throw const RewardException('Your account changed. Please reload.');
    }
    return RewardPage([
      for (final row in visible)
        RewardTransaction.fromMap({
          ...row,
          if (row['source_type'] == 'smart_bin_disposal')
            'disposal_item_type': items[row['source_id']],
          if (row['source_type'] == 'marketplace_order')
            'marketplace_items': purchases[row['source_id']],
        }),
    ], rows.length > 20);
  }

  Future<Map<String, String>> _disposalItems(Set<String> disposalIds) async {
    final items = <String, String>{};
    if (disposalIds.isNotEmpty) {
      try {
        // The disposal table's existing RLS protects access to these item types.
        final disposals = await client
            .from('disposal_record')
            .select('disposal_id,item_type')
            .inFilter('disposal_id', disposalIds.toList())
            .timeout(const Duration(seconds: 4));
        for (final row in disposals) {
          if (row case {
            'disposal_id': final String id,
            'item_type': final String item,
          }) {
            if (disposalIds.contains(id)) items[id] = item;
          }
        }
      } catch (_) {
        // The ledger remains readable if an item cannot be looked up.
      }
    }
    return items;
  }

  Future<Map<String, List<String>>> _marketplaceItems(
    Set<String> orderIds,
  ) async {
    if (orderIds.isEmpty) return {};
    final purchases = <String, List<String>>{};
    try {
      // Historical names come from the purchase snapshot. Older orders may
      // only have the listing name. Existing order-item RLS scopes both reads.
      final rows = await client
          .from('order_item')
          .select(
            'order_id,quantity,product_snapshot,marketplace_product(product_name)',
          )
          .inFilter('order_id', orderIds.toList())
          .order('order_item_id')
          .timeout(const Duration(seconds: 4));
      for (final row in rows) {
        final id = row['order_id'];
        if (id is! String || !orderIds.contains(id)) continue;
        final snapshotName = (row['product_snapshot'] as Map?)?['product_name'];
        final listingName =
            (row['marketplace_product'] as Map?)?['product_name'];
        final name = snapshotName is String && snapshotName.trim().isNotEmpty
            ? snapshotName.trim()
            : listingName is String && listingName.trim().isNotEmpty
            ? listingName.trim()
            : 'Marketplace item';
        final quantity = row['quantity'];
        (purchases[id] ??= []).add(
          quantity is int && quantity > 1 ? '$name × $quantity' : name,
        );
      }
    } catch (_) {
      // Reward movements remain readable even if order details are unavailable.
    }
    return purchases;
  }

  @override
  Future<RewardPage<RewardAccount>> accounts({
    String? after,
    String search = '',
    int limit = 5,
  }) async {
    if (limit < 1 || limit > 50 || search.trim().length > 200) {
      throw const RewardException('Check the customer search and try again.');
    }
    final rows =
        await _rpc('admin_search_reward_accounts', {
              'p_search': search.trim(),
              'p_after': after,
              'p_limit': limit,
            }).timeout(const Duration(seconds: 15))
            as List;
    return RewardPage(
      rows
          .take(limit)
          .map(
            (r) => RewardAccount.fromMap(Map<String, dynamic>.from(r as Map)),
          )
          .toList(),
      rows.length > limit,
    );
  }

  @override
  Future<RewardPage<RewardRule>> rules({RewardRule? before}) async => _page(
    await _rpc('admin_list_reward_rules', {
          'p_before': before?.createdAt.toUtc().toIso8601String(),
          'p_before_id': before?.ruleId,
          'p_limit': 20,
        })
        as List,
    RewardRule.fromMap,
  );
  @override
  Future<void> createRule(Map<String, dynamic> rule) async {
    await _rpc('admin_create_reward_rule', {'p_rule': rule});
  }

  @override
  Future<void> setRuleActive(String ruleId, bool active) async {
    await _rpc('admin_set_reward_rule_active', {
      'p_rule_id': ruleId,
      'p_active': active,
    });
  }

  @override
  Future<void> saveRule(
    Map<String, dynamic> rule, {
    RewardRule? existing,
  }) async {
    await _rpc('admin_save_reward_rule', {
      'p_rule': rule,
      'p_rule_id': existing?.ruleId,
      'p_expected': existing?.toMap(),
    });
  }

  @override
  Future<void> createSmartBinRule({
    required String itemType,
    required int points,
    required String requestId,
  }) async {
    await _rpc('admin_create_smart_bin_reward_rule', {
      'p_item_type': normalizeRewardItemType(itemType),
      'p_points': points,
      'p_request_id': requestId,
    });
  }

  @override
  Future<void> changeRuleState(RewardRule rule, bool active) async {
    await _rpc('admin_change_reward_rule_state', {
      'p_rule_id': rule.ruleId,
      'p_active': active,
      'p_expected': rule.toMap(),
    });
  }

  @override
  Future<void> deleteRule(RewardRule rule) async {
    await _rpc('admin_delete_reward_rule', {
      'p_rule_id': rule.ruleId,
      'p_expected': rule.toMap(),
    });
  }

  RewardPage<T> _page<T>(List rows, T Function(Map<String, dynamic>) parse) =>
      RewardPage(
        rows
            .take(20)
            .map((r) => parse(Map<String, dynamic>.from(r as Map)))
            .toList(),
        rows.length > 20,
      );
}

class RewardException implements Exception {
  const RewardException(this.message);
  final String message;
}

String rewardErrorMessage(Object error) {
  if (error is RewardException) return error.message;
  if (error is PostgrestException) {
    if (error.message.contains('Level benefits changed')) {
      return 'Level benefits changed. Refresh and try again.';
    }
    if (error.message.contains('Voucher point cost changed')) {
      return 'Your voucher point cost changed. Refresh the catalogue and confirm again.';
    }
    if (['PGRST202', 'PGRST205', '42P01', '42883'].contains(error.code)) {
      return 'Rewards are not available yet. Your existing points have not been changed.';
    }
    if (error.message.contains('Not enough reward points')) {
      return 'You do not have enough points for this voucher.';
    }
    if (error.message.contains('Voucher is unavailable')) {
      return 'This voucher is unavailable or expired. Refresh and choose another.';
    }
    if (error.code == '42501') {
      return 'Your account does not have access to these rewards.';
    }
    if (error.message.contains('overlaps')) {
      return 'Another active rule already covers this category and period.';
    }
    if (error.message.contains('Use a new rule key')) {
      return 'This rule was deleted. Use a different rule key for a new rule.';
    }
    if (error.code == '40001') {
      return 'This rule changed. Refresh the page and try again.';
    }
    if (error.message.contains('rule key already exists')) {
      return 'This rule already exists. Use Edit rule to change it.';
    }
    if (error.message.contains('This item already has a rule')) {
      return 'This item already has a rule. Edit the existing rule.';
    }
    if (error.message.contains('not supported by the Smart Bin')) {
      return 'This item is not supported by the Smart Bin yet. The rule stays inactive.';
    }
    if (error.code == '22023' && error.message.contains('Enter an item type')) {
      return 'Enter a valid item type and whole number of points.';
    }
    if (error.message.contains('Administrator required')) {
      return 'An active administrator account is required.';
    }
    if (error.message.contains('Active customer')) {
      return 'An active customer account is required.';
    }
    if (error.code == '23514' ||
        error.code == '23502' ||
        error.code == '22007') {
      return 'Check the rule values and dates, then try again.';
    }
  }
  return 'Unable to load or save rewards. Please try again.';
}
