import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:crypto/crypto.dart';

import '../models/appraisal_data.dart';
import 'error_messages.dart';

abstract class AppraisalStore {
  Future<List<String>> brands(String category);
  Future<List<String>> models({
    required String category,
    required String brand,
    required String query,
  });
  Future<List<AppraisalCatalogItem>> variants({
    required String category,
    required String brand,
    required String model,
  });
  Future<AppraisalRecord> preview(AppraisalSubmission submission);
  Future<AppraisalRecord> submit(AppraisalSubmission submission);
  Future<AppraisalRecord> savedAppraisal(String id);
  Future<List<AppraisalRecord>> recent({int limit = 5, int offset = 0});
}

class SupabaseAppraisalStore implements AppraisalStore {
  SupabaseAppraisalStore(this._client);

  final SupabaseClient _client;
  final Map<(String, String), Future<List<String>>> _modelCatalogs = {};
  // A successful create followed by a failed read must not create a second
  // appraisal on retry. Weak keys do not keep discarded photos/drafts alive.
  final _committedSubmissions = Expando<(String, String)>(
    'committed appraisal submissions',
  );

  static const _recordColumns =
      'appraisal_id,item_id,estimated_price,final_price,appraisal_status,appraised_at,'
      'admin_note,grade,reference_price,rule_version,condition_answers,'
      'calculation_breakdown,'
      'e_waste_item!inner(brand,model,capacity)';

  @override
  Future<List<String>> brands(String category) async {
    final rows = await _client.rpc(
      'appraisal_brands',
      params: {'p_category': category},
    );
    return (rows as List)
        .map((row) => (row as Map<String, dynamic>)['brand'] as String)
        .toList();
  }

  @override
  Future<List<String>> models({
    required String category,
    required String brand,
    required String query,
  }) async {
    final key = (category, brand);
    try {
      final catalog = await _modelCatalogs.putIfAbsent(
        key,
        () => _fetchModels(category: category, brand: brand),
      );
      final search = query.trim().toLowerCase();
      return search.isEmpty
          ? catalog
          : catalog
                .where((model) => model.toLowerCase().contains(search))
                .toList();
    } catch (_) {
      _modelCatalogs.remove(key);
      rethrow;
    }
  }

  Future<List<String>> _fetchModels({
    required String category,
    required String brand,
  }) async {
    const pageSize = 1000;
    final names = <String>{};
    for (var offset = 0; ; offset += pageSize) {
      final rows = await _client
          .from('appraisal_price_reference')
          .select('model')
          .eq('category', category)
          .eq('brand', brand)
          .eq('active', true)
          .order('model')
          .range(offset, offset + pageSize - 1);
      names.addAll(rows.map((row) => row['model'] as String));
      if (rows.length < pageSize) break;
    }
    return names.toList();
  }

  @override
  Future<List<AppraisalCatalogItem>> variants({
    required String category,
    required String brand,
    required String model,
  }) async {
    final rows = await _client
        .from('appraisal_price_reference')
        .select(
          'reference_id,category,brand,model,capacity,trade_in_reference_rm',
        )
        .eq('category', category)
        .eq('brand', brand)
        .eq('model', model)
        .eq('active', true)
        .order('capacity')
        .limit(20);
    return rows.map(AppraisalCatalogItem.fromMap).toList();
  }

  Map<String, dynamic> _quoteParams(AppraisalSubmission submission) => {
    'p_reference_id': submission.device.referenceId,
    'p_unlocked': submission.answers.unlocked,
    'p_screen_condition': submission.answers.screenCondition,
    'p_body_condition': submission.answers.bodyCondition,
    'p_battery': submission.answers.battery,
    'p_biometric_ok': submission.answers.biometricOk,
    'p_core_functions_ok': submission.answers.coreFunctionsOk,
    'p_cameras_ok': submission.answers.camerasOk,
    'p_issues': submission.answers.issues,
  };

  @override
  Future<AppraisalRecord> preview(AppraisalSubmission submission) async {
    if (_client.auth.currentUser == null) {
      throw const AppraisalException('Please log in again.');
    }
    final quote = await _client.rpc(
      'preview_customer_appraisal_v2',
      params: _quoteParams(submission),
    );
    return AppraisalRecord.fromPreview(
      submission,
      quote as Map<String, dynamic>,
    );
  }

