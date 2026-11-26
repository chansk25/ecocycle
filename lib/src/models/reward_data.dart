typedef PendingPurchase = ({
  String orderId,
  int points,
  DateTime? eligibleAt,
  bool held,
});

// Snake_case database attributes map directly to camelCase; see the dictionary.
class RewardAccount {
  RewardAccount.fromMap(Map<String, dynamic> m)
    : rewardAccountId = m['reward_account_id'] as String,
      customerId = m['customer_id'] as String,
      totalPoints = m['total_points'] as int,
      lifetimeEarnedPoints = m['lifetime_earned_points'] as int?,
      pendingPurchases = [
        for (final r in m['pending_purchases'] as List? ?? const [])
          (
            orderId: r['order_id'] as String,
            points: r['points'] as int,
            eligibleAt: DateTime.tryParse(
              r['eligible_at'] as String? ?? '',
            )?.toLocal(),
            held: r['held'] == true,
          ),
      ],
      tierLevel = m['tier_level'] as String,
      updatedAt = DateTime.parse(m['updated_at'] as String),
      displayName = m['display_name'] as String? ?? 'Customer';
  final String rewardAccountId, customerId, tierLevel, displayName;
  final int totalPoints;
  final List<PendingPurchase> pendingPurchases;

  /// Derived by the server from the full ledger; null before the RPC update.
  final int? lifetimeEarnedPoints;
  final DateTime updatedAt;
}

class RewardTransaction {
  RewardTransaction.fromMap(Map<String, dynamic> m)
    : rewardTransactionId = m['reward_transaction_id'] as String,
      rewardAccountId = m['reward_account_id'] as String,
      sourceType = m['source_type'] as String,
      sourceId = m['source_id'] as String?,
      disposalItemType = m['disposal_item_type'] as String?,
      voucherTitle = m['voucher_title'] as String?,
      _marketplaceItems = switch (m['marketplace_items']) {
        final List items => List<String>.unmodifiable(
          items.whereType<String>(),
        ),
        _ => null,
      },
      points = m['points'] as int,
      transactionType = m['transaction_type'] as String,
      createdAt = DateTime.parse(m['created_at'] as String),
      idempotencyKey = m['idempotency_key'] as String,
      ruleId = m['rule_id'] as String?,
      balanceAfter = m['balance_after'] as int,
      reversesTransactionId = m['reverses_transaction_id'] as String?,
      actorUserId = m['actor_user_id'] as String?,
      reason = m['reason'] as String?,
      calculationBreakdown = m['calculation_breakdown'] == null
          ? null
          : Map<String, dynamic>.from(m['calculation_breakdown'] as Map);
  final String rewardTransactionId,
      rewardAccountId,
      sourceType,
      transactionType,
      idempotencyKey;
  final String? sourceId, ruleId, reversesTransactionId, actorUserId, reason;
  final String? disposalItemType;
  final String? voucherTitle;
  final List<String>? _marketplaceItems;
  List<String> get marketplaceItems => _marketplaceItems ?? const <String>[];
  final int points, balanceAfter;
  String get activityLabel {
    if (reversesTransactionId != null) return 'Points reversed';
    if (transactionType == 'adjust') return 'Points adjustment';
    return rewardSourceLabel(sourceType);
  }

  final DateTime createdAt;
  // Admin-only fields are absent from customer responses, not empty evidence.
  final Map<String, dynamic>? calculationBreakdown;
}

class RewardRule {
  RewardRule.fromMap(Map<String, dynamic> m)
    : ruleId = m['rule_id'] as String,
      ruleKey = m['rule_key'] as String,
      version = m['version'] as int,
      sourceType = m['source_type'] as String,
      itemCategory = m['item_category'] as String,
      basePoints = m['base_points'] as int,
      weightPointsPerKg = (m['weight_points_per_kg'] as num).toDouble(),
      campaignBonusPoints = m['campaign_bonus_points'] as int,
      campaignStartAt = _date(m['campaign_start_at']),
      campaignEndAt = _date(m['campaign_end_at']),
      maxPoints = m['max_points'] as int,
      roundingMode = m['rounding_mode'] as String,
      effectiveFrom = DateTime.parse(m['effective_from'] as String),
      effectiveTo = _date(m['effective_to']),
      isActive = m['is_active'] as bool,
      createdAt = DateTime.parse(m['created_at'] as String),
      createdBy = m['created_by'] as String,
      deletedAt = _date(m['deleted_at']);
  final String ruleId,
      ruleKey,
      sourceType,
      itemCategory,
      roundingMode,
      createdBy;
  final int version, basePoints, campaignBonusPoints, maxPoints;
  final double weightPointsPerKg;
  final DateTime effectiveFrom, createdAt;
  final DateTime? campaignStartAt, campaignEndAt, effectiveTo;
  final DateTime? deletedAt;
  final bool isActive;

  /// Complete existing rule attributes for optimistic edit/publication checks.
  Map<String, dynamic> toMap() => {
    'rule_id': ruleId,
    'rule_key': ruleKey,
    'version': version,
    'source_type': sourceType,
    'item_category': itemCategory,
    'base_points': basePoints,
    'weight_points_per_kg': weightPointsPerKg,
    'campaign_bonus_points': campaignBonusPoints,
    'campaign_start_at': campaignStartAt?.toUtc().toIso8601String(),
    'campaign_end_at': campaignEndAt?.toUtc().toIso8601String(),
    'max_points': maxPoints,
    'rounding_mode': roundingMode,
    'effective_from': effectiveFrom.toUtc().toIso8601String(),
    'effective_to': effectiveTo?.toUtc().toIso8601String(),
    'is_active': isActive,
    'created_at': createdAt.toUtc().toIso8601String(),
    'created_by': createdBy,
    'deleted_at': deletedAt?.toUtc().toIso8601String(),
  };
  static DateTime? _date(dynamic value) =>
      value == null ? null : DateTime.parse(value as String);
}

class RewardPage<T> {
  const RewardPage(this.rows, this.hasMore);
  final List<T> rows;
  final bool hasMore;
}

String rewardSourceLabel(String source) => switch (source) {
  'smart_bin_disposal' => 'Smart Bin disposal',
  'home_collection' => 'Home Collection',
  'marketplace_order' => 'Marketplace purchase',
  'legacy_opening_balance' => 'Opening balance',
  'reward_redemption' => 'Voucher redemption',
  'admin_adjustment' => 'Adjustment',
  _ => 'Reward activity',
};
