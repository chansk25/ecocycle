import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../models/pickup_tracking_data.dart';

abstract class CollectorPositionSource {
  Future<PositionSample> current();
  Stream<PositionSample> updates();
}

class DeviceCollectorPositionSource implements CollectorPositionSource {
  const DeviceCollectorPositionSource();

  Future<void> _ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const PositionSourceException(
        'Turn on device Location to share your pickup position.',
      );
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw const PositionSourceException(
        'Location access is blocked. Enable it in app settings.',
      );
    }
    if (permission == LocationPermission.denied) {
      throw const PositionSourceException(
        'Location permission is needed to begin a tracked pickup.',
      );
    }
  }

  @override
  Future<PositionSample> current() async {
    await _ensurePermission();
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 20),
      ),
    );
    return _sample(position);
  }

  @override
  Stream<PositionSample> updates() {
    final LocationSettings settings =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 0,
            intervalDuration: const Duration(seconds: 10),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationTitle: 'EcoCycle pickup in progress',
              notificationText:
                  'Sharing your location with the assigned customer.',
            ),
          )
        : const LocationSettings(accuracy: LocationAccuracy.high);
    return Geolocator.getPositionStream(
      locationSettings: settings,
    ).map(_sample);
  }

  PositionSample _sample(Position position) {
    if (position.isMocked && !kDebugMode) {
      throw const PositionSourceException(
        'Mock location detected. Turn off simulated GPS to track a pickup.',
      );
    }
    return PositionSample(
      point: LatLng(position.latitude, position.longitude),
      accuracyMeters: position.accuracy,
      sampledAt: position.timestamp,
    );
  }
}

class PositionSourceException implements Exception {
  const PositionSourceException(this.message);
  final String message;
}