  @override
  Future<AppraisalRecord> submit(AppraisalSubmission submission) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      throw const AppraisalException('Please log in again.');
    }
    final photo = submission.photoJpeg;
    final check = submission.imageCheck;
    if (check != null &&
        (photo == null ||
            check.result.imageSha256 != sha256.convert(photo).toString() ||
            check.confirmedScreenCondition !=
                submission.answers.screenCondition)) {
      throw const AppraisalException(
        'The photo or screen answer changed. '
        'Please check the photo again before continuing.',
      );
    }
    final committed = _committedSubmissions[submission];
    if (committed != null && committed.$1 == userId) {
      return savedAppraisal(committed.$2);
    }
    String? path;
    var createConfirmed = false;
    if (photo != null) {
      if (photo.lengthInBytes > 4194304 ||
          photo.lengthInBytes < 4 ||
          photo[0] != 0xff ||
          photo[1] != 0xd8) {
        throw const AppraisalException(
          'Choose a JPEG photo smaller than 4 MB.',
        );
      }
      path = '$userId/${const Uuid().v4()}.jpg';
    }
    try {
      if (path != null) {
        await _client.storage
            .from('ecocycle-appraisals')
            .uploadBinary(
              path,
              photo!,
              fileOptions: const FileOptions(
                contentType: 'image/jpeg',
                upsert: false,
              ),
            );
      }
      final params = _quoteParams(submission);
      final percent = submission.answers.batteryHealthPct;
      if (percent != null) {
        params.remove('p_battery');
        params['p_battery_health_pct'] = percent;
      }
      final id = await _client.rpc(
        percent != null
            ? 'create_measured_battery_appraisal'
            : check == null
            ? 'create_customer_appraisal_v2'
            : 'create_customer_appraisal_with_image_check',
        params: {
          ...params,
          'p_image_path': path,
          if (check != null) 'p_image_check': check.toJson(),
        },
      );
      final appraisalId = id as String;
      createConfirmed = true;
      _committedSubmissions[submission] = (userId, appraisalId);
      return await savedAppraisal(appraisalId);
    } catch (_) {
      if (path != null && !createConfirmed) {
        // Keep the image if the RPC committed but the follow-up read failed.
        try {
          final saved = await _client
              .from('e_waste_item')
              .select('item_id')
              .eq('image_url', path)
              .limit(1);
          if (saved.isEmpty) {
            await _client.storage.from('ecocycle-appraisals').remove([path]);
          }
        } catch (_) {}
      }
      rethrow;
    }
  }

  @override
  Future<AppraisalRecord> savedAppraisal(String id) async {
    final row = await _client
        .from('price_appraisal')
        .select(_recordColumns)
        .eq('appraisal_id', id)
        .single();
    return AppraisalRecord.fromMap(row);
  }

  @override
  Future<List<AppraisalRecord>> recent({int limit = 5, int offset = 0}) async {
    final rows = await _client
        .from('price_appraisal')
        .select(_recordColumns)
        .order('appraised_at', ascending: false)
        .order('appraisal_id')
        .range(offset, offset + limit - 1);
    return rows.map(AppraisalRecord.fromMap).toList();
  }
}

class AppraisalException implements Exception {
  const AppraisalException(this.message);
  final String message;
}

String appraisalErrorMessage(Object error) {
  if (error is AppraisalException) return error.message;
  if (error is AuthException) {
    return 'Your session expired. Please log in again.';
  }
  if (error is StorageException) {
    return 'Unable to upload the device photo. Try again.';
  }
  if (error is PostgrestException) {
    if (error.code == 'PGRST202') {
      if (error.message.contains('create_measured_battery_appraisal')) {
        return setupMessage(
          'Battery health estimates',
          'appraisal_battery_health_20261124.sql',
        );
      }
      if (error.message.contains(
        'create_customer_appraisal_with_image_check',
      )) {
        return setupMessage('Photo checks', 'appraisal_image_check.sql');
      }
      return error.message.contains('preview_customer_appraisal_v2')
          ? setupMessage('Price preview', 'appraisal_preview.sql')
          : setupMessage('Price estimates', 'appraisal_v2.sql');
    }
    if (error.code == 'PGRST205') {
      return setupMessage(
        'The device catalog',
        'appraisal_setup.sql and appraisal_catalog_seed.sql',
      );
    }
    return error.message;
  }
  return 'Unable to connect. Check your internet connection and try again.';
}
