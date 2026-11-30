import 'buyback_payment_store.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:typed_data';
import 'package:uuid/uuid.dart';
import 'package:crypto/crypto.dart';

import '../models/onsite_collection_data.dart';
import '../models/inspection_pricing_data.dart';
import 'home_collection_store.dart';
import 'error_messages.dart';

String inspectionErrorMessage(Object error) => isMissingDatabaseSetup(error)
    ? setupMessage(
        'On-site price and photo checks',
        'onsite_appraisal_20261116.sql',
      )
    : collectionErrorMessage(error);

String inspectionPriceReviewErrorMessage(Object error) =>
    isMissingDatabaseSetup(error)
    ? setupMessage(
        'Inspection price approval',
        'collection_price_approval_20261116.sql',
      )
    : collectionErrorMessage(error);

abstract class OnsiteCollectionStore {
  Future<String> inspectionCategory(String taskId);
  Future<void> respondToPayout(String bookingId, String action, {String? note});
  Future<InspectionPricePreview> previewInspection(
    String taskId,
    Map<String, dynamic> answers,
  );
  Future<CollectionReview?> loadStaffReview(String bookingId);
  Future<void> submitInspection(OnsiteInspectionSubmission submission);
  Future<CollectionReview?> loadReview(String bookingId);
  Future<void> respond(
    String bookingId, {
    required bool accept,
    String? reason,
  });
  Future<void> rate(
    String bookingId, {
    required int processRating,
    required int collectorRating,
    String? comment,
  });
  Future<String> signedProofUrl(String path);
}

abstract interface class InspectionPriceReviewStore {
  Future<void> reviewPrice(
    String bookingId,
    int version, {
    required bool approve,
    String? note,
  });
  Future<void> revisePrice(
    String bookingId,
    int version,
    double price,
    String reason,
  );
}

abstract interface class HandoverPhotoStore {
  Future<void> addHandoverPhotos(String taskId, List<Uint8List> photos);
}

