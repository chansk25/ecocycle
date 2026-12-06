import 'dart:async';
import 'package:http/http.dart' as http;
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/home_collection_data.dart';
import '../models/collector_schedule.dart';
import '../models/pickup_tracking_data.dart';
import '../models/service_flow_data.dart';
import 'error_messages.dart';
import 'collector_work_photo_store.dart';

enum CollectionRole { admin, collector }

abstract class HomeCollectionStore {
  Stream<List<CollectionJob>> watchJobs();
  Future<List<CollectionJob>> loadJobs();
  Future<List<CollectorAccount>> loadCollectors();
  Future<List<CollectorAssignmentOption>> loadAssignmentOptions(
    String bookingId,
  );
  Future<CollectorAccount?> loadMyCollectorProfile();
  Future<void> updateCollectorProfile({
    required String vehicleNo,
    required String assignedArea,
    required bool available,
  });
  Future<void> decideBooking(String bookingId, String action);
  Future<void> assignPickup(String bookingId, String collectorId);

  /// Starts the journey. Before the pickup date the server refuses unless
  /// [demo] is set and its demo switch is on.
  Future<void> advancePickup(
    String taskId,
    String nextStatus, {
    Uint8List? proof,
    bool demo = false,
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

  /// Checks the customer's 6-digit handover code and records the device
  /// serial or IMEI. A wrong code returns a result instead of throwing.
  Future<HandoverResult> verifyHandover(
    String taskId, {
    required String code,
    required String deviceSerial,
    bool demo = false,
  });

  /// Collector: the customer was paid the final price in cash.
  Future<void> markCashPaid(String taskId);

  /// Admin: a DuitNow or bank transfer was sent with [reference].
  Future<void> markPayoutPaid(String bookingId, String reference);

  /// Admin: the received device is now being wiped at the facility.
  Future<void> startDataWipe(String bookingId);

  /// Admin: confirms actual completion after starting the facility wipe.
  Future<void> issueWipeCertificate(String bookingId);
}

class SupabaseHomeCollectionStore implements HomeCollectionStore {
  SupabaseHomeCollectionStore(this._client, this.role);

  final SupabaseClient _client;
  final CollectionRole role;
  Future<List<CollectionJob>>? _loadingJobs;
  int _jobsVersion = 0;

  String get _userId =>
      _client.auth.currentUser?.id ??
      (throw const CollectionException('Please log in again.'));

  @override
  Stream<List<CollectionJob>> watchJobs() {
    _userId;
    if (role == CollectionRole.admin) {
      return _client
          .from('booking_appointment')
          .stream(primaryKey: ['booking_id'])
          .asyncMap((_) => loadJobs());
    }
    // The customer's answer to an offer changes pickup_inspection and leaves
    // the task row as it was, so the collector listens to both.
    return eitherChanges(
      _client.from('pickup_task').stream(primaryKey: ['pickup_task_id']),
      _client
          .from('pickup_inspection')
          .stream(primaryKey: ['pickup_task_id'])
          .skip(1),
    ).asyncMap((_) => loadJobs());
  }

  @override
  Future<List<CollectionJob>> loadJobs() {
    if (_loadingJobs case final pending?) return pending;
    final version = _jobsVersion;
    late final Future<List<CollectionJob>> request;
    request = _loadJobsWithRetry()
        .then(
          (jobs) => version == _jobsVersion ? Future.value(jobs) : loadJobs(),
        )
        .whenComplete(() {
          if (identical(_loadingJobs, request)) _loadingJobs = null;
        });
    return _loadingJobs = request;
  }

  Future<void> _adminMutation(String name, Map<String, dynamic> params) async {
    _userId;
    await _client.rpc(name, params: params);
    _jobsVersion++;
    _loadingJobs = null;
  }

  Future<List<CollectionJob>> _loadJobsWithRetry() async {
    final user = _userId;
    try {
      return await _loadJobs();
    } catch (error) {
      final temporary =
          error is TimeoutException ||
          error is http.ClientException ||
          (error is PostgrestException &&
              const {'502', '503', '504'}.contains(error.code));
      if (role != CollectionRole.collector || !temporary) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (_client.auth.currentUser?.id != user) rethrow;
      return _loadJobs();
    }
  }

  Future<List<CollectionJob>> _loadJobs() async {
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
    final comments = await _ratingComments(result);
    return result.map((row) {
      final map = Map<String, dynamic>.from(row as Map);
      map['rating_comment'] = comments[map['booking_id']];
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

  /// The comment a customer left with their ratings, by booking id. It is
  /// shown to administrators; the job list still loads when it cannot be read.
  Future<Map<String, String>> _ratingComments(List<dynamic> jobs) async {
    if (role != CollectionRole.admin) return const {};
    final rated = [
      for (final row in jobs)
        if ((row as Map)['process_rating'] != null) row['booking_id'] as String,
    ];
    if (rated.isEmpty) return const {};
    try {
      final rows = await _client
          .from('collection_feedback')
          .select('booking_id,comment')
          .inFilter('booking_id', rated);
      return {
        for (final row in rows)
          if ((row['comment'] as String?)?.trim() case final text?
              when text.isNotEmpty)
            row['booking_id'] as String: text,
      };
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<List<CollectorAccount>> loadCollectors() async {
    _userId;
    final result =
        await _client.rpc('home_collection_collectors') as List<dynamic>;
    final rows = await CollectorWorkPhotoStore(_client).staffRows(result);
    return rows.map(CollectorAccount.fromMap).toList();
  }

  @override
  Future<CollectorAccount?> loadMyCollectorProfile() async {
    _userId;
    final result = await _client.rpc('home_collection_my_profile');
    if (result == null) return null;
    final rows = await CollectorWorkPhotoStore(_client).staffRows([result]);
    return CollectorAccount.fromMap(rows.single);
  }

  @override
  Future<List<CollectorAssignmentOption>> loadAssignmentOptions(
    String bookingId,
  ) async {
    _userId;
    final rows =
        await _client.rpc(
              'pickup_assignment_options',
              params: {'p_booking_id': bookingId},
            )
            as List;
    final collectors = await CollectorWorkPhotoStore(_client).staffRows(rows);
    return collectors.map(CollectorAssignmentOption.fromMap).toList();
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
    await _adminMutation('admin_decide_booking', {
      'p_booking_id': bookingId,
      'p_action': action,
    });
  }

  @override
  Future<void> assignPickup(String bookingId, String collectorId) async {
    _userId;
    await _adminMutation('admin_assign_pickup', {
      'p_booking_id': bookingId,
      'p_collector_id': collectorId,
    });
  }

  @override
  Future<void> advancePickup(
    String taskId,
    String nextStatus, {
    Uint8List? proof,
    bool demo = false,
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
          'p_demo': demo,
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
    await _adminMutation('admin_finalize_pickup_price', {
      'p_booking_id': bookingId,
      'p_final_price': price,
      'p_admin_note': note.trim(),
    });
  }

  @override
  Future<String> signedProofUrl(String path) async {
    _userId;
    return _client.storage
        .from('ecocycle-pickup-proofs')
        .createSignedUrl(path, 60);
  }

  @override
  Future<HandoverResult> verifyHandover(
    String taskId, {
    required String code,
    required String deviceSerial,
    bool demo = false,
  }) async {
    _userId;
    final result = await _client.rpc(
      'collector_verify_handover',
      params: {
        'p_pickup_task_id': taskId,
        'p_code': code.trim(),
        'p_device_serial': deviceSerial.trim(),
        'p_demo': demo,
      },
    );
    return HandoverResult.fromMap(Map<String, dynamic>.from(result as Map));
  }

  @override
  Future<void> markCashPaid(String taskId) async {
    _userId;
    await _client.rpc(
      'collector_mark_cash_paid',
      params: {'p_pickup_task_id': taskId},
    );
  }

  @override
  Future<void> markPayoutPaid(String bookingId, String reference) async {
    _userId;
    await _adminMutation('admin_mark_payout_paid', {
      'p_booking_id': bookingId,
      'p_reference': reference.trim(),
    });
  }

  @override
  Future<void> startDataWipe(String bookingId) async {
    _userId;
    await _adminMutation('admin_start_data_wipe', {'p_booking_id': bookingId});
  }

  @override
  Future<void> issueWipeCertificate(String bookingId) async {
    _userId;
    await _adminMutation('admin_issue_wipe_certificate', {
      'p_booking_id': bookingId,
    });
  }
}

/// One event whenever [main] or [extra] emits. An error on [extra] is
/// ignored: it only makes the list refresh sooner.
Stream<void> eitherChanges(Stream<Object?> main, Stream<Object?> extra) {
  late final StreamController<void> changes;
  StreamSubscription<Object?>? first, second;
  changes = StreamController<void>(
    onListen: () {
      first = main.listen(
        (_) => changes.add(null),
        onError: changes.addError,
        onDone: changes.close,
      );
      second = extra.listen((_) => changes.add(null), onError: (_) {});
    },
    onPause: () {
      first?.pause();
      second?.pause();
    },
    onResume: () {
      first?.resume();
      second?.resume();
    },
    onCancel: () async {
      await first?.cancel();
      await second?.cancel();
    },
  );
  return changes.stream;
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
      return setupMessage('Home collection', 'service_flow_setup.sql');
    }
    return error.message;
  }
  if (error is StorageException) return error.message;
  return 'Unable to connect. Check your internet connection and try again.';
}
