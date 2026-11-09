import 'package:ecocycle/src/services/smart_bin_position_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter.baseflow.com/geolocator');
  const source = DeviceSmartBinPositionSource();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var enabled = true, permission = 2, requestedPermission = 2;
  final calls = <String>[];
  late Map<String, Object> reading;
  setUp(() {
    enabled = true;
    permission = 2;
    requestedPermission = 2;
    calls.clear();
    reading = {
      'latitude': 2.51,
      'longitude': 102.81,
      'accuracy': 8.0,
      'timestamp': DateTime.utc(2026, 11, 8).millisecondsSinceEpoch,
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'isLocationServiceEnabled' => enabled,
        'checkPermission' => permission,
        'requestPermission' => requestedPermission,
        'getCurrentPosition' => reading,
        _ => null,
      };
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test('location disabled stops before requesting permission or GPS', () async {
    enabled = false;
    await expectLater(
      source.current(),
      throwsA(isA<SmartBinLocationException>()),
    );
    expect(calls, ['isLocationServiceEnabled']);
  });
  for (final code in [0, 1]) {
    test('denied permission $code never reads position', () async {
      permission = code;
      requestedPermission = code;
      await expectLater(
        source.current(),
        throwsA(isA<SmartBinLocationException>()),
      );
      expect(calls.contains('getCurrentPosition'), isFalse);
      expect(calls.contains('requestPermission'), code == 0);
    });
  }
  test(
    'permission grant returns device coordinates and reported accuracy',
    () async {
      permission = 0;
      final sample = await source.current();
      expect(sample.point.latitude, 2.51);
      expect(sample.point.longitude, 102.81);
      expect(sample.accuracyMeters, 8);
      expect(calls, [
        'isLocationServiceEnabled',
        'checkPermission',
        'requestPermission',
        'getCurrentPosition',
      ]);
    },
  );
  test('missing accuracy is unknown, not perfectly accurate GPS', () async {
    reading.remove('accuracy');
    final sample = await source.current();
    expect(sample.accuracyMeters.isInfinite, isTrue);
  });
  test('invalid device coordinates never reach the map', () async {
    reading['latitude'] = 91.0;
    await expectLater(
      source.current(),
      throwsA(isA<SmartBinLocationException>()),
    );
  });
}
