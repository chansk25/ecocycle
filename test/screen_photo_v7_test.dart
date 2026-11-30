import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ecocycle/src/services/screen_photo_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final metadata =
      jsonDecode(File('assets/models/screen_v7.json').readAsStringSync())
          as Map<String, dynamic>;
  final thresholds = metadata['thresholds'] as Map<String, dynamic>;

  String outcome({
    double cracked = 0,
    double scratches = 0,
    double display = 0,
  }) => screenVerdictFromScores({
    'cracked': cracked,
    'scratches': scratches,
    'display_fault': display,
  }, thresholds).prediction;

  test('bundled v7 model matches its metadata', () {
    final model = File('assets/models/screen_v7.tflite').readAsBytesSync();
    expect(sha256.convert(model).toString(), metadata['model_sha256']);
    expect(metadata['input_size'], 384);
    expect(metadata['scores'], ['cracked', 'display_fault', 'scratches']);
    expect(
      (metadata['model_version'] as String).length,
      lessThanOrEqualTo(100),
    );
  });

  test('phones and tablets both use the v7 model', () {
    expect(screenPhotoModelAsset('Smartphone'), 'assets/models/screen_v7');
    expect(screenPhotoModelAsset(' tablet '), 'assets/models/screen_v7');
    expect(screenPhotoModelAsset('Laptop'), isNull);
  });

  test('scores map to the outcomes the app and database already accept', () {
    // A crack outranks everything else in the photo.
    expect(outcome(cracked: .9, scratches: .9, display: .9), 'cracked');
    expect(outcome(cracked: .5449), 'cracked');
    expect(outcome(cracked: .54, scratches: .7), 'scratches');
    // A clearly low crack score, and nothing else, is the only clear result.
    expect(outcome(cracked: .02), 'no_obvious_crack');
    expect(outcome(cracked: .0999), 'no_obvious_crack');
    // Between the two limits the check stays undecided.
    expect(outcome(cracked: .1), 'inconclusive');
    expect(outcome(cracked: .4), 'inconclusive');
    for (final cracked in [0.0, .05, .3, .6, 1.0]) {
      for (final scratches in [0.0, .6]) {
        for (final display in [0.0, .6]) {
          expect(
            outcome(cracked: cracked, scratches: scratches, display: display),
            isIn(['cracked', 'scratches', 'no_obvious_crack', 'inconclusive']),
          );
        }
      }
    }
  });

  test('a display fault is never an outcome and never reads as clear', () {
    final verdict = screenVerdictFromScores({
      'cracked': .02,
      'scratches': .01,
      'display_fault': .9,
    }, thresholds);
    expect(verdict.prediction, 'inconclusive');
    expect(verdict.reason, contains('screen off'));
    // It does not hide a crack that is also present.
    expect(outcome(cracked: .8, display: .9), 'cracked');
  });

  test('confidence stays within the range the database accepts', () {
    for (final cracked in [0.0, .05, .3, .6, 1.0]) {
      final verdict = screenVerdictFromScores({
        'cracked': cracked,
        'scratches': 0,
        'display_fault': 0,
      }, thresholds);
      expect(verdict.confidence, inInclusiveRange(0, 1));
    }
    expect(
      screenVerdictFromScores({'cracked': .02}, thresholds).confidence,
      closeTo(.98, 1e-9),
    );
  });

  test('missing limits fail safe: nothing is flagged or called clear', () {
    expect(
      screenVerdictFromScores({
        'cracked': .99,
        'scratches': .99,
        'display_fault': 0,
      }, const {}).prediction,
      'inconclusive',
    );
    expect(
      screenVerdictFromScores({'cracked': 0}, const {}).prediction,
      'inconclusive',
    );
  });
}
