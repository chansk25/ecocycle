import 'dart:typed_data';

import 'appraisal_data.dart';

class OnsiteInspectionSubmission {
  const OnsiteInspectionSubmission({
    required this.taskId,
    required this.answers,
    required this.report,
    required this.proposedPrice,
    required this.proofJpeg,
    required this.dataRemoval,
    this.batteryHealthPct,
  });

  final String taskId;
  final AppraisalAnswers answers;

  /// `customer_removed`, or `reset_at_facility` when the customer allowed a
  /// factory reset but did not remove their data before handover.
  final String dataRemoval;
  final int? batteryHealthPct;
  final String report;
  final double proposedPrice;
  final Uint8List proofJpeg;

  Map<String, dynamic> get conditionAnswers => {
    'unlocked': answers.unlocked,
    'screen_condition': answers.screenCondition,
    'body_condition': answers.bodyCondition,
    'battery': answers.battery,
    'biometric_ok': answers.biometricOk,
    'core_functions_ok': answers.coreFunctionsOk,
    'cameras_ok': answers.camerasOk,
    'issues': answers.issues,
    'data_removal': dataRemoval,
  };
}

class CollectionReview {
  const CollectionReview({
    required this.bookingId,
    required this.bookingStatus,
    required this.deviceName,
    required this.conditionAnswers,
    required this.inspectionReport,
    required this.proposedPrice,
    required this.proofImageUrl,
    required this.offerStatus,
    this.collectorName,
    this.estimatedPrice,
    this.batteryHealthPct,
    this.declineReason,
    this.processRating,
    this.collectorRating,
    this.ratingComment,
  });

  final String bookingId;
  final String bookingStatus;
  final String deviceName;
  final String? collectorName;
  final double? estimatedPrice;
  final Map<String, dynamic> conditionAnswers;
  final int? batteryHealthPct;
  final String inspectionReport;
  final double proposedPrice;
  final String proofImageUrl;
  final String offerStatus;
  final String? declineReason;
  final int? processRating;
  final int? collectorRating;
  final String? ratingComment;

  factory CollectionReview.fromMap(Map<String, dynamic> row) =>
      CollectionReview(
        bookingId: row['booking_id'] as String,
        bookingStatus: row['booking_status'] as String,
        deviceName: row['device_name'] as String? ?? 'Device',
        collectorName: row['collector_name'] as String?,
        estimatedPrice: (row['estimated_price'] as num?)?.toDouble(),
        conditionAnswers: Map<String, dynamic>.from(
          row['condition_answers'] as Map? ?? const {},
        ),
        batteryHealthPct: (row['battery_health_pct'] as num?)?.toInt(),
        inspectionReport: row['inspection_report'] as String? ?? '',
        proposedPrice: (row['proposed_price'] as num).toDouble(),
        proofImageUrl: row['proof_image_url'] as String? ?? '',
        offerStatus: row['offer_status'] as String,
        declineReason: row['decline_reason'] as String?,
        processRating: (row['process_rating'] as num?)?.toInt(),
        collectorRating: (row['collector_rating'] as num?)?.toInt(),
        ratingComment: row['rating_comment'] as String?,
      );
}
