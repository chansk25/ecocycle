import 'package:supabase_flutter/supabase_flutter.dart';

/// Read projection only. The check retains all stored attributes, including
/// server IDs/timestamps and the client-claimed hash, without modifying them.
class AppraisalEvidence {
  const AppraisalEvidence({
    required this.itemId,
    this.appraisalId,
    this.photoPath,
    this.declaredScreenCondition,
    this.confirmedScreenCondition,
    this.imageCheck,
  });

  final String itemId;
  final String? appraisalId;
  final String? photoPath;
  final String? declaredScreenCondition;
  final String? confirmedScreenCondition;
  final Map<String, dynamic>? imageCheck;

  factory AppraisalEvidence.fromMap(Map<String, dynamic> row) =>
      AppraisalEvidence(
        itemId: row['item_id'] as String,
        appraisalId: row['appraisal_id'] as String?,
        photoPath: row['photo_path'] as String?,
        declaredScreenCondition: row['declared_screen_condition'] as String?,
        confirmedScreenCondition: row['confirmed_screen_condition'] as String?,
        imageCheck: row['image_check'] == null
            ? null
            : Map<String, dynamic>.unmodifiable(
                row['image_check'] as Map<String, dynamic>,
              ),
      );
}

abstract class AppraisalEvidenceService {
  Future<AppraisalEvidence?> load(String itemId);
  Future<String> signedPhotoUrl(String photoPath);
}

/// Receives a client explicitly; constructing/building a job card never
/// accesses Supabase.instance or starts a request.
class SupabaseAppraisalEvidenceService implements AppraisalEvidenceService {
  SupabaseAppraisalEvidenceService(this._client);

  final SupabaseClient _client;

  @override
  Future<AppraisalEvidence?> load(String itemId) async {
    final result = await _client.rpc(
      'staff_appraisal_evidence',
      params: {'p_item_id': itemId},
    );
    return result == null
        ? null
        : AppraisalEvidence.fromMap(result as Map<String, dynamic>);
  }

  @override
  Future<String> signedPhotoUrl(String photoPath) => _client.storage
      .from('ecocycle-appraisals')
      .createSignedUrl(photoPath, 60);
}
