// All approved offer/redemption attributes are retained; snake_case -> camelCase.
import 'reward_tier_benefits.dart';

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
      createdAt = DateTime.parse(m['created_at'] as String),
      deletedAt = m['deleted_at'] == null
          ? null
          : DateTime.parse(m['deleted_at'] as String),
      benefitQuote = m['benefit_quote'] == null
          ? null
          : RewardBenefitQuote.fromMap(
              Map<String, dynamic>.from(m['benefit_quote'] as Map),
            );
  final RewardBenefitQuote? benefitQuote;
  int get customerPointsCost => benefitQuote?.pointsCost ?? pointsCost;
  int get pointsSaved => pointsCost - customerPointsCost;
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
  final DateTime? availableTo, deletedAt;
  Map<String, dynamic> toMap() => {
    'offer_id': offerId,
    'offer_key': offerKey,
    'version': version,
    'title': title,
    'reward_kind': rewardKind,
    'points_cost': pointsCost,
    'discount_cents': discountCents,
    'minimum_spend_cents': minimumSpendCents,
    'validity_days': validityDays,
    'stock_limit': stockLimit,
    'redeemed_count': redeemedCount,
    'is_active': isActive,
    'available_from': availableFrom.toUtc().toIso8601String(),
    'available_to': availableTo?.toUtc().toIso8601String(),
    'terms': terms,
    'created_by': createdBy,
    'created_at': createdAt.toUtc().toIso8601String(),
    'deleted_at': deletedAt?.toUtc().toIso8601String(),
  };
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
  String? checkoutRestriction(int subtotalCents) {
    if (!expiresAt.isAfter(DateTime.now())) return 'Expired';
    if (!usable) return 'Voucher is $displayStatus.';
    final gap = offer.minimumSpendCents - subtotalCents;
    if (gap > 0) {
      return 'Add RM ${(gap / 100).toStringAsFixed(2)} to reach the minimum order.';
    }
    if (subtotalCents - offer.discountCents < 200) {
      return 'At least RM 2.00 must remain after the discount.';
    }
    return null;
  }

  bool get usable =>
      displayStatus == 'issued' && expiresAt.isAfter(DateTime.now());
}
