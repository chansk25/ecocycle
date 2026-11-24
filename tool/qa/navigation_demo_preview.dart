// Standalone presentation preview using the production navigation screen.
// Fictional destination label; sample Segamat coordinates; no login or database.
import 'dart:async';

import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_navigation_page.dart';
import 'package:ecocycle/src/services/smart_bin_position_source.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

void main() => runApp(const _Preview());

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final gps = _PreviewGps();
  bool get browserGps => Uri.base.queryParameters['gps'] == 'browser';
  @override
  void dispose() {
    gps.events.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: browserGps
        ? 'EcoCycle · Browser GPS test (simulated)'
        : 'EcoCycle · Navigation demo preview',
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: Uri.base.queryParameters['theme'] == 'dark'
        ? ThemeMode.dark
        : ThemeMode.light,
    home: SmartBinNavigationPage(
      bin: SmartBinRecord(
        id: Uri.base.queryParameters['id'] ?? 'presentation-preview',
        binCode: Uri.base.queryParameters['binCode'] ?? 'PREVIEW',
        name: 'Presentation sample',
        locationName:
            Uri.base.queryParameters['locationName'] ??
            'Bukit Siput · Sample destination',
        address:
            Uri.base.queryParameters['address'] ??
            'Presentation preview, Segamat',
        latitude: _destinationCoordinate('lat', 2.50, 90),
        longitude: _destinationCoordinate('lon', 102.886, 180),
        fillLevel: 20,
        status: 'normal',
        sensorBattery: 0,
      ),
      // Browser tests deliberately use the production Geolocator adapter.
      // No JS geolocation replacement or NavigationDemoPlayer is involved.
      positionSource: browserGps ? const DeviceSmartBinPositionSource() : gps,
      showMockGpsDemo: Uri.base.queryParameters['legacy'] != '1',
      autoStartNavigation:
          browserGps &&
          (Uri.base.queryParameters['autoStart'] == '1' ||
              Uri.base.queryParameters['legacy'] == '1'),
    ),
  );

  double _destinationCoordinate(String key, double fallback, double limit) {
    final value = double.tryParse(Uri.base.queryParameters[key] ?? '');
    return value != null && value.isFinite && value.abs() <= limit
        ? value
        : fallback;
  }
}

class _PreviewGps implements SmartBinPositionSource {
  final events = StreamController<PositionSample>.broadcast();
  @override
  Future<PositionSample> current() async => PositionSample(
    point: const LatLng(2.46862, 102.90533),
    accuracyMeters: 8,
    sampledAt: DateTime.now(),
  );
  @override
  Stream<PositionSample> updates() => events.stream;
}
