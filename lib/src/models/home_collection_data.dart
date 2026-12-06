import 'package:latlong2/latlong.dart';

import 'service_flow_data.dart';

class CollectionJob {
  const CollectionJob({
    required this.bookingId,
    required this.customerId,
    required this.itemId,
    required this.pickupAddress,
    required this.pickupDate,
    required this.pickupTime,
    required this.bookingStatus,
    required this.createdAt,
    required this.customerName,
    required this.deviceName,
    this.customerPhone,
    this.estimatedPrice,
    this.finalPrice,
    this.pickupTaskId,
    this.collectorId,
    this.taskStatus,
    this.startedAt,
    this.completedAt,
    this.proofImageUrl,
    this.collectorName,
    this.pickupPoint,
    this.inspectionStatus,
    this.proposedPrice,
    this.inspectionReport,
    this.declineReason,
    this.processRating,
    this.collectorRating,
    this.ratingComment,
    this.exceptionStatus,
    this.exceptionReason,
    this.exceptionCollectorNote,
    this.exceptionCustomerNote,
    this.exceptionResolution,
    this.exceptionAdminNote,
    this.exceptionReportedAt,
    this.exceptionDistanceMeters,
    this.exceptionGpsAccuracyMeters,
    this.rebookedBookingId,
    this.handoverVerifiedAt,
    this.handoverMethod,
    this.deviceSerial,
    this.wipeConsentedAt,
    this.wipeCertificateRequested = false,
    this.wipeCertifiedAt,
    this.wipeStartedAt,
    this.wipeStartedBy,
    this.wipeCompletedAt,
    this.wipeNote,
    this.payout,
  });

  /// Orders jobs by appointment, soonest first.
  static int bySchedule(CollectionJob a, CollectionJob b) {
    final byDate = a.pickupDate.compareTo(b.pickupDate);
    return byDate != 0 ? byDate : a.pickupTime.compareTo(b.pickupTime);
  }

  final String bookingId;
  final String customerId;
  final String itemId;
  final String pickupAddress;
  final DateTime pickupDate;
  final String pickupTime;
  final String bookingStatus;
  final DateTime createdAt;
  final String customerName;
  final String? customerPhone;
  final String deviceName;
  final double? estimatedPrice;
  final double? finalPrice;
  final String? pickupTaskId;
  final String? collectorId;
  final String? taskStatus;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final String? proofImageUrl;
  final String? collectorName;
  final LatLng? pickupPoint;
  final String? inspectionStatus;
  final double? proposedPrice;
  final String? inspectionReport;
  final String? declineReason;
  final int? processRating;
  final int? collectorRating;

  /// What the customer wrote with the ratings. Administrators only.
  final String? ratingComment;
  final String? exceptionStatus;
  final String? exceptionReason;
  final String? exceptionCollectorNote;
  final String? exceptionCustomerNote;
  final String? exceptionResolution;
  final String? exceptionAdminNote;
  final DateTime? exceptionReportedAt;
  final double? exceptionDistanceMeters;
  final double? exceptionGpsAccuracyMeters;
  final String? rebookedBookingId;
  final DateTime? handoverVerifiedAt;
  final String? handoverMethod;
  final String? deviceSerial;
  final DateTime? wipeConsentedAt;
  final bool wipeCertificateRequested;
  final DateTime? wipeCertifiedAt;
  final DateTime? wipeStartedAt;
  final String? wipeStartedBy;
  final DateTime? wipeCompletedAt;
  final String? wipeNote;

  DataWipeConsent? get wipeConsent => wipeConsentedAt == null
      ? null
      : DataWipeConsent(
          consentedAt: wipeConsentedAt!,
          certificateRequested: wipeCertificateRequested,
          certifiedAt: wipeCertifiedAt,
          wipeStartedAt: wipeStartedAt,
          wipeStartedBy: wipeStartedBy,
          wipeCompletedAt: wipeCompletedAt,
          wipeNote: wipeNote,
        );

  bool get canStartDataWipe =>
      bookingStatus == 'completed' &&
      wipeConsentedAt != null &&
      wipeCertificateRequested &&
      wipeStartedAt == null &&
      wipeCertifiedAt == null;
  bool get canIssueWipeCertificate =>
      bookingStatus == 'completed' &&
      wipeConsentedAt != null &&
      wipeCertificateRequested &&
      wipeStartedAt != null &&
      wipeCertifiedAt == null;

  /// Collectors never receive the customer's account details.
  final BuybackPayout? payout;

  String get reference => bookingRef(bookingId);
  bool get handoverVerified => handoverVerifiedAt != null;

  /// A journey can start on the pickup date (Malaysia time, as on the
  /// server) or later, never earlier.
  bool startsLaterThan(DateTime now) {
    final malaysia = now.toUtc().add(const Duration(hours: 8));
    final today = DateTime(malaysia.year, malaysia.month, malaysia.day);
    final day = DateTime(pickupDate.year, pickupDate.month, pickupDate.day);
    return day.isAfter(today);
  }

  bool get isActive => const {
    'assigned',
    'en_route',
    'arrived',
    'awaiting_customer',
  }.contains(bookingStatus);

