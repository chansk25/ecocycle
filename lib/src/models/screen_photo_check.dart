/// Client-reported photo evidence; prices are calculated from the confirmed grade.
class ScreenPhotoResult {
  const ScreenPhotoResult({
    required this.prediction,
    required this.modelVersion,
    required this.imageSha256,
    required this.reason,
    this.confidence,
  });

  final String prediction;
  final String modelVersion;
  final String imageSha256;
  final String reason;
  final double? confidence;

  String screenForPricing(String declared) {
    if (prediction != 'scratches') return declared;
    return switch (declared) {
      'flawless' => 'minor_scratches',
      'cracked' => 'heavy_scratches',
      _ => declared,
    };
  }

  String consistencyWith(String screen) {
    if (prediction == 'inconclusive') return 'inconclusive';
    // A photo cannot establish whether the display/touch electronics work.
    if (screen == 'not_working') return 'not_applicable';
    if (prediction == 'scratches') {
      return screen == 'minor_scratches' || screen == 'heavy_scratches'
          ? 'consistent'
          : 'possible_mismatch';
    }
    final declaredCracked = screen == 'cracked';
    return declaredCracked == (prediction == 'cracked')
        ? 'consistent'
        : 'possible_mismatch';
  }

  String get title => photoCheckTitle(prediction, modelVersion, reason);
}

String photoCheckTitle(Object? prediction, Object? version, Object? reason) {
  if (version == 'unavailable') {
    final detail = reason?.toString() ?? '';
    if (detail.contains('Android') || detail.contains('Tablet')) {
      return 'AI check not run on this device';
    }
    return 'AI check unavailable';
  }
  return switch (prediction) {
    'scratches' => 'Visible screen scratches',
    'cracked' => 'Possible visible screen cracks',
    'no_obvious_crack' => 'No obvious crack detected',
    _ => 'Photo check inconclusive',
  };
}

class AppraisalImageCheck {
  const AppraisalImageCheck({
    required this.result,
    required this.declaredScreenCondition,
    required this.confirmedScreenCondition,
    required this.userDecision,
  });

  final ScreenPhotoResult result;
  final String declaredScreenCondition;
  final String confirmedScreenCondition;
  final String userDecision;

  Map<String, dynamic> toJson() => {
    'prediction': result.prediction,
    'confidence': result.confidence,
    'model_version': result.modelVersion,
    'image_sha256': result.imageSha256,
    'reason': result.reason,
    'declared_screen_condition': declaredScreenCondition,
    'confirmed_screen_condition': confirmedScreenCondition,
    'consistency_status': result.consistencyWith(declaredScreenCondition),
    'user_decision': userDecision,
  };
}
