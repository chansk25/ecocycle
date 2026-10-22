import 'dart:convert';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'error_messages.dart';

/// Saves generated files (PDF receipts, CSV reports) to the person's private
/// folder in the `ecocycle-documents` bucket and opens a short-lived link,
/// so the phone's browser or PDF viewer can show, share or download it.
abstract class DocumentStore {
  Future<void> saveAndOpen(String fileName, Uint8List bytes, String mimeType);
}

class SupabaseDocumentStore implements DocumentStore {
  const SupabaseDocumentStore(this._client);

  final SupabaseClient _client;

  static const bucket = 'ecocycle-documents';

  @override
  Future<void> saveAndOpen(
    String fileName,
    Uint8List bytes,
    String mimeType,
  ) async {
    final userId =
        _client.auth.currentUser?.id ??
        (throw StateError('Please log in again.'));
    final path = '$userId/$fileName';
    final storage = _client.storage.from(bucket);
    await storage.uploadBinary(
      path,
      bytes,
      fileOptions: FileOptions(contentType: mimeType, upsert: true),
    );
    final url = await storage.createSignedUrl(path, 600);
    final opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) throw StateError('No app could open the file.');
  }
}

/// UTF-8 with a byte-order mark so spreadsheet apps read accents correctly.
Uint8List csvBytes(String text) =>
    Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(text)]);

String documentErrorMessage(Object error) {
  if (error is StorageException &&
      (error.statusCode == '404' ||
          error.message.toLowerCase().contains('bucket not found'))) {
    return setupMessage('File downloads', 'admin_operations_setup.sql');
  }
  return friendlyErrorMessage(error);
}
