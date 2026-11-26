import 'service_flow_data.dart';
import 'package:latlong2/latlong.dart';

class PickupContactAttempt {
  const PickupContactAttempt({required this.method, required this.attemptedAt});

  final String method;
  final DateTime attemptedAt;

  factory PickupContactAttempt.fromMap(Map<String, dynamic> row) =>
      PickupContactAttempt(
        method: row['method'] as String,
        attemptedAt: DateTime.parse(row['attempted_at'] as String).toLocal(),
      );
}

class PickupExceptionCase {
  const PickupExceptionCase({
    required this.bookingId,
    required this.bookingStatus,
    required this.taskId,
    required this.reasonCode,
    required this.reportedAt,
    required this.caseStatus,
    required this.pickupAddress,
    required this.deviceName,
    required this.contactAttempts,
    this.collectorNote,
    this.customerNote,
    this.customerResponse,
    this.resolution,
    this.adminNote,
    this.resolvedAt,
    this.rebookedBookingId,
    this.pickupPoint,
    this.gpsAccuracyMeters,
    this.distanceToPickupMeters,
    this.processRating,
    this.collectorRating,
    this.ratingComment,
  });

  final String bookingId;
  final String bookingStatus;
  final String taskId;
  final String reasonCode;
  final DateTime reportedAt;
  final String caseStatus;
  final String pickupAddress;
  final String deviceName;
  final List<PickupContactAttempt> contactAttempts;
  final String? collectorNote;
  final String? customerNote;
  final String? customerResponse;
  final String? resolution;
  final String? adminNote;
  final DateTime? resolvedAt;
  final String? rebookedBookingId;
  final LatLng? pickupPoint;
  final double? gpsAccuracyMeters;
  final double? distanceToPickupMeters;
  final int? processRating;
  final int? collectorRating;
  final String? ratingComment;

  bool get awaitingCustomer => caseStatus == 'awaiting_customer';
  bool get isClosed => caseStatus == 'closed';

  factory PickupExceptionCase.fromMap(Map<String, dynamic> row) =>
      PickupExceptionCase(
        bookingId: row['booking_id'] as String,
        bookingStatus: row['booking_status'] as String,
        taskId: row['pickup_task_id'] as String,
        reasonCode: row['reason_code'] as String,
        reportedAt: DateTime.parse(row['reported_at'] as String).toLocal(),
        caseStatus: row['case_status'] as String,
        pickupAddress: row['pickup_address'] as String,
        deviceName: savedDeviceTitle(row['device_name'] as String?),
        contactAttempts: (row['contact_attempts'] as List? ?? const [])
            .map(
              (value) => PickupContactAttempt.fromMap(
                Map<String, dynamic>.from(value as Map),
              ),
            )
            .toList(),
        collectorNote: row['collector_note'] as String?,
        customerNote: row['customer_note'] as String?,
        customerResponse: row['customer_response'] as String?,
        resolution: row['resolution'] as String?,
        adminNote: row['admin_note'] as String?,
        resolvedAt: row['resolved_at'] == null
            ? null
            : DateTime.parse(row['resolved_at'] as String).toLocal(),
        rebookedBookingId: row['rebooked_booking_id'] as String?,
        pickupPoint: row['pickup_lat'] == null || row['pickup_lng'] == null
            ? null
            : LatLng(
                (row['pickup_lat'] as num).toDouble(),
                (row['pickup_lng'] as num).toDouble(),
              ),
        gpsAccuracyMeters: (row['gps_accuracy_m'] as num?)?.toDouble(),
        distanceToPickupMeters: (row['distance_to_pickup_m'] as num?)
            ?.toDouble(),
        processRating: (row['process_rating'] as num?)?.toInt(),
        collectorRating: (row['collector_rating'] as num?)?.toInt(),
        ratingComment: row['rating_comment'] as String?,
      );
}

String pickupExceptionReason(String value) => switch (value) {
  'customer_refused' => 'Customer declined before inspection',
  'no_show' => 'No one answered at the pickup address',
  'address_unreachable' => 'Pickup address could not be reached',
  'customer_cancelled' => 'Customer cancelled before inspection',
  _ => value,
};

String pickupExceptionResolution(String? value) => switch (value) {
  'customer_cancelled' => 'Cancelled by customer',
  'customer_confirmed' => 'Customer confirmed no collection',
  'admin_no_show' => 'Admin confirmed no-show',
  'admin_not_customer_fault' => 'Admin found no customer fault',
  'admin_mutual_cancellation' => 'Admin closed by mutual cancellation',
  _ => 'Under review',
};
