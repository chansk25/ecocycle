import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/screen_photo_check.dart';
import 'screen_photo_analyzer.dart';

ScreenPhotoAnalyzer createAnalyzer() => _UnsupportedAnalyzer();

class _UnsupportedAnalyzer implements ScreenPhotoAnalyzer {
  @override
  Future<ScreenPhotoResult> analyze(
    Uint8List jpeg, {
    required String category,
  }) async => ScreenPhotoResult(
    prediction: 'inconclusive',
    modelVersion: 'unavailable',
    imageSha256: sha256.convert(jpeg).toString(),
    reason:
        'Screen photo checks are available in the Android app. '
        'The estimate will use your answers.',
  );
}
