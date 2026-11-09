// All approved offer/redemption attributes are retained; snake_case -> camelCase.
class RewardOffer {
  RewardOffer.fromMap(Map<String, dynamic> m)
    : offerId = m['offer_id'] as String,
      offerKey = m['offer_key'] as String,
      version = m['version'] as int,
      title = m['title'] as String,
      rewardKind = m['reward_kind'] as String,
      pointsCost = m['points_cost'] as int,
      discountCents = m['discount_cents'] as int,
      minimumSpendCents = m['minimum_spend_cents'] as int,
      validityDays = m['validity_days'] as int,
      stockLimit = m['stock_limit'] as int?,
      redeemedCount = m['redeemed_count'] as int,
      isActive = m['is_active'] as bool,
      availableFrom = DateTime.parse(m['available_from'] as String),
      availableTo = m['available_to'] == null
          ? null
          : DateTime.parse(m['available_to'] as String),
      terms = m['terms'] as String,
      createdBy = m['created_by'] as String,
      createdAt = DateTime.parse(m['created_at'] as String);
  final String offerId, offerKey, title, rewardKind, terms, createdBy;
  final int version,
      pointsCost,
      discountCents,
      minimumSpendCents,
      validityDays,
      redeemedCount;
  final int? stockLimit;
  final bool isActive;
  final DateTime availableFrom, createdAt;
  final DateTime? availableTo;
  bool get inStock => stockLimit == null || redeemedCount < stockLimit!;
}

class RewardVoucher {
  RewardVoucher.fromMap(Map<String, dynamic> m)
    : redemptionId = m['redemption_id'] as String,
      rewardAccountId = m['reward_account_id'] as String,
      offerId = m['offer_id'] as String,
      rewardTransactionId = m['reward_transaction_id'] as String,
      idempotencyKey = m['idempotency_key'] as String,
      redemptionStatus = m['redemption_status'] as String,
      issuedAt = DateTime.parse(m['issued_at'] as String),
      expiresAt = DateTime.parse(m['expires_at'] as String),
      usedAt = m['used_at'] == null
          ? null
          : DateTime.parse(m['used_at'] as String),
      displayStatus = m['display_status'] as String,
      offer = RewardOffer.fromMap(Map<String, dynamic>.from(m['offer'] as Map));
  final String redemptionId,
      rewardAccountId,
      offerId,
      rewardTransactionId,
      idempotencyKey,
      redemptionStatus,
      displayStatus;
  final DateTime issuedAt, expiresAt;
  final DateTime? usedAt;
  final RewardOffer offer;
  bool get usable =>
      displayStatus == 'issued' && expiresAt.isAfter(DateTime.now());
}
