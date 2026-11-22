/// Complete owner/admin projection of the private pending-purchase receipt.
class MarketplacePurchasePoints {
  MarketplacePurchasePoints.fromMap(Map<String, dynamic> row)
    : orderId = row['order_id'] as String,
      ruleId = row['rule_id'] as String,
      points = row['points'] as int,
      eligibleSpendCents = row['eligible_spend_cents'] as int,
      pointsPerRm10 = row['points_per_rm10'] as int,
      createdAt = DateTime.parse(row['created_at'] as String),
      eligibleAt = DateTime.tryParse(row['eligible_at'] as String? ?? ''),
      state = row['state'] as String,
      transactionId = row['transaction_id'] as String?,
      processedAt = DateTime.tryParse(row['processed_at'] as String? ?? ''),
      holdForReturn = row['hold_for_return'] as bool? ?? false,
      demoWaitSkippedAt = DateTime.tryParse(
        row['demo_wait_skipped_at'] as String? ?? '',
      ),
      demoSkipAvailable = row['demo_skip_available'] as bool? ?? false,
      canSkipDemoWait = row['can_skip_demo_wait'] as bool? ?? false;
  final String orderId, ruleId, state;
  final int points, eligibleSpendCents, pointsPerRm10;
  final DateTime createdAt;
  final DateTime? eligibleAt, processedAt;
  final String? transactionId;
  final bool holdForReturn;

  /// Nullable private receipt attribute; the two eligibility flags are computed.
  final DateTime? demoWaitSkippedAt;
  final bool demoSkipAvailable, canSkipDemoWait;
}
