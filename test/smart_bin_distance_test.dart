import 'package:ecocycle/src/services/smart_bin_distance.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test(
    'distance is measured in kilometres without rounding the calculation',
    () {
      const origin = LatLng(0, 0);
      expect(smartBinDistanceKm(origin, 0, .01), closeTo(1.113195, .00001));
      expect(smartBinDistanceKm(origin, 0, 0), 0);
    },
  );
  test(
    'missing or invalid coordinates never produce a fabricated distance',
    () {
      expect(smartBinDistanceKm(null, 2.5, 102.8), isNull);
      expect(smartBinDistanceKm(const LatLng(2.5, 102.8), 91, 0), isNull);
      expect(
        smartBinDistanceKm(const LatLng(2.5, 102.8), 0, double.nan),
        isNull,
      );
      for (final pair in [
        (null, 102.8),
        (2.5, null),
        (91.0, 0.0),
        (0.0, 181.0),
        (double.nan, 0.0),
        (0.0, double.infinity),
      ]) {
        expect(validMapCoordinates(pair.$1, pair.$2), isFalse);
      }
    },
  );
  test('small distances are not displayed as zero', () {
    expect(formatSmartBinDistance(0), '0.0 km');
    expect(formatSmartBinDistance(.025), '<0.1 km');
    expect(formatSmartBinDistance(1.249), '1.2 km');
  });
}
