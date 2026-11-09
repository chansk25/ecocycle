// Snake_case database attributes map directly to camelCase; see the dictionary.
class RewardAccount {
  RewardAccount.fromMap(Map<String, dynamic> m)
    : rewardAccountId = m['reward_account_id'] as String,
      customerId = m['customer_id'] as String,
      totalPoints = m['total_points'] as int,
      lifetimeEarnedPoints = m['lifetime_earned_points'] as int?,
      tierLevel = m['tier_level'] as String,
      updatedAt = DateTime.parse(m['updated_at'] as String),
      displayName = m['display_name'] as String? ?? 'Customer';
  final String rewardAccountId, customerId, tierLevel, displayName;
  final int totalPoints;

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
  final int points, balanceAfter;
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
      createdBy = m['created_by'] as String;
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
  final bool isActive;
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
  'marketplace_order' => 'Marketplace',
  'legacy_opening_balance' => 'Opening balance',
  'reward_redemption' => 'Redemption',
  'admin_adjustment' => 'Adjustment',
  _ => 'Reward activity',
};
