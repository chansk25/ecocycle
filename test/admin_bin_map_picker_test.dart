import 'dart:async';

import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/screens/admin/admin_smart_bin_editor.dart';
import 'package:ecocycle/src/services/bin_location_search_service.dart';
import 'package:ecocycle/src/services/reverse_geocoding_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'support/smart_bin_admin_fixtures.dart';
import 'support/smart_bin_fixtures.dart';
import 'support/smart_bin_navigation_fixtures.dart' show NavigationTiles;

const match = BinLocationMatch(
  point: LatLng(2.46862, 102.90533),
  label: 'Campus',
  address: 'Campus, Segamat, Johor',
);

class SearchLocations implements BinLocationSearchService {
  final queries = <String>[];
  List<BinLocationMatch> matches = [match];
  Object? error;
  Completer<List<BinLocationMatch>>? pending;
  @override
  Future<List<BinLocationMatch>> search(String query) async {
    queries.add(query);
    if (error != null) throw error!;
    return pending?.future ?? matches;
  }
}

class PinGeocoder implements ReverseGeocodingService {
  LatLng? point;
  String? address = 'Map address, Segamat';
  bool fail = false;
  @override
  Future<String?> addressAt(LatLng value) async {
    point = value;
    if (fail) {
      throw const AddressLookupException(
        'Address lookup is unavailable. Your pin is kept.',
      );
    }
    return address;
  }
}

Finder field(String label) => find.widgetWithText(TextFormField, label);
String value(WidgetTester t, String label) =>
    t.widget<TextFormField>(field(label)).controller!.text;
Future<void> search(WidgetTester t, [String query = 'Campus Segamat']) async {
  await t.enterText(find.byKey(const ValueKey('bin-location-search')), query);
  await t.testTextInput.receiveAction(TextInputAction.search);
  await t.pumpAndSettle();
}

Future<void> choose(WidgetTester t) async {
  await search(t);
  await t.tap(find.text('Campus'));
  await t.pumpAndSettle();
  await t.tap(find.text('Use this point'));
  await t.pumpAndSettle();
}

