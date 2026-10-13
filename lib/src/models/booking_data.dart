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
  });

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

  bool get canChange =>
      bookingStatus == 'pending' || bookingStatus == 'confirmed';

  factory BookingAppointment.fromMap(
    Map<String, dynamic> row, {
    Map<String, dynamic>? item,
    Map<String, dynamic>? appraisal,
  }) => BookingAppointment(
    bookingId: row['booking_id'] as String,
    customerId: row['customer_id'] as String,
    itemId: row['item_id'] as String,
    pickupAddress: row['pickup_address'] as String,
    pickupDate: DateTime.parse(row['pickup_date'] as String),
    pickupTime: row['pickup_time'] as String,
    bookingStatus: row['booking_status'] as String,
    createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
    deviceName: item == null
        ? null
        : '${item['brand']} ${item['model']} ${item['capacity']}',
    estimatedPrice: (appraisal?['estimated_price'] as num?)?.toDouble(),
    finalPrice: (appraisal?['final_price'] as num?)?.toDouble(),
  );
}
