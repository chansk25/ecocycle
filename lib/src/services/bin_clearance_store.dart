import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../models/app_models.dart';
import '../models/collector_schedule.dart';

typedef ClearanceRow = Map<String, dynamic>;

class BinClearance {
  BinClearance(this.row);
  final ClearanceRow row;
  String get id => row['task_id'] as String;
  int get revision => row['revision'] as int;
  String get code => row['bin_code'] as String;
  String get status => row['status'] as String;
  String get location => row['location_name'] as String;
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
  Future<void> assign(BinClearance task, String? schedule);
  Future<void> advance(BinClearance task, String action, {String? photo});
  Future<String> upload(String id, Uint8List bytes, String extension);
  Future<String> proofUrl(String path);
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
  Future<String> upload(String id, Uint8List bytes, String extension) async {
    final path = '$id/${const Uuid().v4()}.$extension';
    await client.storage
        .from('bin-clearance-proof')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: 'image/${extension == 'jpg' ? 'jpeg' : extension}',
          ),
        );
    return path;
  }

  @override
  Future<String> proofUrl(String path) =>
      client.storage.from('bin-clearance-proof').createSignedUrl(path, 120);
}