  factory CollectionJob.fromMap(Map<String, dynamic> row) => CollectionJob(
    bookingId: row['booking_id'] as String,
    customerId: row['customer_id'] as String,
    itemId: row['item_id'] as String,
    pickupAddress: row['pickup_address'] as String,
    pickupDate: DateTime.parse(row['pickup_date'] as String),
    pickupTime: row['pickup_time'] as String,
    bookingStatus: row['booking_status'] as String,
    createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
    customerName: row['customer_name'] as String? ?? 'Customer',
    customerPhone: row['customer_phone'] as String?,
    deviceName: savedDeviceTitle(row['device_name'] as String?),
    estimatedPrice: (row['estimated_price'] as num?)?.toDouble(),
    finalPrice: (row['final_price'] as num?)?.toDouble(),
    pickupTaskId: row['pickup_task_id'] as String?,
    collectorId: row['collector_id'] as String?,
    taskStatus: row['task_status'] as String?,
    startedAt: _optionalDate(row['started_at']),
    completedAt: _optionalDate(row['completed_at']),
    proofImageUrl: row['proof_image_url'] as String?,
    collectorName: row['collector_name'] as String?,
    inspectionStatus: row['inspection_status'] as String?,
    proposedPrice: (row['proposed_price'] as num?)?.toDouble(),
    inspectionReport: row['inspection_report'] as String?,
    declineReason: row['decline_reason'] as String?,
    processRating: (row['process_rating'] as num?)?.toInt(),
    collectorRating: (row['collector_rating'] as num?)?.toInt(),
    ratingComment: row['rating_comment'] as String?,
    exceptionStatus: row['exception_status'] as String?,
    exceptionReason: row['exception_reason'] as String?,
    exceptionCollectorNote: row['exception_collector_note'] as String?,
    exceptionCustomerNote: row['exception_customer_note'] as String?,
    exceptionResolution: row['exception_resolution'] as String?,
    exceptionAdminNote: row['exception_admin_note'] as String?,
    exceptionReportedAt: _optionalDate(row['exception_reported_at']),
    exceptionDistanceMeters: (row['exception_distance_m'] as num?)?.toDouble(),
    exceptionGpsAccuracyMeters: (row['exception_gps_accuracy_m'] as num?)
        ?.toDouble(),
    rebookedBookingId: row['rebooked_booking_id'] as String?,
    handoverVerifiedAt: _optionalDate(row['handover_verified_at']),
    handoverMethod: row['handover_method'] as String?,
    deviceSerial: row['device_serial'] as String?,
    wipeConsentedAt: _optionalDate(row['wipe_consented_at']),
    wipeCertificateRequested: row['wipe_certificate_requested'] == true,
    wipeCertifiedAt: _optionalDate(row['wipe_certified_at']),
    wipeStartedAt: _optionalDate(row['wipe_started_at']),
    wipeStartedBy: row['wipe_started_by'] as String?,
    wipeCompletedAt: _optionalDate(row['wipe_completed_at']),
    wipeNote: row['wipe_note'] as String?,
    payout: BuybackPayout.fromMap({
      'payout_method': row['payout_method'],
      'payout_status': row['payout_status'],
      'amount': row['payout_amount'],
      'account_name': row['payout_account_name'],
      'account_ref': row['payout_account_ref'],
      'bank_name': row['payout_bank_name'],
      'payout_ref': row['payout_ref'],
      'paid_at': row['payout_paid_at'],
    }),
    pickupPoint: row['pickup_lat'] == null || row['pickup_lng'] == null
        ? null
        : LatLng(
            (row['pickup_lat'] as num).toDouble(),
            (row['pickup_lng'] as num).toDouble(),
          ),
  );
}

class CollectorAccount {
  const CollectorAccount({
    required this.collectorId,
    required this.userId,
    required this.name,
    required this.availabilityStatus,
    this.vehicleNo,
    this.assignedArea,
    this.accountStatus = 'active',
    this.approvedPhoto,
    this.pendingPhoto,
    this.photoDecision,
  });

  final String collectorId;
  final String userId;
  final String name;
  final String? vehicleNo;
  final String availabilityStatus;
  final String? assignedArea;

  /// Existing profiles.status, returned with timetable data.
  final String accountStatus;
  final String? approvedPhoto;
  final String? pendingPhoto;
  final String? photoDecision;

  String get photoStatus {
    if (pendingPhoto != null) return 'Awaiting photo review';
    if (photoDecision == 'rejected') return 'New photo requested';
    return approvedPhoto == null ? 'Photo missing' : 'Approved work photo';
  }

  List<String> get missingAssignmentDetails => [
    if (accountStatus != 'active') 'account activation is incomplete',
    if (availabilityStatus != 'available') 'availability is not Available',
    if (!(vehicleNo?.trim().isNotEmpty ?? false)) 'vehicle number is missing',
    if (!(assignedArea?.trim().isNotEmpty ?? false)) 'assigned area is missing',
  ];

  bool get readyForAssignment => missingAssignmentDetails.isEmpty;

  factory CollectorAccount.fromMap(Map<String, dynamic> row) =>
      CollectorAccount(
        collectorId: row['collector_id'] as String,
        userId: row['user_id'] as String,
        name: row['name'] as String? ?? 'Collector',
        vehicleNo: row['vehicle_no'] as String?,
        availabilityStatus: row['availability_status'] as String,
        assignedArea: row['assigned_area'] as String?,
        accountStatus: row['account_status'] as String? ?? 'active',
        approvedPhoto: row['approved_path'] as String?,
        pendingPhoto: row['pending_path'] as String?,
        photoDecision: row['last_decision'] as String?,
      );
}

DateTime? _optionalDate(Object? value) =>
    value == null ? null : DateTime.parse(value as String).toLocal();

String collectionStatusLabel(String status) => switch (status) {
  'pending' => 'Awaiting confirmation',
  'confirmed' => 'Ready to assign',
  'assigned' => 'Assigned',
  'en_route' => 'On the way',
  'arrived' => 'At pickup',
  'awaiting_customer' => 'Awaiting customer',
  'exception_review' => 'Visit exception',
  'completed' => 'Completed',
  'cancelled' => 'Cancelled',
  'rejected' => 'Declined',
  _ => status,
};
