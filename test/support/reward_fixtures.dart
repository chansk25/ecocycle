import 'dart:async';
import 'package:ecocycle/src/models/marketplace_purchase_points.dart';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/models/reward_tier_benefits.dart';
import 'package:ecocycle/src/services/reward_store.dart';

Map<String, dynamic> walletRow({
  String id = 'wallet-a',
  String customer = 'customer-a',
  int points = 0,
  int? earned,
}) => {
  'reward_account_id': id,
  'customer_id': customer,
  'total_points': points,
  'lifetime_earned_points': ?earned,
  'tier_level': 'basic',
  'updated_at': '2026-11-05T00:00:00Z',
  'display_name': 'Test Customer',
};
Map<String, dynamic> transactionRow(
  int i, {
  String source = 'smart_bin_disposal',
}) => {
  'reward_transaction_id': 'transaction-$i',
  'reward_account_id': 'wallet-a',
  'source_type': source,
  'source_id': 'activity-$i',
  'points': 10,
  'transaction_type': 'earn',
  'created_at': '2026-11-05T00:00:00Z',
  'idempotency_key': 'activity:$i',
  'rule_id': 'rule-1',
  'balance_after': i * 10,
  'reverses_transaction_id': null,
};
Map<String, dynamic> ruleRow() => {
  'rule_id': 'rule-1',
  'rule_key': 'usb',
  'version': 1,
  'source_type': 'smart_bin_disposal',
  'item_category': 'usb_cable',
  'base_points': 10,
  'weight_points_per_kg': 0,
  'campaign_bonus_points': 0,
  'campaign_start_at': null,
  'campaign_end_at': null,
  'max_points': 100,
  'rounding_mode': 'floor',
  'effective_from': '2026-12-01T00:00:00Z',
  'effective_to': null,
  'is_active': false,
  'created_at': '2026-11-05T00:00:00Z',
  'created_by': 'admin-fixture',
};

class MemoryRewardStore implements RewardStore {
  MarketplacePurchasePoints? purchase;
  @override
  Future<MarketplacePurchasePoints?> purchasePoints(String orderId) async {
    if (failure != null) throw failure!;
    return purchase;
  }

  @override
  String? userId = 'user-a';
  final auth = StreamController<String?>.broadcast(sync: true);
  @override
  Stream<String?> get accountChanges => auth.stream;
  RewardAccount account = RewardAccount.fromMap(walletRow());
  List<RewardTransaction> transactions = [];
  List<RewardRule> ruleData = [];
  Object? failure;
  AdminRewardTierBenefits benefitPolicy = AdminRewardTierBenefits.fromMap({
    'policy_id': true,
    'silver_percent': 5,
    'gold_percent': 10,
    'revision': 1,
    'updated_at': '2026-11-21T00:00:00Z',
    'updated_by': null,
  });
  final benefitEdits = <(int, int, int)>[];
  @override
  Future<RewardTierBenefits> tierBenefits() async {
    if (failure != null) throw failure!;
    return benefitPolicy;
  }

  @override
  Future<AdminRewardTierBenefits> adminTierBenefits() async {
    if (failure != null) throw failure!;
    return benefitPolicy;
  }

  @override
  Future<void> saveTierBenefits({
    required int silverPercent,
    required int goldPercent,
    required int expectedRevision,
  }) async {
    if (failure != null) throw failure!;
    benefitEdits.add((silverPercent, goldPercent, expectedRevision));
    benefitPolicy = AdminRewardTierBenefits.fromMap({
      'policy_id': true,
      'silver_percent': silverPercent,
      'gold_percent': goldPercent,
      'revision': expectedRevision + 1,
      'updated_at': '2026-11-21T00:00:00Z',
      'updated_by': userId,
    });
  }

  Completer<RewardAccount>? pending;
  int loads = 0;
  String? requestedSource, requestedType, cursor;
  final createdRules = <Map<String, dynamic>>[];
  final editedRules = <(RewardRule, Map<String, dynamic>)>[];
  final deletedRules = <RewardRule>[];
  final stateChanges = <(String, bool)>[];
  void switchAccount(String? id) {
    userId = id;
    auth.add(id);
  }

  @override
  Future<RewardAccount> wallet() async {
    loads++;
    if (failure != null) throw failure!;
    if (userId == null) {
      throw const RewardException('Please sign in to view rewards.');
    }
    if (pending != null) return pending!.future;
    return account;
  }

  @override
  Future<RewardPage<RewardTransaction>> history(
    String accountId, {
    RewardTransaction? before,
    String? source,
    String? type,
    DateTime? from,
    DateTime? to,
  }) async {
    if (failure != null) throw failure!;
    requestedSource = source;
    requestedType = type;
    cursor = before?.rewardTransactionId;
    var rows = transactions
        .where(
          (t) =>
              (source == null || t.sourceType == source) &&
              (type == null || t.transactionType == type),
        )
        .toList();
    if (before != null) {
      rows = rows
          .skip(
            rows.indexWhere(
                  (t) => t.rewardTransactionId == before.rewardTransactionId,
                ) +
                1,
          )
          .toList();
    }
    return RewardPage(rows.take(20).toList(), rows.length > 20);
  }

  @override
  Future<RewardPage<RewardAccount>> accounts({
    String? after,
    String search = '',
    int limit = 5,
  }) async {
    if (failure != null) throw failure!;
    return RewardPage([account], false);
  }

  @override
  Future<RewardPage<RewardRule>> rules({RewardRule? before}) async {
    if (failure != null) throw failure!;
    return RewardPage(ruleData, false);
  }

  @override
  Future<void> createRule(Map<String, dynamic> rule) async {
    createdRules.add(rule);
  }

  @override
  Future<void> setRuleActive(String ruleId, bool active) async {
    stateChanges.add((ruleId, active));
  }

  @override
  Future<void> saveRule(
    Map<String, dynamic> rule, {
    RewardRule? existing,
  }) async {
    if (failure != null) throw failure!;
    if (existing == null) {
      createdRules.add(rule);
    } else {
      editedRules.add((existing, rule));
    }
  }

  @override
  Future<void> createSmartBinRule({
    required String itemType,
    required int points,
    required String requestId,
  }) async {
    if (failure != null) throw failure!;
    createdRules.add({
      'source_type': 'smart_bin_disposal',
      'item_category': normalizeRewardItemType(itemType),
      'base_points': points,
      '_request_id': requestId,
    });
    ruleData = [
      ...ruleData,
      RewardRule.fromMap({
        ...ruleRow(),
        'rule_id': requestId,
        'rule_key': 'smart_bin_item_$requestId',
        'item_category': normalizeRewardItemType(itemType),
        'base_points': points,
        'max_points': points > 0 ? points : 1,
        'is_active': false,
      }),
    ];
  }

  @override
  Future<void> changeRuleState(RewardRule rule, bool active) async {
    if (failure != null) throw failure!;
    stateChanges.add((rule.ruleId, active));
  }

  @override
  Future<void> deleteRule(RewardRule rule) async {
    if (failure != null) throw failure!;
    deletedRules.add(rule);
    ruleData = ruleData.where((r) => r.ruleKey != rule.ruleKey).toList();
  }

  Future<void> close() => auth.close();
}
