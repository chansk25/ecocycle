import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../models/app_models.dart';
import '../models/collector_schedule.dart';
import '../models/home_collection_data.dart' show CollectorAccount;
import 'home_collection_store.dart'
    show CollectionRole, SupabaseHomeCollectionStore;

typedef ClearanceRow = Map<String, dynamic>;

class ClearanceDoorState {
  const ClearanceDoorState(this.managed, this.stage, this.proofPath);
  final bool managed;
  final String stage;
  final String? proofPath;

  factory ClearanceDoorState.fromRow(ClearanceRow row) => ClearanceDoorState(
    row['managed'] as bool,
    row['stage'] as String,
    row['proof_path'] as String?,
  );
}

class BinClearance {
  BinClearance(this.row);
  final ClearanceRow row;
  String get id => row['task_id'] as String;
  int get revision => row['revision'] as int;
  String get code => row['bin_code'] as String;
  String get status => row['status'] as String;
  String get location => row['location_name'] as String;
  bool get canStartAnytime => row['clearance_anytime'] == true;
  bool get pendingForCollector => switch (status) {
    'assigned' || 'en_route' || 'arrived' || 'awaiting_reading' => true,
    _ => false,
  };
  bool get history => status == 'completed' || status == 'cancelled';
  String get label => switch (status) {
    'queued' => 'Needs assignment',
    'assigned' => 'Assigned',
    'en_route' => 'On the way',
    'arrived' => 'At the bin',
    'awaiting_reading' => 'Awaiting sensor',
    'completed' => 'Verified emptying',
    'cancelled' => 'Closed',
    _ => status,
  };
  SmartBinRecord get bin => SmartBinRecord(
    id: code,
    binCode: code,
    name: location,
    locationName: location,
    address: row['address'] as String,
    latitude: (row['latitude'] as num).toDouble(),
    longitude: (row['longitude'] as num).toDouble(),
    fillLevel: (row['fill_level'] as num).round(),
    status: row['bin_status'] as String,
    sensorBattery: 0,
  );
}

abstract interface class ClearanceStore {
  Future<List<BinClearance>> list(String? bin);
  Future<List<ClearanceRow>> options(String id, DateTime date);
  Future<List<ClearanceRow>> anytimeOptions(String id);
  Future<void> assign(BinClearance task, String? schedule);
  Future<void> advance(BinClearance task, String action, {String? photo});
  Future<String> upload(
    String id,
    Uint8List bytes,
    String extension, {
    String? photoId,
  });
  Future<String> proofUrl(String path);
  Future<ClearanceDoorState> doorState(String task);
  Future<ClearanceDoorState> saveDoorPhoto(String task, String path);
  Future<ClearanceDoorState> closeDoor(
    String task,
    String requestId,
    String path,
  );
  Future<List<CollectorAccount>> collectors();
  Future<String?> badge(String collectorId);
  Future<String?> setBadge(String collectorId, String? uid);
}

class SupabaseClearanceStore implements ClearanceStore {
  const SupabaseClearanceStore(this.client);
  final SupabaseClient client;
  @override
  Future<List<BinClearance>> list(String? bin) async {
    final rows = await client.rpc<List>(
      'bin_clearance_list',
      params: {'p_bin': bin},
    );
    return rows.cast<ClearanceRow>().map(BinClearance.new).toList();
  }

  @override
  Future<List<ClearanceRow>> options(String id, DateTime day) async =>
      (await client.rpc<List>(
        'bin_clearance_options',
        params: {'p_task': id, 'p_date': scheduleDate(day)},
      )).cast<ClearanceRow>();
  @override
  Future<List<ClearanceRow>> anytimeOptions(String id) async =>
      (await client.rpc<List>(
        'bin_clearance_anytime_options',
        params: {'p_task': id},
      )).cast<ClearanceRow>();
  @override
  Future<void> assign(BinClearance t, String? schedule) => client.rpc(
    'dispatch_bin_clearance',
    params: {'p_task': t.id, 'p_revision': t.revision, 'p_schedule': schedule},
  );
  @override
  Future<void> advance(BinClearance t, String action, {String? photo}) =>
      client.rpc(
        'advance_bin_clearance',
        params: {
          'p_task': t.id,
          'p_revision': t.revision,
          'p_action': action,
          'p_photo': photo,
        },
      );
  @override
  Future<String> upload(
    String id,
    Uint8List bytes,
    String extension, {
    String? photoId,
  }) async {
    final path = '$id/${photoId ?? const Uuid().v4()}.$extension';
    try {
      await client.storage
          .from('bin-clearance-proof')
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(
              contentType: 'image/${extension == 'jpg' ? 'jpeg' : extension}',
            ),
          )
          .timeout(const Duration(seconds: 45));
    } on StorageException catch (e) {
      // A lost response can leave the randomly named object already saved.
      if (photoId == null ||
          (e.statusCode != '409' && e.error != 'Duplicate')) {
        rethrow;
      }
    }
    return path;
  }

  @override
  Future<String> proofUrl(String path) =>
      client.storage.from('bin-clearance-proof').createSignedUrl(path, 120);

  Future<ClearanceRow> _staffCall(String name, ClearanceRow args) async {
    final owner = client.auth.currentUser?.id;
    if (owner == null) throw const AuthException('Please sign in.');
    final result = await client
        .rpc<ClearanceRow>(name, params: args)
        .timeout(const Duration(seconds: 15));
    if (owner != client.auth.currentUser?.id) {
      throw const AuthException('Account changed.');
    }
    if (result['ok'] != true) {
      throw StateError(
        'The request could not be completed. Refresh and try again.',
      );
    }
    return result;
  }

  @override
  Future<ClearanceDoorState> doorState(String task) async =>
      ClearanceDoorState.fromRow(
        await _staffCall('bin_clearance_door_state', {'p_task': task}),
      );
  @override
  Future<ClearanceDoorState> saveDoorPhoto(String task, String path) async =>
      ClearanceDoorState.fromRow(
        await _staffCall('save_bin_clearance_photo', {
          'p_task': task,
          'p_photo': path,
        }),
      );
  @override
  Future<ClearanceDoorState> closeDoor(
    String task,
    String requestId,
    String path,
  ) async => ClearanceDoorState.fromRow(
    await _staffCall('request_bin_clearance_close', {
      'p_task': task,
      'p_request_id': requestId,
      'p_photo': path,
    }),
  );
  @override
  Future<List<CollectorAccount>> collectors() => SupabaseHomeCollectionStore(
    client,
    CollectionRole.admin,
  ).loadCollectors();
  @override
  Future<String?> badge(String collectorId) async =>
      (await _staffCall('admin_collector_badge', {
            'p_collector_id': collectorId,
          }))['last_four']
          as String?;
  @override
  Future<String?> setBadge(String collectorId, String? uid) async =>
      (await _staffCall('admin_set_collector_badge', {
            'p_collector_id': collectorId,
            'p_uid': uid,
          }))['last_four']
          as String?;
}
