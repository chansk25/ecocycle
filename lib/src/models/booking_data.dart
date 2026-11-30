import 'package:latlong2/latlong.dart';

import 'service_flow_data.dart';

class BookingAppointment {
  const BookingAppointment({
    required this.bookingId,
    required this.customerId,
    required this.itemId,
    required this.pickupAddress,
    required this.pickupDate,
    required this.pickupTime,
    required this.bookingStatus,
    required this.createdAt,
    this.deviceName,
    this.estimatedPrice,
    this.finalPrice,
    this.pickupPoint,
    this.inspectionStatus,
    this.hasFeedback = false,
    this.exceptionStatus,
    this.exceptionReason,
    this.rebookedBookingId,
    this.payout,
    this.wipeConsent,
    this.handover,
    this.collectorName,
    this.collectorVehicle,
    this.collectorPhoto,
    this.serviceAreaId,
  });

  final String? serviceAreaId;
  final String bookingId;
  final String customerId;
  final String itemId;
  final String pickupAddress;
  final DateTime pickupDate;
  final String pickupTime;
  final String bookingStatus;
  final DateTime createdAt;
  final String? deviceName;
  final double? estimatedPrice;
  final double? finalPrice;
  final LatLng? pickupPoint;
  final String? inspectionStatus;
  final bool hasFeedback;

  String get inspectionReviewLabel {
    if (hasFeedback) return 'View inspection & rating';
    final completed =
        bookingStatus == 'completed' && inspectionStatus == 'accepted';
    final cashOutstanding =
        payout?.method == PayoutMethod.cash &&
        (payout?.paid != true || payout?.acknowledged != true);
    if ((completed && !cashOutstanding) ||
        (bookingStatus == 'cancelled' && inspectionStatus == 'declined')) {
      return 'View inspection and rate';
    }
    return 'View inspection';
  }

  final String? exceptionStatus;
  final String? exceptionReason;
  final String? rebookedBookingId;
  final BuybackPayout? payout;
  final DataWipeConsent? wipeConsent;
  final HandoverStatus? handover;
  final String? collectorName;
  final String? collectorVehicle;
  final String? collectorPhoto;

  String get reference => bookingRef(bookingId);

  /// The customer shows this code to the collector at the door.
  bool get showsHandoverCode =>
      const {'en_route', 'arrived'}.contains(bookingStatus) &&
      handover?.code != null;

  bool get canChange =>
      bookingStatus == 'pending' || bookingStatus == 'confirmed';
  bool get canCancelBeforeInspection =>
      bookingStatus == 'assigned' &&
      inspectionStatus == null &&
      exceptionStatus == null;

  factory BookingAppointment.fromMap(
    Map<String, dynamic> row, {
    Map<String, dynamic>? item,
    Map<String, dynamic>? appraisal,
    Map<String, dynamic>? inspection,
    bool hasFeedback = false,
    Map<String, dynamic>? pickupException,
    Map<String, dynamic>? payout,
    Map<String, dynamic>? wipeConsent,
    Map<String, dynamic>? collector,
    HandoverStatus? handover,
  }) => BookingAppointment(
    bookingId: row['booking_id'] as String,
    serviceAreaId: row['service_area_id'] as String?,
    customerId: row['customer_id'] as String,
    itemId: row['item_id'] as String,
    pickupAddress: row['pickup_address'] as String,
    pickupDate: DateTime.parse(row['pickup_date'] as String),
    pickupTime: row['pickup_time'] as String,
    bookingStatus: row['booking_status'] as String,
    createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
    deviceName: item == null
        ? null
        : deviceDisplayName(
            item['brand'] as String?,
            item['model'] as String?,
            item['capacity'] as String?,
          ),
    estimatedPrice: (appraisal?['estimated_price'] as num?)?.toDouble(),
    finalPrice: (appraisal?['final_price'] as num?)?.toDouble(),
    hasFeedback: hasFeedback,
    inspectionStatus: inspection?['offer_status'] as String?,
    exceptionStatus: pickupException?['case_status'] as String?,
    exceptionReason: pickupException?['reason_code'] as String?,
    rebookedBookingId: pickupException?['rebooked_booking_id'] as String?,
    payout: BuybackPayout.fromMap(payout),
    wipeConsent: DataWipeConsent.fromMap(wipeConsent),
    handover: handover,
    collectorName: collector?['collector_name'] as String?,
    collectorVehicle: collector?['vehicle_no'] as String?,
    collectorPhoto: collector?['approved_path'] as String?,
    pickupPoint: row['pickup_lat'] == null || row['pickup_lng'] == null
        ? null
        : LatLng(
            (row['pickup_lat'] as num).toDouble(),
            (row['pickup_lng'] as num).toDouble(),
          ),
  );
}
