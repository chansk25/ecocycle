/// Safe rates projection. Basic always uses the voucher's standard point cost.
class RewardTierBenefits {
  RewardTierBenefits.fromMap(Map<String, dynamic> row)
    : silverPercent = row['silver_percent'] as int,
      goldPercent = row['gold_percent'] as int,
      revision = row['revision'] as int;
  final int silverPercent, goldPercent, revision;
  int percentFor(String tier) => switch (tier) {
    'silver' => silverPercent,
    'gold' => goldPercent,
    _ => 0,
  };
  int exampleCost(String tier, {int standard = 300}) =>
      ((standard * (100 - percentFor(tier)) + 99) ~/ 100)
          .clamp(1, standard)
          .toInt();
}

/// Complete six-attribute private policy row used only by admin settings.
class AdminRewardTierBenefits extends RewardTierBenefits {
  AdminRewardTierBenefits.fromMap(super.row)
    : policyId = row['policy_id'] as bool,
      updatedAt = DateTime.parse(row['updated_at'] as String),
      updatedBy = row['updated_by'] as String?,
      super.fromMap();
  final bool policyId;
  final DateTime updatedAt;
  final String? updatedBy;
}

/// Server-calculated price projection; this is not a stored offer attribute.
class RewardBenefitQuote {
  RewardBenefitQuote.fromMap(Map<String, dynamic> row)
    : basePointsCost = row['base_points_cost'] as int,
      pointsCost = row['points_cost'] as int,
      tierLevel = row['tier_level'] as String,
      discountPercent = row['discount_percent'] as int,
      policyRevision = row['policy_revision'] as int;
  final int basePointsCost, pointsCost, discountPercent, policyRevision;
  final String tierLevel;
  String get tierLabel => tierLevel.isEmpty
      ? 'Member'
      : '${tierLevel[0].toUpperCase()}${tierLevel.substring(1)}';
}
