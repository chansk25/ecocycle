import 'service_flow_data.dart';
import 'dart:typed_data';
import 'screen_photo_check.dart';

final _appleMobileModel = RegExp(r'\b(?:iphone|ipad)\b', caseSensitive: false);

bool usesBatteryHealth(String deviceName) =>
    _appleMobileModel.hasMatch(deviceName);

String? batteryConditionForPercent(String value) {
  final percent = int.tryParse(value);
  if (percent == null || percent < 0 || percent > 100) return null;
  if (percent >= 90) return 'healthy';
  return percent >= 80 ? 'reduced' : 'weak';
}

class AppraisalCatalogItem {
  static final _size = RegExp(
    r'(\d+(?:\.\d+)?)\s*(MB|GB|TB)\b',
    caseSensitive: false,
  );

  static double _capacityGb(String capacity) {
    final match = _size.firstMatch(capacity);
    if (match == null) return double.infinity;
    final amount = double.parse(match[1]!);
    return switch (match[2]!.toUpperCase()) {
      'TB' => amount * 1024,
      'MB' => amount / 1024,
      _ => amount,
    };
  }

  static int byCapacity(AppraisalCatalogItem a, AppraisalCatalogItem b) {
    final size = _capacityGb(a.capacity).compareTo(_capacityGb(b.capacity));
    return size != 0 ? size : a.capacity.compareTo(b.capacity);
  }

  const AppraisalCatalogItem({
    required this.referenceId,
    required this.category,
    required this.brand,
    required this.model,
    required this.capacity,
    required this.tradeInReferenceRm,
  });

  final int referenceId;
  final String category;
  final String brand;
  final String model;
  final String capacity;
  final double tradeInReferenceRm;

  String get displayName => deviceDisplayName(brand, model, capacity);

  factory AppraisalCatalogItem.fromMap(Map<String, dynamic> row) =>
      AppraisalCatalogItem(
        referenceId: (row['reference_id'] as num).toInt(),
        category: row['category'] as String,
        brand: row['brand'] as String,
        model: row['model'] as String,
        capacity: row['capacity'] as String,
        tradeInReferenceRm: (row['trade_in_reference_rm'] as num).toDouble(),
      );
}

class AppraisalAnswers {
  const AppraisalAnswers({
    required this.unlocked,
    required this.screenCondition,
    required this.bodyCondition,
    required this.battery,
    this.batteryHealthPct,
    required this.biometricOk,
    required this.coreFunctionsOk,
    required this.camerasOk,
    required this.issues,
  });

  final bool unlocked;
  final String screenCondition;
  final String bodyCondition;
  final String battery;
  final int? batteryHealthPct;
  final bool biometricOk;
  final bool coreFunctionsOk;
  final bool camerasOk;
  final List<String> issues;
}

class AppraisalSubmission {
  const AppraisalSubmission({
    required this.device,
    required this.answers,
    this.photoJpeg,
    this.imageCheck,
  });

  final AppraisalCatalogItem device;
  final AppraisalAnswers answers;
  final Uint8List? photoJpeg;
  final AppraisalImageCheck? imageCheck;
}

class AppraisalRecord {
  const AppraisalRecord({
    required this.appraisalId,
    this.itemId,
    required this.deviceName,
    required this.status,
    required this.estimatedPrice,
    required this.finalPrice,
    required this.referencePrice,
    required this.grade,
    required this.factor,
    required this.ruleVersion,
    required this.appraisedAt,
    required this.adminNote,
    this.conditionAnswers = const {},
    this.calculationBreakdown = const {},
  });

  final String appraisalId;
  final String? itemId;
  final String deviceName;
  final String status;
  final double? estimatedPrice;
  final double? finalPrice;
  final double referencePrice;
  final String? grade;
  final double? factor;
  final int ruleVersion;
  final DateTime appraisedAt;
  final String? adminNote;
  final Map<String, dynamic> conditionAnswers;
  final Map<String, dynamic> calculationBreakdown;

  bool get hasEstimate => estimatedPrice != null;

