import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/pickup_tracking_data.dart';

abstract class PickupTrackingStore {
  Stream<PickupTrackingDetails?> watchDetails(String bookingId);
  Stream<PickupTrackingLocation?> watchLocation(String bookingId);
  Future<void> publish(String pickupTaskId, PositionSample position);
  Future<void> pause(String pickupTaskId);
}

class SupabasePickupTrackingStore implements PickupTrackingStore {
  const SupabasePickupTrackingStore(this._client);

  final SupabaseClient _client;

  String get _userId =>
      _client.auth.currentUser?.id ??
      (throw const PickupTrackingException('Please log in again.'));

  @override
  Stream<PickupTrackingDetails?> watchDetails(String bookingId) {
    _userId;
    return _client
        .from('booking_appointment')
        .stream(primaryKey: ['booking_id'])
        .eq('booking_id', bookingId)
        .asyncMap((rows) async {
          if (rows.isEmpty) return null;
          final result = await _client.rpc(
            'customer_tracking_details',
            params: {'p_booking_id': bookingId},
          );
          return result == null
              ? null
              : PickupTrackingDetails.fromMap(
                  Map<String, dynamic>.from(result as Map),
                );
        });
  }

  @override
  Stream<PickupTrackingLocation?> watchLocation(String bookingId) {
    _userId;
    return _client
        .from('pickup_tracking')
        .stream(primaryKey: ['pickup_task_id'])
        .eq('booking_id', bookingId)
        .map(
          (rows) =>
              rows.isEmpty ? null : PickupTrackingLocation.fromMap(rows.first),
        );
  }

  @override
  Future<void> publish(String pickupTaskId, PositionSample position) async {
    _userId;
    await _client.rpc(
      'collector_publish_pickup_location',
      params: {
        'p_pickup_task_id': pickupTaskId,
        'p_latitude': position.point.latitude,
        'p_longitude': position.point.longitude,
        'p_accuracy_m': position.accuracyMeters,
        'p_sampled_at': position.sampledAt.toUtc().toIso8601String(),
      },
    );
  }

  @override
  Future<void> pause(String pickupTaskId) async {
    _userId;
    await _client.rpc(
      'collector_pause_pickup_location',
      params: {'p_pickup_task_id': pickupTaskId},
    );
  }
}

class PickupTrackingException implements Exception {
  const PickupTrackingException(this.message);
  final String message;
}

String pickupTrackingErrorMessage(Object error) {
  if (error is PickupTrackingException) return error.message;
  if (error is AuthException) return 'Please log in again.';
  if (error is PostgrestException) {
    if (error.code == 'PGRST202' ||
        error.code == 'PGRST205' ||
        error.code == '42P01') {
      return 'Live tracking is not set up. Run live_tracking_setup.sql in Supabase.';
    }
    return error.message;
  }
  return 'Unable to update live location. Check your connection and retry.';
}
