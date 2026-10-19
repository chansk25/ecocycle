import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/home_collection_data.dart';
import '../models/pickup_tracking_data.dart';
import 'error_messages.dart';

enum CollectionRole { admin, collector }

abstract class HomeCollectionStore {
  Stream<List<CollectionJob>> watchJobs();
  Future<List<CollectionJob>> loadJobs();
  Future<List<CollectorAccount>> loadCollectors();
  Future<CollectorAccount?> loadMyCollectorProfile();
  Future<void> updateCollectorProfile({
    required String vehicleNo,
    required String assignedArea,
    required bool available,
  });
  Future<void> decideBooking(String bookingId, String action);
  Future<void> assignPickup(String bookingId, String collectorId);
  Future<void> advancePickup(
    String taskId,
    String nextStatus, {
    Uint8List? proof,
  });

  /// Marks arrival. The server checks [position] against the booked pin
  /// unless [demo] is set and the server's demo switch is on.
  Future<void> markArrival(
    String taskId, {
    PositionSample? position,
    bool demo = false,
  });
  Future<void> finalizePrice(String bookingId, double price, String note);
  Future<String> signedProofUrl(String path);
}

class SupabaseHomeCollectionStore implements HomeCollectionStore {
  const SupabaseHomeCollectionStore(this._client, this.role);

  final SupabaseClient _client;
  final CollectionRole role;

  String get _userId =>
      _client.auth.currentUser?.id ??
      (throw const CollectionException('Please log in again.'));

  @override
  Stream<List<CollectionJob>> watchJobs() {
    _userId;
    return _client
        .from(
          role == CollectionRole.admin ? 'booking_appointment' : 'pickup_task',
        )
        .stream(
          primaryKey: [
            role == CollectionRole.admin ? 'booking_id' : 'pickup_task_id',
          ],
        )
        .asyncMap((_) => loadJobs());
  }

  @override
  Future<List<CollectionJob>> loadJobs() async {
    _userId;
    final result = await _client.rpc('home_collection_jobs') as List<dynamic>;
    if (result.isEmpty) return const [];
    final exceptionRows = await _client
        .from('pickup_exception')
        .select(
          'booking_id,reason_code,case_status,collector_note,customer_note,'
          'resolution,admin_note,reported_at,distance_to_pickup_m,'
          'gps_accuracy_m,rebooked_booking_id',
        )
        .inFilter(
          'booking_id',
          result.map((row) => (row as Map)['booking_id'] as String).toList(),
        );
    final byBooking = {
      for (final row in exceptionRows) row['booking_id'] as String: row,
    };
    return result.map((row) {
      final map = Map<String, dynamic>.from(row as Map);
      final exception = byBooking[map['booking_id'] as String];
      if (exception != null) {
        map.addAll({
          'exception_status': exception['case_status'],
          'exception_reason': exception['reason_code'],
          'exception_collector_note': exception['collector_note'],
          'exception_customer_note': exception['customer_note'],
          'exception_resolution': exception['resolution'],
          'exception_admin_note': exception['admin_note'],
          'exception_reported_at': exception['reported_at'],
          'exception_distance_m': exception['distance_to_pickup_m'],
          'exception_gps_accuracy_m': exception['gps_accuracy_m'],
          'rebooked_booking_id': exception['rebooked_booking_id'],
        });
      }
      return CollectionJob.fromMap(map);
    }).toList();
  }

  @override
  Future<List<CollectorAccount>> loadCollectors() async {
    _userId;
    final result =
        await _client.rpc('home_collection_collectors') as List<dynamic>;
    return result
        .map(
          (row) =>
              CollectorAccount.fromMap(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
  }

  @override
  Future<CollectorAccount?> loadMyCollectorProfile() async {
    _userId;
    final result = await _client.rpc('home_collection_my_profile');
    return result == null
        ? null
        : CollectorAccount.fromMap(Map<String, dynamic>.from(result as Map));
  }

  @override
  Future<void> updateCollectorProfile({
    required String vehicleNo,
    required String assignedArea,
    required bool available,
  }) async {
    _userId;
    await _client.rpc(
      'update_collector_profile',
      params: {
        'p_vehicle_no': vehicleNo.trim(),
        'p_assigned_area': assignedArea.trim(),
        'p_availability_status': available ? 'available' : 'unavailable',
      },
    );
  }

  @override
  Future<void> decideBooking(String bookingId, String action) async {
    _userId;
    await _client.rpc(
      'admin_decide_booking',
      params: {'p_booking_id': bookingId, 'p_action': action},
    );
  }

  @override
  Future<void> assignPickup(String bookingId, String collectorId) async {
    _userId;
    await _client.rpc(
      'admin_assign_pickup',
      params: {'p_booking_id': bookingId, 'p_collector_id': collectorId},
    );
  }

  @override
  Future<void> advancePickup(
    String taskId,
    String nextStatus, {
    Uint8List? proof,
  }) async {
    final userId = _userId;
    String? path;
    try {
      if (nextStatus == 'completed') {
        if (proof == null || proof.isEmpty || proof.lengthInBytes > 4194304) {
          throw const CollectionException(
            'Take a pickup proof photo under 4 MB.',
          );
        }
        path = '$userId/$taskId/${const Uuid().v4()}.jpg';
        await _client.storage
            .from('ecocycle-pickup-proofs')
            .uploadBinary(
              path,
              proof,
              fileOptions: const FileOptions(contentType: 'image/jpeg'),
            );
      }
      await _client.rpc(
        'collector_advance_pickup',
        params: {
          'p_pickup_task_id': taskId,
          'p_next_status': nextStatus,
          'p_proof_image_url': path,
        },
      );
    } catch (_) {
      if (path != null) {
        try {
          await _client.storage.from('ecocycle-pickup-proofs').remove([path]);
        } catch (_) {
          // Keep the original failure visible to the collector.
        }
      }
      rethrow;
    }
  }

  @override
  Future<void> markArrival(
    String taskId, {
    PositionSample? position,
    bool demo = false,
  }) async {
    _userId;
    await _client.rpc(
      'collector_mark_arrival',
      params: {
        'p_pickup_task_id': taskId,
        'p_latitude': position?.point.latitude,
        'p_longitude': position?.point.longitude,
        'p_accuracy_m': position?.accuracyMeters,
        'p_sampled_at': position?.sampledAt.toUtc().toIso8601String(),
        'p_demo': demo,
      },
    );
  }

  @override
  Future<void> finalizePrice(
    String bookingId,
    double price,
    String note,
  ) async {
    _userId;
    await _client.rpc(
      'admin_finalize_pickup_price',
      params: {
        'p_booking_id': bookingId,
        'p_final_price': price,
        'p_admin_note': note.trim(),
      },
    );
  }

  @override
  Future<String> signedProofUrl(String path) async {
    _userId;
    return _client.storage
        .from('ecocycle-pickup-proofs')
        .createSignedUrl(path, 60);
  }
}

class CollectionException implements Exception {
  const CollectionException(this.message);
  final String message;
}

String collectionErrorMessage(Object error) {
  if (error is CollectionException) return error.message;
  if (error is AuthException) {
    return 'Your session expired. Please log in again.';
  }
  if (error is PostgrestException) {
    if (error.code == 'PGRST202' ||
        error.code == 'PGRST205' ||
        error.code == '42P01') {
      return setupMessage('Home collection', 'home_collection_setup.sql');
    }
    return error.message;
  }
  if (error is StorageException) return error.message;
  return 'Unable to connect. Check your internet connection and try again.';
}
