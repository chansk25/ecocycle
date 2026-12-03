import 'service_flow_data.dart';
import 'dart:typed_data';

import 'appraisal_data.dart';
import 'buyback_payment.dart';
import 'inspection_pricing_data.dart';

class OnsiteInspectionSubmission {
  const OnsiteInspectionSubmission({
    required this.taskId,
    required this.answers,
    required this.report,
    required this.proposedPrice,
    required this.proofJpeg,
    this.supportingPhotos = const [],
    required this.dataRemoval,
    this.batteryHealthPct,
    this.previewToken,
    this.priceAdjustmentReason,
    this.imageCheck,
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
  final List<Uint8List> supportingPhotos;
  final String? previewToken;
  final String? priceAdjustmentReason;
  final InspectionPhotoCheck? imageCheck;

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
    this.evidencePhotos = const [],
    this.pickupTaskId,
    required this.offerStatus,
    this.collectorName,
    this.estimatedPrice,
    this.batteryHealthPct,
    this.declineReason,
    this.processRating,
    this.collectorRating,
    this.ratingComment,
    this.itemId,
    this.recommendedPrice,
    this.pricingSnapshot = const {},
    this.calculationBreakdown = const {},
    this.originalAnswers = const {},
    this.priceAdjustmentReason,
    this.imageCheck,
    this.priceReviewStatus = 'not_required',
    this.quoteVersion = 1,
    this.priceReviewNote,
    this.payoutMethod,
    this.payoutStatus,
    this.cashReceived = false,
    this.payoutReceipt = const {},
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
  final String? pickupTaskId;
  final List<Map<String, dynamic>> evidencePhotos;
  final String offerStatus;
  final String? declineReason;
  final int? processRating;
  final int? collectorRating;
  final String? ratingComment;
  final String? itemId;
  final double? recommendedPrice;
  final Map<String, dynamic> pricingSnapshot;
  final Map<String, dynamic> calculationBreakdown;
  final Map<String, dynamic> originalAnswers;
  final String? priceAdjustmentReason;
  final Map<String, dynamic>? imageCheck;
  final String priceReviewStatus;
  final int quoteVersion;
  final String? priceReviewNote;
  final String? payoutMethod, payoutStatus;
  final bool cashReceived;
  final Map<String, dynamic> payoutReceipt;
  BuybackPayment get payment => BuybackPayment({
    ...payoutReceipt,
    'booking_id': bookingId,
    'status': payoutStatus,
    'method': payoutMethod,
    'amount': proposedPrice,
    'cash_received': cashReceived,
  });
  bool get awaitingCashReceipt =>
      offerStatus == 'accepted' &&
      payoutMethod == 'cash' &&
      !cashReceived &&
      !payment.automaticallyConfirmed;
  bool get awaitingPriceApproval =>
      offerStatus == 'pending_admin' || offerStatus == 'revision_required';

  factory CollectionReview.fromMap(Map<String, dynamic> row) =>
      CollectionReview(
        bookingId: row['booking_id'] as String,
        bookingStatus: row['booking_status'] as String,
        deviceName: savedDeviceTitle(row['device_name'] as String?),
        collectorName: row['collector_name'] as String?,
        estimatedPrice: (row['estimated_price'] as num?)?.toDouble(),
        conditionAnswers: Map<String, dynamic>.from(
          row['condition_answers'] as Map? ?? const {},
        ),
        batteryHealthPct: (row['battery_health_pct'] as num?)?.toInt(),
        inspectionReport: row['inspection_report'] as String? ?? '',
        proposedPrice: (row['proposed_price'] as num).toDouble(),
        pickupTaskId: row['pickup_task_id'] as String?,
        evidencePhotos: (row['evidence_photos'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        proofImageUrl: row['proof_image_url'] as String? ?? '',
        offerStatus: row['offer_status'] as String,
        payoutMethod: row['payout_method'] as String?,
        payoutStatus: row['payout_status'] as String?,
        cashReceived: row['cash_received'] == true,
        payoutReceipt: Map<String, dynamic>.from(
          row['payout_receipt'] as Map? ?? const {},
        ),
        priceReviewStatus:
            row['price_review_status'] as String? ?? 'not_required',
        quoteVersion: (row['quote_version'] as num?)?.toInt() ?? 1,
        priceReviewNote: row['price_review_note'] as String?,
        declineReason: row['decline_reason'] as String?,
        processRating: (row['process_rating'] as num?)?.toInt(),
        collectorRating: (row['collector_rating'] as num?)?.toInt(),
        ratingComment: row['rating_comment'] as String?,
        itemId: row['item_id'] as String?,
        recommendedPrice: (row['recommended_price'] as num?)?.toDouble(),
        pricingSnapshot: Map<String, dynamic>.from(
          row['pricing_snapshot'] as Map? ?? {},
        ),
        calculationBreakdown: Map<String, dynamic>.from(
          row['calculation_breakdown'] as Map? ?? {},
        ),
        originalAnswers: Map<String, dynamic>.from(
          row['original_answers'] as Map? ?? {},
        ),
        priceAdjustmentReason: row['price_adjustment_reason'] as String?,
        imageCheck: row['image_check'] is Map
            ? Map<String, dynamic>.from(row['image_check'] as Map)
            : null,
      );
}
