import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/app_models.dart';
import 'smart_bin_distance.dart';
import 'mock_gps_bridge_stub.dart'
    if (dart.library.js_interop) 'mock_gps_bridge_web.dart'
    as bridge;

/// Transient presentation status, never a persisted GPS/business record.
class MockGpsDemoState {
  const MockGpsDemoState({
    required this.session,
    required this.binId,
    required this.playing,
    required this.finished,
    required this.progress,
    required this.speedKmh,
    required this.multiplier,
    this.point,
  });
  final int session;
  final String binId;
  final bool playing, finished;
  final double progress, speedKmh;
  final int multiplier;
  final LatLng? point;
}

abstract class MockGpsDemoLauncher {
  const MockGpsDemoLauncher();
  bool get supported;
  bool get connected => false;
  MockGpsDemoState? get state => null;
  Future<void> open({required SmartBinRecord bin, required LatLng start});
  Future<void> control(String action, {double? speedKmh, int? multiplier}) =>
      Future.error(
        const MockGpsDemoException(
          'Open EcoCycle in the mock GPS browser first.',
        ),
      );
}

class MockGpsDemoException implements Exception {
  const MockGpsDemoException(this.message);
  final String message;
}

Map<String, Object> mockGpsDemoRequest({
  required SmartBinRecord bin,
  required LatLng start,
}) {
  if (!validMapCoordinates(start.latitude, start.longitude) ||
      !validMapCoordinates(bin.latitude, bin.longitude)) {
    throw const MockGpsDemoException(
      'Choose a valid starting point and Smart Bin location.',
    );
  }
  return {
    'version': 1,
    'start': [start.latitude, start.longitude],
    'bin': {
      'id': bin.id,
      'binCode': bin.binCode,
      'locationName': bin.locationName,
      'address': bin.address,
      'latitude': bin.latitude,
      'longitude': bin.longitude,
    },
  };
}

class BrowserMockGpsDemoLauncher extends MockGpsDemoLauncher {
  const BrowserMockGpsDemoLauncher({this.openLink = _openDemoLink});
  final Future<bool> Function(Uri) openLink;
  @override
  bool get supported => kIsWeb;
  @override
  bool get connected {
    try {
      return supported && bridge.connected;
    } catch (_) {
      return false;
    }
  }

  @override
  MockGpsDemoState? get state {
    if (!connected) return null;
    try {
      final data = jsonDecode(bridge.stateJson) as Map<String, dynamic>;
      final bin = data['selectedBin'];
      if (data['ready'] != true || bin is! Map || bin['id'] is! String) {
        return null;
      }
      final point = data['point'];
      return MockGpsDemoState(
        session: (data['session'] as num).toInt(),
        binId: bin['id'] as String,
        playing: data['playing'] == true,
        finished: data['finished'] == true,
        progress: (data['progress'] as num).toDouble().clamp(0, 1),
        speedKmh: (data['speedKmh'] as num).toDouble(),
        multiplier: (data['multiplier'] as num).toInt(),
        point: point is List && point.length == 2
            ? LatLng((point[0] as num).toDouble(), (point[1] as num).toDouble())
            : null,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> open({
    required SmartBinRecord bin,
    required LatLng start,
  }) async {
    if (!connected) {
      if (!await openLink(mockGpsDemoLink(bin: bin, start: start))) {
        throw const MockGpsDemoException(
          'Could not open the demo link. Run the one-time Mock GPS link setup on this laptop.',
        );
      }
      return;
    }
    await _request('prepare', {
      'request': mockGpsDemoRequest(bin: bin, start: start),
    });
  }

  @override
  Future<void> control(String action, {double? speedKmh, int? multiplier}) =>
      _request(action, {'speedKmh': ?speedKmh, 'multiplier': ?multiplier});
  Future<void> _request(String action, Map<String, Object> payload) async {
    if (!connected) {
      throw const MockGpsDemoException(
        'Open the Mock GPS companion, paste your EcoCycle app address, and use EcoCycle in that browser. The demo then runs here in the app.',
      );
    }
    try {
      await bridge.request(action, jsonEncode(payload));
    } catch (error) {
      throw MockGpsDemoException(
        'Mock GPS could not complete the action: $error',
      );
    }
  }
}

Uri mockGpsDemoLink({required SmartBinRecord bin, required LatLng start}) {
  final data = base64UrlEncode(
    utf8.encode(jsonEncode(mockGpsDemoRequest(bin: bin, start: start))),
  ).replaceAll('=', '');
  return Uri(
    scheme: 'ecocycle-mock-gps',
    host: 'demo',
    queryParameters: {'data': data},
  );
}

Future<bool> _openDemoLink(Uri url) => launchUrl(
  url,
  mode: LaunchMode.externalApplication,
  webOnlyWindowName: '_self',
);
