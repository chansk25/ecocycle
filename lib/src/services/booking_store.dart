import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:latlong2/latlong.dart';

import '../models/booking_data.dart';

const pickupSlots = <String>[
  '09:00-11:00',
  '11:00-13:00',
  '14:00-16:00',
  '16:00-18:00',
];

abstract class BookingStore {
  Future<String> create({
    required String itemId,
    required String pickupAddress,
    required LatLng pickupPoint,
    required DateTime pickupDate,
    required String pickupTime,
  });
  Future<void> cancel(String bookingId);
  Future<void> reschedule({
    required String bookingId,
    required DateTime pickupDate,
    required String pickupTime,
  });
  Stream<List<BookingAppointment>> watch();
}

class SupabaseBookingStore implements BookingStore {
  const SupabaseBookingStore(this._client);

  final SupabaseClient _client;

  String get _userId =>
      _client.auth.currentUser?.id ??
      (throw const BookingException('Please log in again.'));

  @override
  Future<String> create({
    required String itemId,
    required String pickupAddress,
    required LatLng pickupPoint,
    required DateTime pickupDate,
    required String pickupTime,
  }) async {
    _userId;
    final id = await _client.rpc(
      'create_customer_booking_with_point',
      params: {
        'p_item_id': itemId,
        'p_pickup_address': pickupAddress.trim(),
        'p_pickup_lat': pickupPoint.latitude,
        'p_pickup_lng': pickupPoint.longitude,
        'p_pickup_date': _dateOnly(pickupDate),
        'p_pickup_time': pickupTime,
      },
    );
    return id as String;
  }

  @override
  Future<void> cancel(String bookingId) async {
    _userId;
    await _client.rpc(
      'change_customer_booking',
      params: {'p_booking_id': bookingId, 'p_action': 'cancel'},
    );
  }

  @override
  Future<void> reschedule({
    required String bookingId,
    required DateTime pickupDate,
    required String pickupTime,
  }) async {
    _userId;
    await _client.rpc(
      'change_customer_booking',
      params: {
        'p_booking_id': bookingId,
        'p_action': 'reschedule',
        'p_pickup_date': _dateOnly(pickupDate),
        'p_pickup_time': pickupTime,
      },
    );
  }

  @override
  Stream<List<BookingAppointment>> watch() {
    _userId;
    return _client
        .from('booking_appointment')
        .stream(primaryKey: ['booking_id'])
        .order('created_at', ascending: false)
        .asyncMap((rows) async {
          if (rows.isEmpty) return <BookingAppointment>[];
          final itemIds = rows
              .map((row) => row['item_id'] as String)
              .toSet()
              .toList();
          final items = await _client
              .from('e_waste_item')
              .select('item_id,brand,model,capacity')
              .inFilter('item_id', itemIds);
          final appraisals = await _client
              .from('price_appraisal')
              .select('item_id,estimated_price,final_price,appraised_at')
              .inFilter('item_id', itemIds)
              .order('appraised_at', ascending: false);
          final inspections = await _client
              .from('pickup_inspection')
              .select('booking_id,offer_status')
              .inFilter(
                'booking_id',
                rows.map((row) => row['booking_id'] as String).toList(),
              );
          final exceptions = await _client
              .from('pickup_exception')
              .select('booking_id,case_status,reason_code,rebooked_booking_id')
              .inFilter(
                'booking_id',
                rows.map((row) => row['booking_id'] as String).toList(),
              );
          final itemsById = {
            for (final item in items) item['item_id'] as String: item,
          };
          final latestAppraisals = <String, Map<String, dynamic>>{};
          final inspectionsByBooking = {
            for (final inspection in inspections)
              inspection['booking_id'] as String: inspection,
          };
          final exceptionsByBooking = {
            for (final exception in exceptions)
              exception['booking_id'] as String: exception,
          };
          for (final appraisal in appraisals) {
            latestAppraisals.putIfAbsent(
              appraisal['item_id'] as String,
              () => appraisal,
            );
          }
          return rows.map((row) {
            final itemId = row['item_id'] as String;
            return BookingAppointment.fromMap(
              row,
              item: itemsById[itemId],
              appraisal: latestAppraisals[itemId],
              inspection: inspectionsByBooking[row['booking_id'] as String],
              pickupException: exceptionsByBooking[row['booking_id'] as String],
            );
          }).toList();
        });
  }
}

String _dateOnly(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

class BookingException implements Exception {
  const BookingException(this.message);
  final String message;
}

String bookingErrorMessage(Object error) {
  if (error is BookingException) return error.message;
  if (error is AuthException) {
    return 'Your session expired. Please log in again.';
  }
  if (error is PostgrestException) {
    if (error.code == 'PGRST202' || error.code == 'PGRST205') {
      return 'Booking or live tracking is not set up. Run live_tracking_setup.sql in Supabase.';
    }
    if (error.code == '23505') {
      return 'This device already has a booking.';
    }
    return error.message;
  }
  return 'Unable to connect. Check your internet connection and try again.';
}
