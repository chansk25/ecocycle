import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../models/screen_photo_check.dart';
import 'screen_photo_analyzer.dart';
import 'screen_photo_quality.dart';

ScreenPhotoAnalyzer createAnalyzer() => _MobileScreenPhotoAnalyzer();

class _MobileScreenPhotoAnalyzer implements ScreenPhotoAnalyzer {
  @override
  Future<ScreenPhotoResult> analyze(
    Uint8List jpeg, {
    required String category,
  }) async {
    final hash = sha256.convert(jpeg).toString();
    ScreenPhotoResult unavailable(String reason) => ScreenPhotoResult(
      prediction: 'inconclusive',
      modelVersion: 'unavailable',
      imageSha256: hash,
      reason: reason,
    );
    if (!Platform.isAndroid) {
      return unavailable(
        'Screen photo checks are available in the Android app. '
        'The estimate will use your answers.',
      );
    }
    final asset = screenPhotoModelAsset(category);
    if (asset == null) {
      return unavailable(
        'This device category has no screen model. Your answers will be used.',
      );
    }
    try {
      final surface = await _runModel(jpeg, asset, '$asset.json');
      // The earlier phone crack detector can resolve an uncertain score from
      // the earlier phone surface model. Quality and glare rejections carry no
      // score and never enter this fallback. The v7 model does not use it.
      if (asset == 'assets/models/surface_phone' &&
          surface.prediction == 'inconclusive' &&
          surface.confidence != null) {
        try {
          final crack = await _runModel(
            jpeg,
            'assets/models/screen_damage',
            'assets/models/screen_damage_metadata.json',
          );
          if (crack.prediction == 'cracked') return crack;
        } catch (_) {
          return surface;
        }
      }
      return surface;
    } catch (_) {
      return unavailable(
        'The photo check could not finish. Retake the photo or '
        'continue with an estimate based on your answers.',
      );
    }
  }
}

Future<ScreenPhotoResult> _runModel(
  Uint8List jpeg,
  String asset,
  String metadataPath,
) async {
  final metadata =
      jsonDecode(await rootBundle.loadString(metadataPath))
          as Map<String, dynamic>;
  final model = await rootBundle.load('$asset.tflite');
  return compute(_inferPhoto, (
    jpeg,
    model.buffer.asUint8List(model.offsetInBytes, model.lengthInBytes),
    metadata,
  ));
}

// Decoding and inference stay off the UI isolate. The interpreter is owned and
// closed in this isolate, including failures. No image is sent to an AI API.
ScreenPhotoResult _inferPhoto(
  (Uint8List, Uint8List, Map<String, dynamic>) job,
) {
  final (jpeg, model, metadata) = job;
  final hash = sha256.convert(jpeg).toString();
  final version = metadata['model_version'] as String;
  if (metadata['model_sha256'] case final String expectedHash) {
    if (sha256.convert(model).toString() != expectedHash) {
      throw StateError('Screen model metadata does not match the model.');
    }
  }
  ScreenPhotoResult result(String prediction, String reason, [double? score]) =>
      ScreenPhotoResult(
        prediction: prediction,
        confidence: score,
        modelVersion: version,
        imageSha256: hash,
        reason: reason,
      );
  final source = img.decodeImage(jpeg);
  if (source == null || source.width < 256 || source.height < 256) {
    return result(
      'inconclusive',
      'Use a clear front photo at least 256 pixels '
          'on each side. Keep the entire screen in the frame.',
    );
  }
  // Each model states its own input size; the earlier ones use 224.
  final size = (metadata['input_size'] as num?)?.toInt() ?? 224;
  final scoreNames = (metadata['scores'] as List?)?.cast<String>();
  final sized = img.copyResize(
    img.bakeOrientation(source),
    width: size,
    height: size,
    // The v7 model was trained on smoothly reduced photos. Averaging keeps a
    // hairline crack from dropping out when a large photo is shrunk.
    interpolation: scoreNames == null
        ? img.Interpolation.linear
        : img.Interpolation.average,
  );
  var sum = 0.0;
  var sumSquares = 0.0;
  var clipped = 0;
  final input = Float32List(size * size * 3);
  var offset = 0;
  for (final pixel in sized) {
    input[offset++] = pixel.r.toDouble();
    input[offset++] = pixel.g.toDouble();
    input[offset++] = pixel.b.toDouble();
    final gray = (pixel.r + pixel.g + pixel.b) / 3;
    sum += gray;
    sumSquares += gray * gray;
    if (gray > 248 || gray < 7) clipped++;
  }
  final count = size * size;
  final variance = sumSquares / count - (sum / count) * (sum / count);
  if (variance < 100 || clipped / count > 0.92) {
    return result(
      'inconclusive',
      'The photo has too little visible detail. '
          'Try even lighting and avoid glare or a very dark image.',
    );
  }
  final labels = scoreNames ?? (metadata['labels'] as List).cast<String>();
  final thresholds = metadata['thresholds'] as Map<String, dynamic>;
  final interpreter = Interpreter.fromBuffer(
    model,
    options: InterpreterOptions()..threads = 2,
  );
  try {
    final output = [List<double>.filled(labels.length, 0)];
    interpreter.run(input.buffer, output);
    final probabilities = output.single;
    if (probabilities.any((p) => !p.isFinite || p < -0.00001 || p > 1.00001)) {
      return result(
        'inconclusive',
        'The photo check returned an invalid result. '
            'Please retry or continue with your answers.',
      );
    }
    if (scoreNames != null) {
      // v7: three independent scores rather than one label out of four.
      final verdict = screenVerdictFromScores({
        for (var i = 0; i < scoreNames.length; i++)
          scoreNames[i]: probabilities[i].clamp(0.0, 1.0),
      }, thresholds);
      return result(verdict.prediction, verdict.reason, verdict.confidence);
    }
    var best = 0;
    for (var i = 1; i < probabilities.length; i++) {
      if (probabilities[i] > probabilities[best]) best = i;
    }
    final prediction = labels[best];
    final score = probabilities[best].clamp(0.0, 1.0);
    if (!score.isFinite ||
        prediction == 'not_screen' ||
        score < ((thresholds[prediction] as num?)?.toDouble() ?? 1)) {
      return result(
        'inconclusive',
        'This experimental check cannot confirm the screen condition from this '
            'photo. Retake a clear front view or continue with your answers.',
        score.isFinite ? score : null,
      );
    }
    if ((prediction == 'cracked' || prediction == 'scratches') &&
        hasScreenGlare(sized)) {
      return result(
        'inconclusive',
        'A bright reflection obscures the screen. Scratches and cracks can look alike. '
            'Retake the photo without flash or use your own screen assessment.',
      );
    }
    return result(
      prediction,
      prediction == 'scratches'
          ? 'The photo shows possible scratches. The questionnaire determines the scratch grade.'
          : prediction == 'cracked'
          ? 'Lines in the photo may be cracks, scratches or marks on a screen protector. '
                'Check the glass before choosing your answer.'
          : 'No obvious crack was detected in this photo. This does not confirm '
                'the absence of damage or that the display works.',
      score,
    );
  } finally {
    interpreter.close();
  }
}
