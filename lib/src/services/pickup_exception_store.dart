import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/pickup_exception_data.dart';
import '../models/pickup_tracking_data.dart';
import 'error_messages.dart';

abstract class PickupExceptionStore {
  Future<DateTime?> arrivalTime(String taskId);
  Future<void> logContact(String taskId, String method);
  Future<List<PickupContactAttempt>> contactAttempts(String taskId);

  /// [demo] skips the GPS, distance and waiting rules while the server's
  /// demo switch is on; [position] may then be null.
  Future<void> report({
    required String taskId,
    required String reasonCode,
    required String note,
    required PositionSample? position,
    bool demo = false,
  });
  Future<void> cancelBeforeInspection(String bookingId, String reason);
  Future<PickupExceptionCase?> customerDetails(String bookingId);
  Future<void> customerRespond(String bookingId, String action, String? note);
  Future<void> adminResolve(String bookingId, String finding, String note);
  Future<String> rebook({
    required String bookingId,
    required String address,
    required LatLng point,
    required DateTime date,
    required String slot,
  });
}

class SupabasePickupExceptionStore implements PickupExceptionStore {
  const SupabasePickupExceptionStore(this.client);

  final SupabaseClient client;

  void _requireSession() {
    if (client.auth.currentUser == null) {
      throw const PickupExceptionError('Please log in again.');
    }
  }

  @override
  Future<DateTime?> arrivalTime(String taskId) async {
    _requireSession();
    final row = await client
        .from('pickup_task')
        .select('arrived_at')
        .eq('pickup_task_id', taskId)
        .single();
    return row['arrived_at'] == null
        ? null
        : DateTime.parse(row['arrived_at'] as String).toLocal();
  }

  @override
  Future<void> logContact(String taskId, String method) async {
    _requireSession();
    await client.rpc(
      'collector_log_contact_attempt',
      params: {'p_pickup_task_id': taskId, 'p_method': method},
    );
  }

  @override
  Future<List<PickupContactAttempt>> contactAttempts(String taskId) async {
    _requireSession();
    final rows = await client
        .from('pickup_contact_attempt')
        .select('method,attempted_at')
        .eq('pickup_task_id', taskId)
        .order('attempted_at');
    return rows.map((row) => PickupContactAttempt.fromMap(row)).toList();
  }

  @override
  Future<void> report({
    required String taskId,
    required String reasonCode,
    required String note,
    required PositionSample? position,
    bool demo = false,
  }) async {
    _requireSession();
    await client.rpc(
      'collector_report_pickup_exception',
      params: {
        'p_pickup_task_id': taskId,
        'p_reason_code': reasonCode,
        'p_collector_note': note.trim(),
        'p_gps_lat': position?.point.latitude,
        'p_gps_lng': position?.point.longitude,
        'p_gps_accuracy_m': position?.accuracyMeters,
        'p_gps_sampled_at': position?.sampledAt.toUtc().toIso8601String(),
        'p_demo': demo,
      },
    );
  }

  @override
  Future<void> cancelBeforeInspection(String bookingId, String reason) async {
    _requireSession();
    await client.rpc(
      'customer_cancel_before_inspection',
      params: {'p_booking_id': bookingId, 'p_reason': reason.trim()},
    );
  }

  @override
  Future<PickupExceptionCase?> customerDetails(String bookingId) async {
    _requireSession();
    final result = await client.rpc(
      'customer_pickup_exception_details',
      params: {'p_booking_id': bookingId},
    );
    return result == null
        ? null
        : PickupExceptionCase.fromMap(Map<String, dynamic>.from(result as Map));
  }

  @override
  Future<void> customerRespond(
    String bookingId,
    String action,
    String? note,
  ) async {
    _requireSession();
    await client.rpc(
      'customer_respond_pickup_exception',
      params: {
        'p_booking_id': bookingId,
        'p_action': action,
        'p_note': note?.trim(),
      },
    );
  }

  @override
  Future<void> adminResolve(
    String bookingId,
    String finding,
    String note,
  ) async {
    _requireSession();
    await client.rpc(
      'admin_resolve_pickup_exception',
      params: {
        'p_booking_id': bookingId,
        'p_finding': finding,
        'p_admin_note': note.trim(),
      },
    );
  }

  @override
  Future<String> rebook({
    required String bookingId,
    required String address,
    required LatLng point,
    required DateTime date,
    required String slot,
  }) async {
    _requireSession();
    final result = await client.rpc(
      'customer_rebook_pickup_exception',
      params: {
        'p_booking_id': bookingId,
        'p_pickup_address': address.trim(),
        'p_pickup_lat': point.latitude,
        'p_pickup_lng': point.longitude,
        'p_pickup_date':
            '${date.year.toString().padLeft(4, '0')}-'
            '${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}',
        'p_pickup_time': slot,
      },
    );
    return result as String;
  }
}

class PickupExceptionError implements Exception {
  const PickupExceptionError(this.message);
  final String message;
}

String pickupExceptionErrorMessage(Object error) {
  if (error is PickupExceptionError) return error.message;
  if (error is AuthException) {
    return 'Your session expired. Please log in again.';
  }
  if (error is PostgrestException) {
    if (error.code == 'PGRST202' || error.code == 'PGRST205') {
      return setupMessage('Visit reports', 'pickup_exception_setup.sql');
    }
    return error.message;
  }
  return 'Unable to connect. Check your internet connection and try again.';
}
