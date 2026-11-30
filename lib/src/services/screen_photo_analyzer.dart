import 'dart:typed_data';

import '../models/screen_photo_check.dart';
import 'screen_photo_analyzer_stub.dart'
    if (dart.library.io) 'screen_photo_analyzer_native.dart'
    as platform;

/// One model serves phones and tablets. The earlier per-device models
/// (`surface_phone`, `surface_tablet`) remain in assets/models and are still
/// readable by the analyzer; pointing a category back at one restores it.
String? screenPhotoModelAsset(String category) =>
    switch (category.trim().toLowerCase()) {
      'smartphone' || 'tablet' => 'assets/models/screen_v7',
      _ => null,
    };

/// The outcome of a screen photo, before it is attached to a photo and model.
typedef ScreenPhotoVerdict = ({
  String prediction,
  String reason,
  double confidence,
});

/// Turns the v7 model's three independent scores into the app's outcomes.
///
/// The model scores cracked glass, a display fault and scratches separately.
/// The app reports cracks first, then scratches. A display fault is never an
/// outcome of its own: it only stops the photo from being called clear,
/// because lines on a lit panel hide the state of the glass.
ScreenPhotoVerdict screenVerdictFromScores(
  Map<String, double> scores,
  Map<String, dynamic> thresholds,
) {
  double limit(String name, double fallback) =>
      (thresholds[name] as num?)?.toDouble() ?? fallback;
  final cracked = scores['cracked'] ?? 0;
  final scratches = scores['scratches'] ?? 0;
  final display = scores['display_fault'] ?? 0;
  if (cracked >= limit('cracked', 1)) {
    return (
      prediction: 'cracked',
      confidence: cracked,
      reason:
          'Lines in the photo may be cracks, scratches or marks on a screen protector. '
          'Check the glass before choosing your answer.',
    );
  }
  if (scratches >= limit('scratches', 1)) {
    return (
      prediction: 'scratches',
      confidence: scratches,
      reason:
          'The photo shows possible scratches. The questionnaire determines the scratch grade.',
    );
  }
  if (display >= limit('display_fault', 1)) {
    return (
      prediction: 'inconclusive',
      confidence: cracked,
      reason:
          'Lines or patches on the lit display make the glass hard to judge. '
          'Retake the photo with the screen off, or continue with your answers.',
    );
  }
  // Only a clearly low crack score counts as clear; the band between the
  // two limits stays undecided.
  if (cracked < limit('clear', 0)) {
    return (
      prediction: 'no_obvious_crack',
      confidence: 1 - cracked,
      reason:
          'No obvious crack was detected in this photo. This does not confirm '
          'the absence of damage or that the display works.',
    );
  }
  return (
    prediction: 'inconclusive',
    confidence: cracked,
    reason:
        'This experimental check cannot confirm the screen condition from this '
        'photo. Retake a clear front view or continue with your answers.',
  );
}

abstract class ScreenPhotoAnalyzer {
  Future<ScreenPhotoResult> analyze(Uint8List jpeg, {required String category});
}

ScreenPhotoAnalyzer createScreenPhotoAnalyzer() => platform.createAnalyzer();
