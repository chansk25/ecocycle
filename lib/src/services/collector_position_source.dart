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
        kIsWeb ? 'Open this site’s permissions in your browser, allow Location, then try again.' : 'Location access is blocked. Enable it in app settings.',
      );
    }
    if (permission == LocationPermission.denied) {
      throw const PositionSourceException(
        kIsWeb ? 'Open this site’s permissions in your browser, allow Location, then try again.' : 'Location permission is needed to begin a tracked pickup.',
      );
    }
  }

  @override
  Future<PositionSample> current() async {
    await _ensurePermission();
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.best,
        timeLimit: Duration(seconds: 20),
      ),
    );
    return _sample(position);
  }

  // A sample every 5 s with no distance filter: every reading is kept and
  // uploaded in batches, so the trip history has no gaps.
  @override
  Stream<PositionSample> updates() {
    final LocationSettings settings = kIsWeb
        ? const LocationSettings(accuracy: LocationAccuracy.best)
        : switch (defaultTargetPlatform) {
            TargetPlatform.android => AndroidSettings(
              accuracy: LocationAccuracy.best,
              distanceFilter: 0,
              intervalDuration: const Duration(seconds: 5),
              foregroundNotificationConfig: const ForegroundNotificationConfig(
                notificationTitle: 'EcoCycle pickup in progress',
                notificationText:
                    'Sharing your location with the assigned customer.',
              ),
            ),
            TargetPlatform.iOS || TargetPlatform.macOS => AppleSettings(
              accuracy: LocationAccuracy.bestForNavigation,
              distanceFilter: 0,
              activityType: ActivityType.automotiveNavigation,
              pauseLocationUpdatesAutomatically: false,
            ),
            _ => const LocationSettings(accuracy: LocationAccuracy.best),
          };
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
