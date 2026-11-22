import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../models/pickup_tracking_data.dart' show PositionSample;
import 'smart_bin_distance.dart';

abstract class SmartBinPositionSource {
  Future<PositionSample> current();
  Stream<PositionSample> updates();
}

/// Foreground navigation only. Readings are never saved to Supabase or shared
/// through the collector's pickup tracking workflow.
class DeviceSmartBinPositionSource implements SmartBinPositionSource {
  const DeviceSmartBinPositionSource();

  @override
  Future<PositionSample> current() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const SmartBinLocationException(
        'Turn on device Location to navigate to the Smart Bin.',
      );
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw const SmartBinLocationException(
        'Location access is blocked. Allow location in your app or browser settings, then retry.',
      );
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.unableToDetermine) {
      throw const SmartBinLocationException(
        'Allow location access to navigate from your current position.',
      );
    }
    return smartBinPositionSample(
      await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          timeLimit: Duration(seconds: 20),
        ),
      ),
    );
  }

  @override
  Stream<PositionSample> updates() => Geolocator.getPositionStream(
    locationSettings: const LocationSettings(
      accuracy: LocationAccuracy.bestForNavigation,
      distanceFilter: 0,
    ),
  ).map(smartBinPositionSample);
}

/// The web plugin supplies the browser's accuracy but does not populate the
/// newer hasAccuracy flag. A positive finite web accuracy is still usable.
/// Its missing-accuracy fallback is zero, which must remain unknown here.
PositionSample smartBinPositionSample(
  Position position, {
  bool browser = kIsWeb,
}) {
  if (!validMapCoordinates(position.latitude, position.longitude)) {
    throw const SmartBinLocationException(
      'The device returned an invalid location. Retry location.',
    );
  }
  final accuracy = position.accuracy;
  final knownAccuracy =
      position.hasAccuracy || (browser && accuracy.isFinite && accuracy > 0);
  return PositionSample(
    point: LatLng(position.latitude, position.longitude),
    accuracyMeters: knownAccuracy && accuracy.isFinite && accuracy >= 0
        ? accuracy
        : double.infinity,
    sampledAt: position.timestamp,
  );
}

class SmartBinLocationException implements Exception {
  const SmartBinLocationException(this.message);
  final String message;
}
