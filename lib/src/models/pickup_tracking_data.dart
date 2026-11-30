import 'package:latlong2/latlong.dart';

class PickupTrackingDetails {
  const PickupTrackingDetails({
    required this.bookingId,
    required this.bookingStatus,
    required this.pickupAddress,
    required this.pickupDate,
    required this.pickupTime,
    this.pickupPoint,
    this.pickupTaskId,
    this.collectorName,
    this.approvedPhoto,
    this.vehicleNo,
  });

  final String bookingId;
  final String bookingStatus;
  final String pickupAddress;
  final DateTime pickupDate;
  final String pickupTime;
  final LatLng? pickupPoint;
  final String? pickupTaskId;
  final String? collectorName;
  final String? approvedPhoto;
  final String? vehicleNo;

  bool get isInProgress =>
      bookingStatus == 'en_route' || bookingStatus == 'arrived';

  factory PickupTrackingDetails.fromMap(Map<String, dynamic> row) {
    final latitude = (row['pickup_lat'] as num?)?.toDouble();
    final longitude = (row['pickup_lng'] as num?)?.toDouble();
    return PickupTrackingDetails(
      bookingId: row['booking_id'] as String,
      bookingStatus: row['booking_status'] as String,
      pickupAddress: row['pickup_address'] as String,
      pickupDate: DateTime.parse(row['pickup_date'] as String),
      pickupTime: row['pickup_time'] as String,
      pickupPoint: latitude == null || longitude == null
          ? null
          : LatLng(latitude, longitude),
      pickupTaskId: row['pickup_task_id'] as String?,
      collectorName: row['collector_name'] as String?,
      approvedPhoto: row['approved_path'] as String?,
      vehicleNo: row['vehicle_no'] as String?,
    );
  }
}

class PickupTrackingLocation {
  const PickupTrackingLocation({
    required this.bookingId,
    required this.pickupTaskId,
    required this.sharingActive,
    required this.updatedAt,
    this.point,
    this.accuracyMeters,
    this.sampledAt,
  });

  final String bookingId;
  final String pickupTaskId;
  final bool sharingActive;
  final DateTime updatedAt;
  final LatLng? point;
  final double? accuracyMeters;
  final DateTime? sampledAt;

  bool canShowPointAt(DateTime now) {
    final age = now.difference(updatedAt);
    return sharingActive &&
        point != null &&
        age.inSeconds >= -5 &&
        age < const Duration(minutes: 2);
  }

  bool isFreshAt(DateTime now) =>
      canShowPointAt(now) &&
      now.difference(updatedAt) < const Duration(seconds: 40);

  factory PickupTrackingLocation.fromMap(Map<String, dynamic> row) {
    final latitude = (row['latitude'] as num?)?.toDouble();
    final longitude = (row['longitude'] as num?)?.toDouble();
    return PickupTrackingLocation(
      bookingId: row['booking_id'] as String,
      pickupTaskId: row['pickup_task_id'] as String,
      sharingActive: row['sharing_active'] as bool,
      updatedAt: DateTime.parse(row['updated_at'] as String).toLocal(),
      point: latitude == null || longitude == null
          ? null
          : LatLng(latitude, longitude),
      accuracyMeters: (row['accuracy_m'] as num?)?.toDouble(),
      sampledAt: row['sampled_at'] == null
          ? null
          : DateTime.parse(row['sampled_at'] as String).toLocal(),
    );
  }
}

class PositionSample {
  const PositionSample({
    required this.point,
    required this.accuracyMeters,
    required this.sampledAt,
  });

  final LatLng point;
  final double accuracyMeters;
  final DateTime sampledAt;
}
