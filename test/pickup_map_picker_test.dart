import 'package:ecocycle/src/screens/customer/pickup_map_picker.dart';
import 'package:ecocycle/src/services/reverse_geocoding_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

class FakeReverseGeocoder implements ReverseGeocodingService {
  FakeReverseGeocoder({this.address, this.fail = false});

  final String? address;
  final bool fail;
  LatLng? requestedPoint;

  @override
  Future<String?> addressAt(LatLng point) async {
    requestedPoint = point;
    if (fail) throw StateError('Offline');
    return address;
  }
}

Future<PickupMapSelection?> choosePoint(
  WidgetTester tester,
  FakeReverseGeocoder geocoder,
) async {
  PickupMapSelection? selection;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selection = await Navigator.of(context).push<PickupMapSelection>(
                MaterialPageRoute(
                  builder: (_) => PickupMapPicker(
                    initialPoint: const LatLng(1.86898, 102.94622),
                    geocoder: geocoder,
                  ),
                ),
              );
            },
            child: const Text('Open map'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open map'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Use this point'));
  await tester.pumpAndSettle();
  return selection;
}

void main() {
  testWidgets(
    'Map selection returns a suggested street address and exact pin',
    (tester) async {
      final geocoder = FakeReverseGeocoder(
        address: '33 Jalan S/J 12, Taman Setia Jaya, Johor',
      );
      final selection = await choosePoint(tester, geocoder);
      expect(selection?.point.latitude, 1.86898);
      expect(selection?.point.longitude, 102.94622);
      expect(
        selection?.suggestedAddress,
        '33 Jalan S/J 12, Taman Setia Jaya, Johor',
      );
      expect(selection?.lookupFailed, false);
      expect(geocoder.requestedPoint, selection?.point);
    },
  );

  testWidgets('Address lookup failure keeps the selected map pin', (
    tester,
  ) async {
    final selection = await choosePoint(
      tester,
      FakeReverseGeocoder(fail: true),
    );
    expect(selection?.point.latitude, 1.86898);
    expect(selection?.suggestedAddress, isNull);
    expect(selection?.lookupFailed, true);
    expect(selection?.lookupWarning, contains('temporarily unavailable'));
    expect(selection?.lookupWarning, isNot(contains('No mapped address')));
  });

  testWidgets('A valid no-address result is distinct from a service failure', (
    tester,
  ) async {
    final selection = await choosePoint(tester, FakeReverseGeocoder());
    expect(selection?.lookupFailed, false);
    expect(selection?.lookupWarning, contains('No mapped address'));
    expect(selection?.point.latitude, 1.86898);
  });
}
