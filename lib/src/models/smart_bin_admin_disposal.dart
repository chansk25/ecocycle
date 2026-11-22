import 'dart:typed_data';

import 'smart_bin_disposal_data.dart';

/// Administrator read projection. Extra values are joins/ledger totals, not
/// attributes stored on disposal_record; the complete disposal model is retained.
class SmartBinAdminDisposal extends SmartBinDisposal {
  SmartBinAdminDisposal.fromMap(super.row)
    : hasMouseReview = row['mouse_review'] == true,
      customerName = row['customer_name'] as String?,
      locationName = row['location_name'] as String?,
      awardedPoints = (row['awarded_points'] as num).toInt(),
      reversedPoints = (row['reversed_points'] as num).toInt(),
      super.fromMap();

  final String? customerName, locationName;
  final bool hasMouseReview;
  final int awardedPoints, reversedPoints;
  int get netPoints => awardedPoints - reversedPoints;
  String get pointsLabel => awardedPoints == 0
      ? 'No points awarded'
      : reversedPoints == 0
      ? '$awardedPoints points awarded'
      : '$netPoints points ($reversedPoints reversed)';
}

class MouseReviewDetail {
  MouseReviewDetail.fromMap(Map<String, dynamic> row)
    : disposalId = row['disposal_id'] as String,
      status = row['disposal_status'] as String,
      points = (row['points'] as num).toInt(),
      pendingReason = row['pending_reason'] as String?,
      afterOutcome = row['after_outcome'] as String?,
      creditedBasis = row['credited_basis'] as String?,
      reviewNote = row['review_note'] as String?,
      reviewedAt = DateTime.tryParse(row['reviewed_at'] as String? ?? ''),
      before = DisposalStationState.decodePhoto(row['before_photo_base64']),
      after = DisposalStationState.decodePhoto(row['after_photo_base64']),
      recheck = DisposalStationState.decodePhoto(row['recheck_photo_base64']);

  final String disposalId, status;
  final int points;
  final String? pendingReason, afterOutcome, creditedBasis, reviewNote;
  final DateTime? reviewedAt;
  final Uint8List? before, after, recheck;
}