  List<AppraisalAdjustment> get adjustments {
    final components = calculationBreakdown['components'];
    if (components is! Map) return const [];
    final adjustments = <AppraisalAdjustment>[];
    void add(String key, String label) {
      final value = components[key];
      if (value is num && value < 0.999) {
        adjustments.add(AppraisalAdjustment(label, value.toDouble()));
      }
    }

    add('unlocked', 'Account lock');
    add(
      'screen_condition',
      'Screen: ${_conditionName(conditionAnswers['screen_condition'])}',
    );
    add(
      'body_condition',
      'Body: ${_conditionName(conditionAnswers['body_condition'])}',
    );
    add('battery', 'Battery: ${_conditionName(conditionAnswers['battery'])}');
    add('biometric_ok', 'Fingerprint / face unlock');
    add('core_functions_ok', 'Sound, buttons or connectivity');
    add('cameras_ok', 'Camera functions');
    final issues = components['issues'];
    if (issues is Map) {
      for (final entry in issues.entries) {
        final value = entry.value;
        if (value is num && value < 0.999) {
          adjustments.add(
            AppraisalAdjustment(
              _issueName(entry.key.toString()),
              value.toDouble(),
            ),
          );
        }
      }
    }
    return adjustments;
  }

  List<String> get cautions {
    final warnings = <String>[];
    final issues =
        (conditionAnswers['issues'] as List?)?.whereType<String>().toSet() ??
        <String>{};
    if (conditionAnswers['unlocked'] == false) {
      warnings.add(
        'Account-locked devices require proof of ownership and account removal before any purchase.',
      );
    }
    if (issues.contains('swollen_battery')) {
      warnings.add(
        'A swollen battery needs special handling. Do not charge or use the device before collection.',
      );
    }
    if (issues.contains('liquid_damage') || issues.contains('no_power')) {
      warnings.add(
        'Internal damage can change the final price substantially after inspection.',
      );
    }
    return warnings;
  }

  factory AppraisalRecord.fromMap(Map<String, dynamic> row) {
    final item = row['e_waste_item'] as Map<String, dynamic>;
    final breakdown = row['calculation_breakdown'] as Map<String, dynamic>;
    return AppraisalRecord(
      appraisalId: row['appraisal_id'] as String,
      itemId: row['item_id'] as String?,
      deviceName: deviceDisplayName(
        item['brand'] as String?,
        item['model'] as String?,
        item['capacity'] as String?,
      ),
      status: row['appraisal_status'] as String,
      estimatedPrice: (row['estimated_price'] as num?)?.toDouble(),
      finalPrice: (row['final_price'] as num?)?.toDouble(),
      referencePrice: (row['reference_price'] as num).toDouble(),
      grade: row['grade'] as String?,
      factor: (breakdown['factor'] as num?)?.toDouble(),
      ruleVersion: (row['rule_version'] as num).toInt(),
      appraisedAt: DateTime.parse(row['appraised_at'] as String).toLocal(),
      adminNote: row['admin_note'] as String?,
      conditionAnswers:
          (row['condition_answers'] as Map<String, dynamic>?) ?? const {},
      calculationBreakdown: breakdown,
    );
  }

  factory AppraisalRecord.fromPreview(
    AppraisalSubmission submission,
    Map<String, dynamic> quote,
  ) {
    final breakdown = quote['calculation_breakdown'] as Map<String, dynamic>;
    return AppraisalRecord(
      appraisalId: '',
      deviceName: submission.device.displayName,
      status: 'preview',
      estimatedPrice: (quote['estimated_price'] as num).toDouble(),
      finalPrice: null,
      referencePrice: (quote['reference_price'] as num).toDouble(),
      grade: quote['grade'] as String,
      factor: (breakdown['factor'] as num).toDouble(),
      ruleVersion: (quote['rule_version'] as num).toInt(),
      appraisedAt: DateTime.now(),
      adminNote: null,
      conditionAnswers: {
        ...quote['condition_answers'] as Map<String, dynamic>,
        'battery_health_pct': ?submission.answers.batteryHealthPct,
      },
      calculationBreakdown: breakdown,
    );
  }
}

class AppraisalAdjustment {
  const AppraisalAdjustment(this.label, this.factor);

  final String label;
  final double factor;

  int get discountPercent => ((1 - factor) * 100).round();
}

String _conditionName(Object? value) => switch (value) {
  'minor_scratches' => 'Light scratches',
  'heavy_scratches' => 'Heavy scratches',
  'not_working' => 'Not working',
  'reduced' => 'Reduced capacity',
  'weak' => 'Weak',
  'dented' => 'Dented',
  'cracked' => 'Cracked',
  _ => value?.toString() ?? 'Condition',
};

String _issueName(String value) => switch (value) {
  'swollen_battery' => 'Swollen battery',
  'liquid_damage' => 'Liquid damage',
  'no_power' => 'Does not power on',
  'non_genuine_parts' => 'Missing / non-genuine parts',
  'rooted' => 'Rooted / jailbroken',
  _ => value,
};