class SupabaseOnsiteCollectionStore
    implements
        OnsiteCollectionStore,
        InspectionPriceReviewStore,
        HandoverPhotoStore {
  const SupabaseOnsiteCollectionStore(this._client);

  final SupabaseClient _client;

  @override
  Future<void> reviewPrice(
    String bookingId,
    int version, {
    required bool approve,
    String? note,
  }) async {
    await _client.rpc(
      'admin_review_inspection_price',
      params: {
        'p_booking_id': bookingId,
        'p_expected_version': version,
        'p_approve': approve,
        'p_note': note?.trim(),
      },
    );
  }

  @override
  Future<void> revisePrice(
    String bookingId,
    int version,
    double price,
    String reason,
  ) async {
    await _client.rpc(
      'collector_revise_inspection_price',
      params: {
        'p_booking_id': bookingId,
        'p_expected_version': version,
        'p_proposed_price': price,
        'p_reason': reason.trim(),
      },
    );
  }

  @override
  Future<String> inspectionCategory(String taskId) async {
    final result = await _client.rpc(
      'collector_inspection_category',
      params: {'p_pickup_task_id': taskId},
    );
    if (result is! String) {
      throw const CollectionException(
        'Device category unavailable. Refresh the pickup and try again.',
      );
    }
    return result;
  }

  @override
  Future<void> respondToPayout(
    String bookingId,
    String action, {
    String? note,
  }) => SupabaseBuybackPaymentStore(
    _client,
  ).respond(bookingId, action, note: note);

  String get _userId =>
      _client.auth.currentUser?.id ??
      (throw const CollectionException('Please log in again.'));

  @override
  Future<InspectionPricePreview> previewInspection(
    String taskId,
    Map<String, dynamic> answers,
  ) async {
    _userId;
    final result = await _client.rpc(
      'collector_preview_inspection',
      params: {'p_pickup_task_id': taskId, 'p_condition_answers': answers},
    );
    return InspectionPricePreview.fromMap(
      Map<String, dynamic>.from(result as Map),
    );
  }

  @override
  Future<CollectionReview?> loadStaffReview(String bookingId) async {
    _userId;
    final result = await _client.rpc(
      'staff_inspection_review',
      params: {'p_booking_id': bookingId},
    );
    return result == null
        ? null
        : CollectionReview.fromMap(Map<String, dynamic>.from(result as Map));
  }

  @override
  Future<void> submitInspection(OnsiteInspectionSubmission submission) async {
    final userId = _userId;
    if (submission.report.trim().length < 20 ||
        submission.report.trim().length > 2000 ||
        !submission.proposedPrice.isFinite ||
        submission.proposedPrice <= 0 ||
        submission.proposedPrice > 99999999.99 ||
        submission.proofJpeg.isEmpty ||
        submission.proofJpeg.lengthInBytes > 4194304) {
      throw const CollectionException('Complete the report, price and photo.');
    }
    final check = submission.imageCheck;
    if (submission.previewToken?.isNotEmpty != true ||
        check == null ||
        check.result.imageSha256 !=
            sha256.convert(submission.proofJpeg).toString() ||
        check.confirmedScreen != submission.answers.screenCondition ||
        (check.needsExplanation && check.resolutionNote.trim().length < 10)) {
      throw const CollectionException(
        'Refresh the suggested price and complete the current photo check.',
      );
    }
    final paths = <String>[];
    try {
      if (submission.supportingPhotos.length > 5) {
        throw const CollectionException('Choose up to six photos.');
      }
      for (final bytes in [
        submission.proofJpeg,
        ...submission.supportingPhotos,
      ]) {
        final path = '$userId/${submission.taskId}/${const Uuid().v4()}.jpg';
        await _upload(path, bytes);
        paths.add(path);
      }
      await _client.rpc(
        'collector_submit_inspection_v3',
        params: {
          'p_pickup_task_id': submission.taskId,
          'p_condition_answers': submission.conditionAnswers,
          'p_battery_health_pct': submission.batteryHealthPct,
          'p_inspection_report': submission.report.trim(),
          'p_proposed_price': submission.proposedPrice,
          'p_proof_image_url': paths.first,
          'p_supporting_photos': paths.skip(1).toList(),
          'p_preview_token': submission.previewToken,
          'p_price_adjustment_reason': submission.priceAdjustmentReason?.trim(),
          'p_image_check': check.toJson(),
        },
      );
    } catch (error) {
      // A transport failure may occur after commit. Never delete a possibly
      // linked proof merely because the response did not reach this device.
      if (error is PostgrestException ||
          error is StorageException ||
          error is CollectionException) {
        try {
          await _client.storage.from('ecocycle-pickup-proofs').remove(paths);
        } catch (_) {
          // Preserve the original database error.
        }
      }
      rethrow;
    }
  }

  Future<void> _upload(String path, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > 4194304) {
      throw const CollectionException('Choose a JPEG up to 4 MB.');
    }
    await _client.storage
        .from('ecocycle-pickup-proofs')
        .uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(contentType: 'image/jpeg'),
        );
  }

  @override
  Future<void> addHandoverPhotos(String taskId, List<Uint8List> photos) async {
    final paths = <String>[];
    for (final bytes in photos) {
      final path =
          '$_userId/$taskId/${const Uuid().v5(Namespace.url.value, sha256.convert(bytes).toString())}.jpg';
      try {
        await _upload(path, bytes);
      } on StorageException catch (e) {
        if (e.statusCode != '409' &&
            e.error != 'Duplicate' &&
            !e.message.toLowerCase().contains('already exists')) {
          rethrow;
        }
      }
      paths.add(path);
    }
    await _client.rpc(
      'collector_add_handover_photos',
      params: {'p_task': taskId, 'p_paths': paths},
    );
  }

  @override
  Future<CollectionReview?> loadReview(String bookingId) async {
    _userId;
    final result = await _client.rpc(
      'customer_collection_review',
      params: {'p_booking_id': bookingId},
    );
    return result == null
        ? null
        : CollectionReview.fromMap(Map<String, dynamic>.from(result as Map));
  }

  @override
  Future<void> respond(
    String bookingId, {
    required bool accept,
    String? reason,
  }) async {
    _userId;
    await _client.rpc(
      'customer_respond_inspection',
      params: {
        'p_booking_id': bookingId,
        'p_accept': accept,
        'p_decline_reason': reason?.trim(),
      },
    );
  }

  @override
  Future<void> rate(
    String bookingId, {
    required int processRating,
    required int collectorRating,
    String? comment,
  }) async {
    _userId;
    await _client.rpc(
      'customer_rate_collection',
      params: {
        'p_booking_id': bookingId,
        'p_process_rating': processRating,
        'p_collector_rating': collectorRating,
        'p_comment': comment?.trim(),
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
