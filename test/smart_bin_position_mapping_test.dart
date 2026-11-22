import 'package:ecocycle/src/services/smart_bin_position_source.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

Position browserPosition({double accuracy = 8, bool hasAccuracy = false}) =>
    Position(
      latitude: 2.51,
      longitude: 102.81,
      timestamp: DateTime.utc(2026, 11, 20),
      accuracy: accuracy,
      hasAccuracy: hasAccuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

void main() {
  test(
    'browser accuracy remains usable when the plugin leaves hasAccuracy false',
    () {
      final raw = browserPosition();
      expect(raw.hasAccuracy, false);
      final sample = smartBinPositionSample(raw, browser: true);
      expect(sample.accuracyMeters, 8);
      expect(sample.point.latitude, raw.latitude);
      expect(sample.point.longitude, raw.longitude);
      expect(sample.sampledAt, raw.timestamp);
    },
  );
  test('default mapping follows the runtime platform', () {
    final sample = smartBinPositionSample(browserPosition());
    expect(sample.accuracyMeters, kIsWeb ? 8 : double.infinity);
  });
  test('coarse browser readings preserve their actual uncertainty', () {
    for (final accuracy in [250.0, 900.0, 5000.0]) {
      expect(
        smartBinPositionSample(
          browserPosition(accuracy: accuracy),
          browser: true,
        ).accuracyMeters,
        accuracy,
      );
    }
  });
  test('missing web accuracy and invalid values never become precise GPS', () {
    for (final accuracy in [0.0, -1.0, double.nan, double.infinity]) {
      expect(
        smartBinPositionSample(
          browserPosition(accuracy: accuracy),
          browser: true,
        ).accuracyMeters.isInfinite,
        true,
      );
    }
  });
  test(
    'native missing accuracy stays unknown and explicit valid accuracy is retained',
    () {
      expect(
        smartBinPositionSample(
          browserPosition(),
          browser: false,
        ).accuracyMeters.isInfinite,
        true,
      );
      expect(
        smartBinPositionSample(
          browserPosition(hasAccuracy: true),
          browser: false,
        ).accuracyMeters,
        8,
      );
      expect(
        smartBinPositionSample(
          browserPosition(accuracy: 0, hasAccuracy: true),
          browser: false,
        ).accuracyMeters,
        0,
      );
      expect(
        smartBinPositionSample(
          browserPosition(accuracy: double.nan, hasAccuracy: true),
          browser: false,
        ).accuracyMeters.isInfinite,
        true,
      );
    },
  );
}
