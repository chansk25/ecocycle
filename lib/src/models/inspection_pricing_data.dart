import 'screen_photo_check.dart';

/// Server-calculated preview; the token binds the task, answers and rule snapshot.
class InspectionPricePreview {
  const InspectionPricePreview({
    required this.recommendedPrice,
    required this.previewToken,
    required this.category,
    required this.snapshot,
    required this.breakdown,
    required this.originalAnswers,
    this.originalEstimate,
  });
  final double recommendedPrice;
  final String previewToken;
  final String category;
  final Map<String, dynamic> snapshot;
  final Map<String, dynamic> breakdown;
  final Map<String, dynamic> originalAnswers;
  final double? originalEstimate;

  factory InspectionPricePreview.fromMap(Map<String, dynamic> row) =>
      InspectionPricePreview(
        recommendedPrice: (row['recommended_price'] as num).toDouble(),
        previewToken: row['preview_token'] as String,
        category: row['category'] as String,
        snapshot: Map<String, dynamic>.from(row['pricing_snapshot'] as Map),
        breakdown: Map<String, dynamic>.from(
          row['calculation_breakdown'] as Map,
        ),
        originalAnswers: Map<String, dynamic>.from(
          row['original_answers'] as Map? ?? {},
        ),
        originalEstimate: (row['original_estimate'] as num?)?.toDouble(),
      );
}

/// Advisory client-reported analysis, tied to the exact uploaded JPEG.
class InspectionPhotoCheck {
  const InspectionPhotoCheck({
    required this.result,
    required this.declaredScreen,
    required this.confirmedScreen,
    this.resolutionNote = '',
  });
  final ScreenPhotoResult result;
  final String declaredScreen;
  final String confirmedScreen;
  final String resolutionNote;
  String get consistency => result.consistencyWith(confirmedScreen);
  bool get needsExplanation => consistency != 'consistent';
  Map<String, dynamic> toJson() => {
    'prediction': result.prediction,
    'confidence': result.confidence,
    'model_version': result.modelVersion,
    'image_sha256': result.imageSha256,
    'reason': result.reason,
    'declared_screen_condition': declaredScreen,
    'confirmed_screen_condition': confirmedScreen,
    'resolution_note': resolutionNote.trim(),
  };
}

const inspectionConditionLabels = <String, String>{
  'unlocked': 'Account unlocked',
  'screen_condition': 'Screen',
  'body_condition': 'Body',
  'battery': 'Battery',
  'biometric_ok': 'Fingerprint / face unlock',
  'core_functions_ok': 'Sound, buttons and connectivity',
  'cameras_ok': 'Cameras',
  'issues': 'Other issues',
};

String inspectionConditionName(Object? value) {
  if (value is bool) return value ? 'Yes' : 'No';
  if (value is List) {
    return value.isEmpty
        ? 'None'
        : value.map(inspectionConditionName).join(', ');
  }
  return switch (value) {
    'flawless' => 'Flawless',
    'minor_scratches' => 'Light scratches',
    'heavy_scratches' => 'Heavy scratches',
    'cracked' => 'Cracked',
    'dented' => 'Dented',
    'not_working' => 'Not working',
    'healthy' => 'Healthy',
    'reduced' => 'Reduced capacity',
    'weak' => 'Weak',
    'swollen_battery' => 'Swollen battery',
    'liquid_damage' => 'Liquid damage',
    'no_power' => 'Does not power on',
    'non_genuine_parts' => 'Non-genuine parts',
    'rooted' => 'Rooted / jailbroken',
    _ => value?.toString() ?? 'Not recorded',
  };
}