void main() {
  late MemorySmartBinAdminStore store;
  late SearchLocations locations;
  late PinGeocoder geocoder;
  setUp(() {
    store = MemorySmartBinAdminStore();
    locations = SearchLocations();
    geocoder = PinGeocoder();
  });
  tearDown(() async {
    await store.close();
  });
  Future<void> editor(
    WidgetTester t, {
    bool edit = false,
    bool narrow = false,
  }) async {
    await t.binding.setSurfaceSize(
      narrow ? const Size(390, 844) : const Size(1100, 950),
    );
    addTearDown(() async {
      await t.pumpWidget(const SizedBox());
      await t.binding.setSurfaceSize(null);
    });
    await t.pumpWidget(
      MaterialApp(
        theme: narrow ? AppTheme.dark : AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAdminBinEditor(
                context,
                store,
                record: edit
                    ? DisposalBin.fromMap(binRow(DateTime.now()))
                    : null,
                locationSearch: locations,
                geocoder: geocoder,
                tileProvider: NavigationTiles(),
              ),
              child: const Text('Open editor'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open editor'));
    await t.pumpAndSettle();
  }

  Future<void> map(WidgetTester t) async {
    final button = find.byKey(const ValueKey('bin-map-picker'));
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.text('Choose bin location'), findsOneWidget);
  }

  testWidgets(
    'registration search fills coordinates and address, and saves only on Save',
    (t) async {
      await editor(t);
      await t.enterText(field('Location name'), 'Campus bin');
      await map(t);
      await choose(t);
      expect(value(t, 'Latitude'), '2.46862');
      expect(value(t, 'Longitude'), '102.90533');
      expect(value(t, 'Address'), match.address);
      expect(geocoder.point, isNull);
      expect(store.writes, isEmpty);
      await t.ensureVisible(find.text('Save'));
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      expect(store.writes.single['latitude'], match.point.latitude);
      expect(store.writes.single['longitude'], match.point.longitude);
      expect(store.writes.single['code'], 'SB-0001');
      expect(store.writes.single['accepting'], false);
    },
  );
  testWidgets(
    'edit starts at saved coordinates and offers a new address without overwriting typed text',
    (t) async {
      await editor(t, edit: true);
      await map(t);
      final center = t
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!
          .camera
          .center;
      expect(center.latitude, 2.5);
      expect(center.longitude, 102.8);
      await choose(t);
      expect(value(t, 'Address'), '18 Jalan Maju');
      expect(value(t, 'Latitude'), '2.46862');
      expect(find.text('Address found for this pin'), findsOneWidget);
      await t.ensureVisible(find.text('Use'));
      await t.tap(find.text('Use'));
      await t.pumpAndSettle();
      expect(value(t, 'Address'), match.address);
      expect(value(t, 'Location name'), 'Community Hall');
      expect(store.writes, isEmpty);
    },
  );
  testWidgets(
    'cancelling the picker keeps the original coordinates and address',
    (t) async {
      await editor(t, edit: true);
      await map(t);
      await search(t);
      await t.tap(find.text('Campus'));
      await t.pumpAndSettle();
      await t.pageBack();
      await t.pumpAndSettle();
      expect(value(t, 'Latitude'), '2.5');
      expect(value(t, 'Longitude'), '102.8');
      expect(value(t, 'Address'), '18 Jalan Maju');
      expect(store.writes, isEmpty);
    },
  );
  testWidgets('map tapping fills coordinates even when address lookup fails', (
    t,
  ) async {
    geocoder.fail = true;
    await editor(t);
    await map(t);
    final area = find.byType(FlutterMap);
    await t.tapAt(t.getCenter(area) + const Offset(0, 70));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    await t.tap(find.text('Use this point'));
    await t.pumpAndSettle();
    await t.tap(find.text('Got it'));
    await t.pumpAndSettle();
    expect(double.parse(value(t, 'Latitude')), geocoder.point!.latitude);
    expect(double.parse(value(t, 'Longitude')), geocoder.point!.longitude);
    expect(value(t, 'Address'), isEmpty);
    expect(store.writes, isEmpty);
  });
  testWidgets(
    'search failure keeps the existing point available for manual confirmation',
    (t) async {
      locations.error = const BinLocationSearchException(
        'Location search is busy. Try again.',
      );
      await editor(t, edit: true);
      await map(t);
      await search(t);
      expect(find.text('Location search is busy. Try again.'), findsOneWidget);
      await t.tap(find.text('Use this point'));
      await t.pumpAndSettle();
      expect(value(t, 'Latitude'), '2.5');
      expect(value(t, 'Longitude'), '102.8');
      expect(store.writes, isEmpty);
    },
  );
  testWidgets('empty searches and no results never select a made-up point', (
    t,
  ) async {
    await editor(t);
    await map(t);
    await search(t, 'ab');
    expect(locations.queries, isEmpty);
    locations.matches = [];
    await search(t, 'Unknown place');
    expect(find.textContaining('No locations found'), findsOneWidget);
    expect(
      t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Use this point'),
          )
          .onPressed,
      isNull,
    );
  });
  testWidgets('stale search results cannot overwrite a newer query', (t) async {
    locations.pending = Completer<List<BinLocationMatch>>();
    await editor(t);
    await map(t);
    await t.enterText(
      find.byKey(const ValueKey('bin-location-search')),
      'Old query',
    );
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump();
    await t.enterText(
      find.byKey(const ValueKey('bin-location-search')),
      'New query',
    );
    locations.pending!.complete([match]);
    await t.pumpAndSettle();
    expect(find.text('Campus'), findsNothing);
    expect(
      t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Use this point'),
          )
          .onPressed,
      isNull,
    );
  });
  testWidgets(
    'account changes while selecting a point disable the editor without saving',
    (t) async {
      await editor(t, edit: true);
      await map(t);
      store.signOut();
      await choose(t);
      expect(find.textContaining('Your account changed'), findsOneWidget);
      expect(store.writes, isEmpty);
    },
  );
  testWidgets('search and point selection fit a narrow dark screen', (t) async {
    await editor(t, narrow: true);
    await map(t);
    await search(t);
    expect(t.takeException(), isNull);
    await t.tap(find.text('Campus'));
    await t.pumpAndSettle();
    expect(find.text('2.46862, 102.90533'), findsOneWidget);
    await t.tap(find.text('Use this point'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
