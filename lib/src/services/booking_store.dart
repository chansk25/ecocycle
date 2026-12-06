import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:latlong2/latlong.dart';

import '../models/booking_data.dart';
import '../models/service_flow_data.dart';
import 'error_messages.dart';

const pickupSlots = <String>[
  '09:00-11:00',
  '11:00-13:00',
  '14:00-16:00',
  '16:00-18:00',
];

abstract class BookingStore {
  /// Books a pickup. The server also checks the data-wipe consent, the
  /// payout details, the 7-day quote validity and slot capacity.
  Future<String> create({
    required String itemId,
    required String pickupAddress,
    required LatLng pickupPoint,
    required DateTime pickupDate,
    required String pickupTime,
    required bool dataRemovalConfirmed,
    required bool factoryResetAllowed,
    required bool wipeCertificateRequested,
    required PayoutDetails payout,
  });
  Future<void> cancel(String bookingId);
  Future<void> reschedule({
    required String bookingId,
    required DateTime pickupDate,
    required String pickupTime,
  });
  Stream<List<BookingAppointment>> watch({String? bookingId});

  /// Free places in each pickup slot on [date].
  Future<List<SlotAvailability>> slotAvailability(
    DateTime date, {
    LatLng? pickupPoint,
  });

  /// Replaces the handover code, e.g. after the collector typed it wrong.
  Future<void> refreshHandoverCode(String bookingId);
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
    required bool dataRemovalConfirmed,
    required bool factoryResetAllowed,
    required bool wipeCertificateRequested,
    required PayoutDetails payout,
  }) async {
    _userId;
    final id = await _client.rpc(
      'create_customer_pickup_booking',
      params: {
        'p_item_id': itemId,
        'p_pickup_address': pickupAddress.trim(),
        'p_pickup_date': _dateOnly(pickupDate),
        'p_pickup_time': pickupTime,
        'p_pickup_lat': pickupPoint.latitude,
        'p_pickup_lng': pickupPoint.longitude,
        'p_data_removal_confirmed': dataRemovalConfirmed,
        'p_factory_reset_allowed': factoryResetAllowed,
        'p_wipe_certificate_requested': wipeCertificateRequested,
        'p_payout_method': payout.method.dbValue,
        'p_payout_account_name': payout.accountName?.trim(),
        'p_payout_account_ref': payout.accountRef?.trim(),
        'p_payout_bank_name': payout.bankName,
      },
    );
    return id as String;
  }

  @override
  Future<List<SlotAvailability>> slotAvailability(
    DateTime date, {
    LatLng? pickupPoint,
  }) async {
    _userId;
    final rows =
        await _client.rpc(
              'pickup_slot_availability_at',
              params: {
                'p_date': _dateOnly(date),
                'p_lat': pickupPoint?.latitude,
                'p_lng': pickupPoint?.longitude,
              },
            )
            as List<dynamic>? ??
        const [];
    return rows
        .map(
          (row) =>
              SlotAvailability.fromMap(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
  }

  @override
  Future<void> refreshHandoverCode(String bookingId) async {
    _userId;
    await _client.rpc(
      'customer_refresh_handover_code',
      params: {'p_booking_id': bookingId},
    );
  }

  /// Rows from a table or function added by service_flow_setup.sql. Until
  /// that file runs, bookings still load without these details.
  Future<List<Map<String, dynamic>>> _optional(
    Future<List<dynamic>> Function() load,
  ) async {
    try {
      return (await load())
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
    } catch (error) {
      if (isMissingDatabaseSetup(error)) return const [];
      rethrow;
    }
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

  /// The stream appends a new booking twice when its realtime INSERT arrives
  /// after the first read already returned it, and later updates then reach
  /// only one copy. The repeated bookings are read again so one current row
  /// is shown.
  Future<List<Map<String, dynamic>>> _oneRowPerBooking(
    List<Map<String, dynamic>> rows,
  ) async {
    final repeated = repeatedBookingIds(rows);
    if (repeated.isEmpty) return rows;
    final current = await _client
        .from('booking_appointment')
        .select()
        .inFilter('booking_id', repeated.toList());
    return oneRowPerBooking(rows, {
      for (final row in current) row['booking_id'] as String: row,
    });
  }

  @override
  Stream<List<BookingAppointment>> watch({String? bookingId}) {
    _userId;
    final stream = _client
        .from('booking_appointment')
        .stream(primaryKey: ['booking_id']);
    return (bookingId == null ? stream : stream.eq('booking_id', bookingId))
        .order('created_at', ascending: false)
        .asyncMap((streamed) async {
          if (streamed.isEmpty) return <BookingAppointment>[];
          final rows = await _oneRowPerBooking(streamed);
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
          final bookingIds = rows
              .map((row) => row['booking_id'] as String)
              .toList();
          final feedback = await _client
              .from('collection_feedback')
              .select('booking_id')
              .inFilter('booking_id', bookingIds);
          final rated = {for (final row in feedback) row['booking_id']};
          final exceptions = await _client
              .from('pickup_exception')
              .select('booking_id,case_status,reason_code,rebooked_booking_id')
              .inFilter('booking_id', bookingIds);
          final payouts = await _optional(
            () => _client
                .from('buyback_payout')
                .select(
                  'booking_id,payout_method,payout_status,amount,'
                  'account_name,account_ref,bank_name,payout_ref,paid_at,received_at,auto_received_at,issue_status',
                )
                .inFilter('booking_id', bookingIds),
          );
          final consents = await _optional(
            () => _client
                .from('data_wipe_consent')
                .select(
                  'booking_id,certificate_requested,consented_at,certified_at,'
                  'certified_by,wipe_started_at,wipe_started_by,wipe_completed_at,wipe_note',
                )
                .inFilter('booking_id', bookingIds),
          );
          final handovers =
              rows.any(
                (row) => const {
                  'en_route',
                  'arrived',
                  'awaiting_customer',
                  'completed',
                }.contains(row['booking_status']),
              )
              ? await _optional(
                  () async =>
                      await _client.rpc('customer_handover_codes')
                          as List<dynamic>,
                )
              : const <Map<String, dynamic>>[];
          final itemsById = {
            for (final item in items) item['item_id'] as String: item,
          };
          final activeIds = [
            for (final row in rows)
              if (const {
                'assigned',
                'en_route',
                'arrived',
                'awaiting_customer',
              }.contains(row['booking_status']))
                row['booking_id'] as String,
          ];
          final collectors = activeIds.isEmpty
              ? const <Map<String, dynamic>>[]
              : await _optional(
                  () async =>
                      await _client.rpc(
                            'customer_pickup_collectors',
                            params: {'p_bookings': activeIds},
                          )
                          as List<dynamic>,
                );
          final byBooking = {
            for (final row in collectors) row['booking_id']: row,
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
          final payoutsByBooking = {
            for (final payout in payouts)
              payout['booking_id'] as String: payout,
          };
          final consentsByBooking = {
            for (final consent in consents)
              consent['booking_id'] as String: consent,
          };
          final handoversByBooking = {
            for (final handover in handovers)
              handover['booking_id'] as String: HandoverStatus.fromMap(
                handover,
              ),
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
              hasFeedback: rated.contains(row['booking_id']),
              inspection: inspectionsByBooking[row['booking_id'] as String],
              pickupException: exceptionsByBooking[row['booking_id'] as String],
              payout: payoutsByBooking[row['booking_id'] as String],
              wipeConsent: consentsByBooking[row['booking_id'] as String],
              handover: handoversByBooking[row['booking_id'] as String],
              collector: byBooking[row['booking_id']],
            );
          }).toList();
        });
  }
}

/// Booking ids that [rows] holds more than once.
Set<String> repeatedBookingIds(List<Map<String, dynamic>> rows) {
  final seen = <String>{};
  return {
    for (final row in rows)
      if (!seen.add(row['booking_id'] as String)) row['booking_id'] as String,
  };
}

/// Keeps the first row of each booking, replaced by its [current] row when
/// one was read.
List<Map<String, dynamic>> oneRowPerBooking(
  List<Map<String, dynamic>> rows,
  Map<String, Map<String, dynamic>> current,
) {
  final seen = <String>{};
  return [
    for (final row in rows)
      if (seen.add(row['booking_id'] as String))
        current[row['booking_id']] ?? row,
  ];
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
      return setupMessage('Booking', 'service_flow_setup.sql');
    }
    if (error.code == '23505') {
      return 'This device already has a booking.';
    }
    return error.message;
  }
  return 'Unable to connect. Check your internet connection and try again.';
}
