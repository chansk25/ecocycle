import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import 'error_messages.dart';

class CollectorWorkPhotoStore {
  const CollectorWorkPhotoStore(this.client);

  final SupabaseClient client;
  static const bucket = 'collector-work-photos';

  Future<List<Map<String, dynamic>>> staffRows(List rows) async {
    final collectors = rows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
    if (collectors.isEmpty) return collectors;
    try {
      final photos =
          await client.rpc(
                'staff_collector_work_photos',
                params: {
                  'p_collectors': collectors
                      .map((row) => row['collector_id'])
                      .toList(),
                },
              )
              as List;
      final byId = {for (final photo in photos) photo['collector_id']: photo};
      for (final row in collectors) {
        if (byId[row['collector_id']] case final Map photo) {
          row.addAll(Map<String, dynamic>.from(photo));
        }
      }
    } catch (error) {
      if (!isMissingDatabaseSetup(error)) rethrow;
    }
    return collectors;
  }

  Future<Uint8List> download(String path) =>
      client.storage.from(bucket).download(path);

  Future<void> submit(Uint8List png) async {
    final id = client.auth.currentUser?.id;
    if (id == null) throw StateError('Please sign in again.');
    final path = '$id/${const Uuid().v4()}.png';
    await client.storage
        .from(bucket)
        .uploadBinary(
          path,
          png,
          fileOptions: const FileOptions(
            contentType: 'image/png',
            cacheControl: '0',
          ),
        );
    try {
      await client.rpc('collector_submit_work_photo', params: {'p_path': path});
    } on PostgrestException {
      await _discardUnused(path);
      rethrow;
    }
  }

  Future<void> review(
    String collectorId,
    String pendingPath, {
    required bool approve,
  }) async {
    final unused =
        await client.rpc(
              'admin_review_collector_work_photo',
              params: {
                'p_collector': collectorId,
                'p_path': pendingPath,
                'p_approve': approve,
              },
            )
            as String?;
    if (unused != null) await _discardUnused(unused);
  }

  Future<void> _discardUnused(String path) async {
    try {
      await client.storage.from(bucket).remove([path]);
    } catch (_) {
      // Publication is already decided. Storage only permits deleting unused files.
    }
  }
}
