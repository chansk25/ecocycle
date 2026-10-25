// Test-only entry point. Real auth and backend, simulated device GPS.
// Never use this entry point for a production build.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:ecocycle/src/app.dart';
import 'package:ecocycle/src/config/supabase_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kDebugMode) throw StateError('QA GPS is debug-only.');
  GeolocatorPlatform.instance = _QaGps();
  await Supabase.initialize(
    url: SupabaseConfig.url,
    publishableKey: SupabaseConfig.publishableKey,
  );
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: Banner(
        message: 'QA SIMULATED GPS',
        location: BannerLocation.topEnd,
        color: Colors.orange,
        child: EcoCycleApp(),
      ),
    ),
  );
}

class _QaGps extends GeolocatorPlatform {
  int _sampleIndex = 0;

  Position _sample() => Position(
    // Synthetic test route remains outside the real 200 m arrival radius.
    latitude: 1.86580 + ((_sampleIndex++ % 20) * 0.00004),
    longitude: 102.94622,
    timestamp: DateTime.now(),
    accuracy: 5,
    altitude: 0,
    altitudeAccuracy: 1,
    heading: 0,
    headingAccuracy: 1,
    speed: 0.7,
    speedAccuracy: 0.1,
    isMocked: true,
  );

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.always;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.always;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async => _sample();

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      Stream.periodic(const Duration(seconds: 6), (_) => _sample());
}
