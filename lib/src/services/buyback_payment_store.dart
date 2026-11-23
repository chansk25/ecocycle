import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../models/buyback_payment.dart';

abstract class BuybackPaymentStore {
  Future<List<BuybackPayment>> load({String? bookingId});
  Future<String> uploadProof(String bookingId, Uint8List bytes);
  Future<String> proofUrl(String path);
  Future<void> recordTransfer(
    String bookingId,
    String reference,
    DateTime when,
    String path,
  );
  Future<void> noteFailure(String bookingId, String note);
  Future<void> respond(String bookingId, String action, {String? note});
  Future<void> resolve(String bookingId, String note);
}

abstract interface class CheckedTransferStore {
  Future<List<String>> recordCheckedTransfer(
    String bookingId,
    String reference,
    DateTime when,
    String path,
    List<String> checked,
  );
}

class SupabaseBuybackPaymentStore
    implements BuybackPaymentStore, CheckedTransferStore {
  const SupabaseBuybackPaymentStore(this.client);
  final SupabaseClient client;
  @override
  Future<List<BuybackPayment>> load({String? bookingId}) async {
    final rows = await client.rpc(
      'buyback_payout_details',
      params: {'p_booking_id': bookingId},
    );
    return (rows as List)
        .map((e) => BuybackPayment(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  @override
  Future<String> uploadProof(String bookingId, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
      throw StateError('Choose an image smaller than 5 MB.');
    }
    final jpeg = bytes.length > 2 && bytes[0] == 255 && bytes[1] == 216;
    final png =
        bytes.length > 4 &&
        bytes[0] == 137 &&
        bytes[1] == 80 &&
        bytes[2] == 78 &&
        bytes[3] == 71;
    if (!jpeg && !png) throw StateError('Choose a JPEG or PNG transfer proof.');
    final id =
        client.auth.currentUser?.id ??
        (throw StateError('Please log in again.'));
    final path = '$id/$bookingId/${const Uuid().v4()}.${jpeg ? 'jpg' : 'png'}';
    await client.storage
        .from('ecocycle-payout-proofs')
        .uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: jpeg ? 'image/jpeg' : 'image/png',
          ),
        );
    return path;
  }

  @override
  Future<String> proofUrl(String path) =>
      client.storage.from('ecocycle-payout-proofs').createSignedUrl(path, 300);
  @override
  Future<void> recordTransfer(
    String bookingId,
    String reference,
    DateTime when,
    String path,
  ) async {
    await client.rpc(
      'admin_record_buyback_transfer',
      params: {
        'p_booking_id': bookingId,
        'p_reference': reference,
        'p_transferred_at': when.toUtc().toIso8601String(),
        'p_proof_path': path,
      },
    );
  }

  @override
  Future<List<String>> recordCheckedTransfer(
    String bookingId,
    String reference,
    DateTime when,
    String path,
    List<String> checked,
  ) async {
    final rows = await client.rpc(
      'admin_record_checked_transfer',
      params: {
        'p_booking_id': bookingId,
        'p_reference': reference,
        'p_transferred_at': when.toUtc().toIso8601String(),
        'p_proof_path': path,
        'p_checked': checked,
      },
    );
    return (rows as List).cast<String>();
  }

  @override
  Future<void> noteFailure(String bookingId, String note) async {
    await client.rpc(
      'admin_note_buyback_failure',
      params: {'p_booking_id': bookingId, 'p_note': note},
    );
  }

  @override
  Future<void> respond(String bookingId, String action, {String? note}) async {
    await client.rpc(
      'customer_buyback_response',
      params: {'p_booking_id': bookingId, 'p_action': action, 'p_note': note},
    );
  }

  @override
  Future<void> resolve(String bookingId, String note) async {
    await client.rpc(
      'admin_resolve_buyback_issue',
      params: {'p_booking_id': bookingId, 'p_note': note},
    );
  }
}
