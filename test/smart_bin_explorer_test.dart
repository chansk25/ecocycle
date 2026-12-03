import 'package:ecocycle/src/services/smart_bin_road_distances.dart';
import 'support/road_distance_fixtures.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_details_page.dart';
import 'dart:async';
import 'dart:convert';

import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/services/smart_bin_distance.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/eco_map.dart';
import 'package:ecocycle/src/widgets/realtime_sections.dart';
import 'package:ecocycle/src/widgets/smart_bin_explorer.dart';
import 'package:ecocycle/src/widgets/smart_bin_refresh_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

// Keep these interaction tests independent of network tiles and Supabase.
class _OfflineTiles extends TileProvider {
  final image = MemoryImage(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    ),
  );
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      image;
}

SmartBinRecord bin(int n, {String status = 'normal', int fill = 25}) =>
    SmartBinRecord(
      id: '$n',
      binCode: 'SB-JHR-${n.toString().padLeft(3, '0')}',
      name: 'Bin $n',
      locationName: 'Community Hall $n',
      latitude: 2.5 + n * .01,
      longitude: 102.8 + n * .01,
      fillLevel: fill,
      status: status,
      sensorBattery: 0,
    );

void main() {
  late FixtureRoadDistances routeSource;
  late SmartBinRoadDistances roadDistances;
  late StreamController<List<SmartBinRecord>> updates;
  late SmartBinRefreshController refresh;
  var loads = 0;
  setUp(() {
    routeSource = FixtureRoadDistances();
    roadDistances = SmartBinRoadDistances(source: routeSource);
    updates = StreamController<List<SmartBinRecord>>.broadcast();
    refresh = SmartBinRefreshController();
    loads = 0;
  });
  tearDown(() async {
    refresh.dispose();
    await updates.close();
  });

  Future<void> open(
    WidgetTester tester,
    List<SmartBinRecord> bins, {
    Stream<List<SmartBinRecord>> Function()? source,
    double textScale = 1,
    ValueChanged<String>? onDispose,
    LatLng? pickupPoint,
    String? requestedBinId,
    int requestVersion = 0,
    bool nearbyRequested = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SmartBinExplorer(
                roadDistances: roadDistances,
                loadBins:
                    source ??
                    () {
                      loads++;
                      return updates.stream;
                    },
                refreshController: refresh,
                tileProvider: _OfflineTiles(),
                onDispose: onDispose,
                pickupPoint: pickupPoint,
                requestedBinId: requestedBinId,
                requestVersion: requestVersion,
                nearbyRequested: nearbyRequested,
              ),
            ),
          ),
        ),
      ),
    );
    updates.add(bins);
    await tester.pumpAndSettle();
  }

  EcoMap map(WidgetTester tester) =>
      tester.widget<EcoMap>(find.byType(EcoMap, skipOffstage: false));
  List<String> shown(WidgetTester tester) => tester
      .widgetList<SmartBinLocationCard>(
        find.byType(SmartBinLocationCard, skipOffstage: false),
      )
      .map((card) => card.bin.id)
      .toList();
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String value) async {
    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), value);
    await tester.pumpAndSettle();
  }

  void centredOn(WidgetTester tester, SmartBinRecord bin) {
    final camera = map(tester).mapController!.camera;
    expect(camera.center.latitude, closeTo(bin.latitude, .00001));
    expect(camera.center.longitude, closeTo(bin.longitude, .00001));
    expect(camera.zoom, 16);
  }

  String sortValue(WidgetTester tester) => tester
      .widget<PopupMenuButton<dynamic>>(find.byKey(const ValueKey('bin-sort')))
      .initialValue
      .toString()
      .split('.')
      .last;

  Future<void> selectSort(WidgetTester tester, String label) async {
    await tap(tester, find.byKey(const ValueKey('bin-sort')));
    await tap(tester, find.text(label).last);
  }

  Future<void> nearby(WidgetTester tester) => selectSort(
    tester,
    sortValue(tester) == 'distanceNearest'
        ? 'Default'
        : 'Distance: nearest first',
  );

  Future<void> expectDistanceDisabled(WidgetTester tester) async {
    await tap(tester, find.byKey(const ValueKey('bin-sort')));
    for (final label in [
      'Distance: nearest first',
      'Distance: furthest first',
    ]) {
      expect(
        tester
            .widget<PopupMenuItem<dynamic>>(
              find.ancestor(
                of: find.text(label).last,
                matching: find.byWidgetPredicate(
                  (widget) => widget is PopupMenuItem,
                ),
              ),
            )
            .enabled,
        isFalse,
      );
    }
    Navigator.of(tester.element(find.byKey(const ValueKey('bin-sort')))).pop();
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Nearby sorts by driving km and leaves unreachable bins last without re-fetching',
    (tester) async {
      routeSource.overrides[routeSource.key(bin(1).point)] = 20;
      routeSource.overrides[routeSource.key(bin(3).point)] = null;
      routeSource.overrides[routeSource.key(bin(5).point)] = 1;
      await open(tester, [bin(1), bin(3), bin(5)], pickupPoint: bin(5).point);
      await nearby(tester);
      expect(shown(tester), ['5', '1', '3']);
      expect(find.text('Route unavailable'), findsOneWidget);
      expect(find.text('20.0 km away'), findsOneWidget);
      updates.add([bin(1, fill: 60), bin(3), bin(5)]);
      await tester.pumpAndSettle();
      expect(routeSource.calls, 1);
      expect(shown(tester), ['5', '1', '3']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'sort menu orders both distance directions and fill levels without losing map selection',
    (tester) async {
      routeSource.overrides[routeSource.key(bin(1).point)] = 8;
      routeSource.overrides[routeSource.key(bin(2).point)] = 2;
      routeSource.overrides[routeSource.key(bin(3).point)] = null;
      routeSource.overrides[routeSource.key(bin(4).point)] = 5;
      await open(tester, [
        bin(1, fill: 80, status: 'almost_full'),
        bin(2, fill: 10),
        bin(3, fill: 95, status: 'full'),
        bin(4, status: 'unavailable'),
      ], pickupPoint: bin(5).point);
      await tap(tester, find.byKey(const ValueKey('bin-result-1')));
      final camera = map(tester).mapController!;
      camera.move(const LatLng(2.4, 102.7), 12);
      await tester.pumpAndSettle();
      await selectSort(tester, 'Distance: nearest first');
      expect(shown(tester), ['2', '4', '1', '3']);
      await selectSort(tester, 'Distance: furthest first');
      expect(shown(tester), ['1', '4', '2', '3']);
      await selectSort(tester, 'Fill level: low to high');
      expect(shown(tester), ['2', '1', '3', '4']);
      await selectSort(tester, 'Fill level: high to low');
      expect(shown(tester), ['3', '1', '2', '4']);
      expect(map(tester).selectedPinIndex, 1);
      expect(camera.camera.center, const LatLng(2.4, 102.7));
      updates.add([
        bin(1, fill: 5),
        bin(2, fill: 10),
        bin(3, fill: 95, status: 'full'),
        bin(4, status: 'unavailable'),
      ]);
      await tester.pumpAndSettle();
      expect(shown(tester), ['3', '2', '1', '4']);
      expect(sortValue(tester), 'fillHighest');
      expect(map(tester).selectedPinIndex, 2);
      expect(camera.camera.center, const LatLng(2.4, 102.7));
      expect(loads, 1);
      expect(routeSource.calls, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'details opened during routing receive the finished road distance',
    (tester) async {
      routeSource.pending = Completer<List<double?>>();
      await open(tester, [bin(1)], pickupPoint: bin(5).point);
      final ecoMap = map(tester);
      ecoMap.onPinTap!(ecoMap.pins.single);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('smart-bin-details-distance')),
            )
            .data,
        'Calculating route...',
      );
      routeSource.pending!.complete([7.3]);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey('smart-bin-details-distance')),
            )
            .data,
        '7.3 km away',
      );
      expect(routeSource.calls, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'View bins clears old filters and selects Nearby only for a new request',
    (tester) async {
      Stream<List<SmartBinRecord>> source() => updates.stream;
      final bins = [bin(1), bin(3, status: 'unavailable'), bin(5)];
      await open(tester, bins, source: source, pickupPoint: bin(5).point);
      await search(tester, 'hall 1');
      await tap(tester, find.widgetWithText(ChoiceChip, 'Normal'));
      await open(
        tester,
        bins,
        source: source,
        pickupPoint: bin(5).point,
        nearbyRequested: true,
        requestVersion: 1,
      );
      expect(shown(tester), ['5', '3', '1']);
      expect(sortValue(tester), 'distanceNearest');
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All'))
            .selected,
        isTrue,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(map(tester).selectedPinIndex, isNull);
      expect(find.byType(SmartBinDetailsPage), findsNothing);
      await nearby(tester);
      expect(shown(tester), ['1', '3', '5']);
      await open(
        tester,
        bins,
        source: source,
        pickupPoint: bin(5).point,
        nearbyRequested: true,
        requestVersion: 1,
      );
      expect(shown(tester), ['1', '3', '5']);
      await open(
        tester,
        bins,
        source: source,
        pickupPoint: bin(5).point,
        nearbyRequested: true,
        requestVersion: 2,
      );
      expect(shown(tester), ['5', '3', '1']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'View all bins clears filters before a profile pin is available',
    (tester) async {
      Stream<List<SmartBinRecord>> source() => updates.stream;
      final bins = [bin(1), bin(3), bin(5)];
      await open(tester, bins, source: source);
      await search(tester, 'hall 1');
      expect(shown(tester), ['1']);
      await open(
        tester,
        bins,
        source: source,
        nearbyRequested: true,
        requestVersion: 1,
      );
      await expectDistanceDisabled(tester);
      expect(shown(tester), ['1', '3', '5']);
      expect(find.text('Distance unavailable'), findsNWidgets(3));
      await open(
        tester,
        bins,
        source: source,
        pickupPoint: bin(5).point,
        nearbyRequested: true,
        requestVersion: 1,
      );
      expect(shown(tester), ['5', '3', '1']);
      expect(sortValue(tester), 'distanceNearest');
      await open(
        tester,
        bins,
        source: source,
        pickupPoint: bin(5).point,
        requestedBinId: '3',
        requestVersion: 2,
      );
      centredOn(tester, bin(3));
      expect(map(tester).selectedPinIndex, 1);
      expect(find.byType(SmartBinDetailsPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home bin requests reveal the map and do not reopen on background updates',
    (tester) async {
      Stream<List<SmartBinRecord>> source() => updates.stream;
      final bins = [bin(1), bin(2), bin(3, status: 'unavailable')];
      await open(
        tester,
        bins,
        source: source,
        requestedBinId: '2',
        requestVersion: 1,
      );
      centredOn(tester, bin(2));
      expect(map(tester).selectedPinIndex, 1);
      expect(find.byType(SmartBinDetailsPage), findsNothing);
      expect(
        tester.getRect(find.byType(EcoMap, skipOffstage: false)).top,
        greaterThanOrEqualTo(0),
      );
      final controller = map(tester).mapController!;
      controller.move(const LatLng(2.4, 102.7), 12);
      updates.add([bin(1), bin(2, fill: 50), bin(3, status: 'unavailable')]);
      await tester.pumpAndSettle();
      expect(controller.camera.center, const LatLng(2.4, 102.7));
      await search(tester, 'hall 1');
      await tap(tester, find.widgetWithText(ChoiceChip, 'Normal'));
      await open(
        tester,
        bins,
        source: source,
        requestedBinId: '3',
        requestVersion: 2,
      );
      expect(shown(tester), ['1', '2', '3']);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All'))
            .selected,
        isTrue,
      );
      centredOn(tester, bin(3));
      expect(map(tester).selectedPinIndex, 2);
      expect(find.byType(SmartBinDetailsPage), findsNothing);
      controller.move(const LatLng(2.4, 102.7), 12);
      await open(
        tester,
        bins,
        source: source,
        requestedBinId: '3',
        requestVersion: 3,
      );
      centredOn(tester, bin(3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home request waits for the real snapshot and reveals an off-page bin',
    (tester) async {
      await open(tester, [], requestedBinId: '15', requestVersion: 1);
      expect(map(tester).pins, isEmpty);
      expect(
        find.textContaining('The selected bin is not currently listed'),
        findsOneWidget,
      );
      updates.add(List.generate(20, (i) => bin(i + 1)));
      await tester.pumpAndSettle();
      centredOn(tester, bin(15));
      expect(map(tester).selectedPinIndex, 14);
      expect(shown(tester), contains('15'));
      expect(
        find.textContaining('The selected bin is not currently listed'),
        findsNothing,
      );
      expect(find.byType(SmartBinDetailsPage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('choosing another bin cancels a pending missing Home request', (
    tester,
  ) async {
    await open(
      tester,
      [bin(1), bin(2)],
      requestedBinId: '3',
      requestVersion: 1,
    );
    expect(map(tester).pins.length, 2);
    await tap(tester, find.byKey(const ValueKey('bin-result-2')));
    updates.add([bin(1), bin(2), bin(3)]);
    await tester.pumpAndSettle();
    centredOn(tester, bin(2));
    expect(map(tester).selectedPinIndex, 1);
    expect(
      find.textContaining('The selected bin is not currently listed'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Nearby follows status filters, sorts nearest first and combines with status and search',
    (tester) async {
      await open(tester, [
        bin(1),
        bin(3, status: 'unavailable'),
        bin(5),
      ], pickupPoint: bin(5).point);
      expect(shown(tester), ['1', '3', '5']);
      final control = find.byKey(const ValueKey('bin-sort'));
      final lastFilter = find.widgetWithText(ChoiceChip, 'Unavailable/Full');
      await tester.ensureVisible(lastFilter);
      await tester.pumpAndSettle();
      final sortPosition = tester.getTopLeft(control);
      final filterPosition = tester.getTopLeft(lastFilter);
      expect(
        sortPosition.dy > filterPosition.dy ||
            ((sortPosition.dy - filterPosition.dy).abs() < 1 &&
                sortPosition.dx > filterPosition.dx),
        isTrue,
      );
      await nearby(tester);
      expect(shown(tester), ['5', '3', '1']);
      await tap(tester, find.widgetWithText(ChoiceChip, 'Normal'));
      expect(shown(tester), ['5', '1']);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Normal'))
            .selected,
        isTrue,
      );
      await search(tester, 'hall 1');
      expect(shown(tester), ['1']);
      await tap(tester, find.byTooltip('Clear search'));
      expect(shown(tester), ['5', '1']);
      await nearby(tester);
      expect(shown(tester), ['1', '5']);
      expect(find.byTooltip('Sort Smart Bins'), findsOneWidget);
      expect(sortValue(tester), 'defaultOrder');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'distance sorting preserves selected marker and user pan across realtime and manual refresh',
    (tester) async {
      await open(tester, [bin(1), bin(3), bin(5)], pickupPoint: bin(5).point);
      await tap(tester, find.byKey(const ValueKey('bin-result-1')));
      final controller = map(tester).mapController!;
      controller.move(const LatLng(2.4, 102.7), 12);
      await tester.pumpAndSettle();
      await nearby(tester);
      expect(shown(tester), ['5', '3', '1']);
      expect(map(tester).selectedPinIndex, 2);
      expect(controller.camera.center, const LatLng(2.4, 102.7));
      updates.add([bin(1, fill: 40), bin(3), bin(5)]);
      await tester.pumpAndSettle();
      expect(shown(tester), ['5', '3', '1']);
      expect(map(tester).selectedPinIndex, 2);
      expect(controller.camera.center, const LatLng(2.4, 102.7));
      final refreshing = refresh.refresh();
      await tester.pump();
      updates.add([bin(5), bin(3), bin(1)]);
      await tester.pumpAndSettle();
      await refreshing;
      expect(shown(tester), ['5', '3', '1']);
      expect(map(tester).selectedPinIndex, 2);
      expect(controller.camera.center, const LatLng(2.4, 102.7));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'profile-point edits recalculate sort and missing point disables it without losing search',
    (tester) async {
      Stream<List<SmartBinRecord>> source() => updates.stream;
      await open(
        tester,
        [bin(1), bin(3), bin(5)],
        source: source,
        pickupPoint: bin(5).point,
      );
      await nearby(tester);
      expect(shown(tester), ['5', '3', '1']);
      await open(
        tester,
        [bin(1), bin(3), bin(5)],
        source: source,
        pickupPoint: bin(1).point,
      );
      expect(shown(tester), ['1', '3', '5']);
      await search(tester, 'hall');
      await open(tester, [bin(1), bin(3), bin(5)], source: source);
      expect(shown(tester), ['1', '3', '5']);
      await expectDistanceDisabled(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'hall',
      );
      expect(find.byTooltip('Sort Smart Bins'), findsOneWidget);
      expect(sortValue(tester), 'defaultOrder');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'distance sorting paginates the nearest ten while the map retains all results',
    (tester) async {
      await open(
        tester,
        List.generate(20, (i) => bin(i + 1)),
        pickupPoint: bin(20).point,
      );
      await nearby(tester);
      expect(shown(tester), List.generate(10, (i) => '${20 - i}'));
      expect(map(tester).pins.length, 20);
      await tap(tester, find.text('Load more'));
      expect(shown(tester), List.generate(20, (i) => '${20 - i}'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search follows map and profile distances leave map, order and selection intact',
    (tester) async {
      Stream<List<SmartBinRecord>> source() => updates.stream;
      await open(
        tester,
        [bin(3), bin(1), bin(2)],
        source: source,
        pickupPoint: bin(3).point,
      );
      expect(
        tester.getTopLeft(find.byType(TextField)).dy,
        greaterThan(
          tester.getBottomLeft(find.byType(EcoMap, skipOffstage: false)).dy,
        ),
      );
      expect(shown(tester), ['1', '2', '3']);
      expect(map(tester).pins.length, 3);
      expect(find.text('0.0 km away'), findsOneWidget);
      expect(find.text('Sort bins'), findsNothing);
      expect(find.text('Distance range'), findsNothing);
      final card = tester
          .widgetList<SmartBinLocationCard>(
            find.byType(SmartBinLocationCard, skipOffstage: false),
          )
          .first;
      expect(
        card.distanceKm,
        closeTo(
          smartBinDistanceKm(bin(3).point, bin(1).latitude, bin(1).longitude)!,
          .00001,
        ),
      );
      await search(tester, 'sb-jhr-002');
      centredOn(tester, bin(2));
      final state = tester.state(find.byType(SmartBinExplorer));
      final controller = map(tester).mapController!;
      controller.move(const LatLng(2.4, 102.7), 12);
      await tester.pumpAndSettle();
      // Editing a profile point recalculates the card, without replacing the explorer.
      await open(
        tester,
        [bin(1), bin(2), bin(3)],
        source: source,
        pickupPoint: bin(2).point,
      );
      expect(tester.state(find.byType(SmartBinExplorer)), same(state));
      expect(shown(tester), ['2']);
      expect(map(tester).selectedPinIndex, 0);
      expect(controller.camera.center, const LatLng(2.4, 102.7));
      expect(find.text('0.0 km away'), findsOneWidget);
      updates.add([bin(1), bin(2, fill: 55), bin(3)]);
      await tester.pumpAndSettle();
      expect(find.text('0.0 km away'), findsOneWidget);
      expect(controller.camera.center, const LatLng(2.4, 102.7));
      await open(tester, [bin(1), bin(2), bin(3)], source: source);
      expect(find.text('Distance unavailable'), findsOneWidget);
      expect(shown(tester), ['2']);
      expect(map(tester).pins.length, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('one stream drives search, matching markers and camera fitting', (
    tester,
  ) async {
    await open(tester, [bin(3), bin(1), bin(2)]);
    expect(loads, 1);
    expect(map(tester).pins.length, 3);
    final initialCamera = map(tester).mapController!.camera;
    for (final b in [bin(1), bin(2), bin(3)]) {
      expect(initialCamera.visibleBounds.contains(b.point), isTrue);
    }
    await search(tester, '  sb-jhr-002  ');
    expect(shown(tester), ['2']);
    expect(map(tester).pins.single.title, 'Community Hall 2');
    expect(map(tester).selectedPinIndex, 0);
    centredOn(tester, bin(2));
    expect(find.text('On map: SB-JHR-002 · Community Hall 2'), findsOneWidget);
    await tap(tester, find.byTooltip('Clear search'));
    expect(map(tester).pins.length, 3);
    expect(map(tester).selectedPinIndex, isNull);
    await search(tester, 'community hall 3');
    centredOn(tester, bin(3));
    expect(shown(tester), ['3']);
    expect(loads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'list selection focuses marker; map selection opens the details page',
    (tester) async {
      await open(tester, [bin(1), bin(2), bin(3)]);
      expect(find.text('View on map'), findsNothing);
      final listCard = find.descendant(
        of: find.byKey(const ValueKey('bin-result-2')),
        matching: find.byType(SmartBinLocationCard),
      );
      expect(tester.widget<SmartBinLocationCard>(listCard).compact, isTrue);
      await tap(tester, find.byKey(const ValueKey('bin-result-2')));
      centredOn(tester, bin(2));
      expect(map(tester).selectedPinIndex, 1);
      expect(
        find.text('On map: SB-JHR-002 · Community Hall 2'),
        findsOneWidget,
      );
      await tap(tester, find.byKey(const ValueKey('eco-map-pin-1')));
      expect(find.byType(SmartBinDetailsPage), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SmartBinDetailsPage),
          matching: find.text('Community Hall 2'),
        ),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(map(tester).selectedPinIndex, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('details page Dispose forwards its bin and returns to the map', (
    tester,
  ) async {
    String? requested;
    await open(
      tester,
      [bin(1), bin(2)],
      pickupPoint: bin(1).point,
      onDispose: (id) => requested = id,
    );
    final ecoMap = map(tester);
    ecoMap.onPinTap!(ecoMap.pins[1]);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('smart-bin-details-distance')),
          )
          .data,
      '1.6 km away',
    );
    await tap(tester, find.widgetWithText(FilledButton, 'Dispose'));
    expect(requested, bin(2).binCode);
    expect(find.byType(SmartBinDetailsPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'street and postcode search use the saved address on both views',
    (tester) async {
      final record = SmartBinRecord.fromMap({
        'id': 'address-bin',
        'bin_code': 'SB-JHR-101',
        'name': 'SB-JHR-101',
        'location_name': 'Campus collection point',
        'address': 'Jalan Segamat / Labis, 85000 Segamat, Johor',
        'latitude': 2.52,
        'longitude': 102.82,
        'fill_level': 25,
        'status': 'normal',
      });
      await open(tester, [bin(1), record]);
      for (final query in ['  JALAN SEGAMAT ', '85000']) {
        await search(tester, query);
        expect(shown(tester), ['address-bin']);
        expect(map(tester).pins.single.subtitle, contains(record.address));
        expect(map(tester).selectedPinIndex, 0);
        centredOn(tester, record);
      }
      await tap(tester, find.byTooltip('Smart Bin details'));
      expect(find.byType(SmartBinDetailsPage), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SmartBinDetailsPage),
          matching: find.textContaining(record.address),
        ),
        findsOneWidget,
      );
      expect(find.text('Get directions'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await search(tester, 'community hall 1');
      expect(shown(tester), [
        '1',
      ]); // Existing fixtures without an address work.
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'filters update both views and empty search removes all markers',
    (tester) async {
      await open(tester, [
        bin(1),
        bin(2, status: 'almost_full', fill: 80),
        bin(3, status: 'unavailable'),
        bin(4, status: 'full', fill: 95),
      ]);
      await tap(tester, find.widgetWithText(ChoiceChip, 'Almost full'));
      expect(shown(tester), ['2']);
      expect(map(tester).pins.single.title, 'Community Hall 2');
      centredOn(tester, bin(2));
      await tap(tester, find.widgetWithText(ChoiceChip, 'Unavailable/Full'));
      expect(shown(tester), ['3', '4']);
      expect(map(tester).pins.map((pin) => pin.title).toList(), [
        'Community Hall 3',
        'Community Hall 4',
      ]);
      await search(tester, 'unknown');
      expect(shown(tester), isEmpty);
      expect(map(tester).pins, isEmpty);
      expect(map(tester).selectedPinIndex, isNull);
      expect(find.text('No matching bins on the map.'), findsOneWidget);
      await tap(tester, find.text('Clear search and filters'));
      expect(map(tester).pins.length, 4);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'realtime and manual refresh preserve controls, selection and user pan',
    (tester) async {
      await open(tester, [bin(1), bin(2), bin(3)]);
      await search(tester, 'hall');
      await tap(tester, find.widgetWithText(ChoiceChip, 'Normal'));
      await tap(tester, find.byKey(const ValueKey('bin-result-2')));
      final controller = map(tester).mapController!;
      const pan = LatLng(2.52, 102.825);
      controller.move(pan, 12);
      updates.add([bin(1, fill: 30), bin(2, fill: 40), bin(3)]);
      await tester.pumpAndSettle();
      expect(controller.camera.center, pan);
      expect(controller.camera.zoom, 12);
      expect(map(tester).selectedPinIndex, 1);
      final pending = refresh.refresh();
      await tester.pump();
      expect(refresh.refreshing, isTrue);
      expect(find.byType(AppLoadingIndicator), findsNothing);
      expect(shown(tester), ['1', '2', '3']);
      updates.add([bin(1, fill: 35), bin(2, fill: 45), bin(3)]);
      await tester.pumpAndSettle();
      await pending;
      expect(loads, 2);
      expect(refresh.refreshing, isFalse);
      expect(map(tester).mapController, same(controller));
      expect(controller.camera.center, pan);
      expect(map(tester).selectedPinIndex, 1);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'hall',
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Normal'))
            .selected,
        isTrue,
      );
      updates.add([bin(1), bin(3)]);
      await tester.pumpAndSettle();
      expect(map(tester).selectedPinIndex, isNull);
      expect(find.byKey(const ValueKey('selected-smart-bin')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'map includes results beyond first list page; pin reveals matching card',
    (tester) async {
      await open(tester, List.generate(23, (i) => bin(i + 1)));
      expect(shown(tester).length, 10);
      expect(map(tester).pins.length, 23);
      // Use the real pin callback: off-screen markers are culled by flutter_map.
      final ecoMap = map(tester);
      ecoMap.onPinTap!(ecoMap.pins[22]);
      await tester.pumpAndSettle();
      centredOn(tester, bin(23));
      expect(map(tester).selectedPinIndex, 22);
      expect(shown(tester).length, 23);
      expect(
        find.byKey(const ValueKey('bin-result-23'), skipOffstage: false),
        findsOneWidget,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('bins sharing coordinates are selected by identity', (
    tester,
  ) async {
    final first = bin(1);
    final second = SmartBinRecord(
      id: '2',
      binCode: 'SB-002',
      name: 'Bin 2',
      locationName: 'Same hall',
      latitude: first.latitude,
      longitude: first.longitude,
      fillLevel: 20,
      status: 'normal',
      sensorBattery: 0,
    );
    await open(tester, [first, second]);
    final ecoMap = map(tester);
    final index = ecoMap.pins.indexWhere((p) => p.title == 'Same hall');
    ecoMap.onPinTap!(ecoMap.pins[index]);
    await tester.pumpAndSettle();
    expect(map(tester).selectedPinIndex, index);
    expect(
      find.text('On map: SB-002 · Same hall', skipOffstage: false),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'timeout, empty stream and failures finish loading and permit retry',
    (tester) async {
      await open(tester, [], source: () => const Stream.empty());
      expect(find.byType(AppLoadingIndicator), findsNothing);
      expect(
        find.text('Unable to update Smart Bins. Please try again.'),
        findsOneWidget,
      );
      expect(find.text('No Smart Bins registered yet.'), findsNothing);
      expect(find.text('Showing 0 of 0 bins'), findsNothing);
      expect(find.byType(EcoMap), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await open(tester, [bin(1)]);
      final pending = refresh.refresh();
      await tester.pump(const Duration(seconds: 16));
      await pending;
      expect(refresh.refreshing, isFalse);
      expect(
        find.text('Smart Bin refresh took too long. Please try again.'),
        findsOneWidget,
      );
      expect(shown(tester), ['1']);
      updates.addError(StateError('unavailable'));
      await tester.pumpAndSettle();
      expect(
        find.text('Unable to update Smart Bins. Please try again.'),
        findsOneWidget,
      );
      updates.add([bin(1), bin(2)]);
      await tester.pumpAndSettle();
      expect(map(tester).pins.length, 2);
      expect(
        find.text('Unable to update Smart Bins. Please try again.'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('schema and access errors are distinct from an empty directory', (
    tester,
  ) async {
    Stream<List<SmartBinRecord>> source() => updates.stream;
    await open(tester, [], source: source);
    expect(find.text('No Smart Bins registered yet.'), findsOneWidget);
    updates.addError(
      const PostgrestException(message: 'Old relationship', code: 'PGRST200'),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Smart Bin data could not be loaded. Restart the app and try again.',
      ),
      findsOneWidget,
    );
    expect(find.text('No Smart Bins registered yet.'), findsNothing);
    expect(find.text('Showing 0 of 0 bins'), findsNothing);
    expect(find.byType(EcoMap), findsNothing);
    updates.addError(
      const PostgrestException(message: 'Denied', code: '42501'),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Could not access Smart Bins. Sign in again and retry.'),
      findsOneWidget,
    );
    updates.add([bin(1)]);
    await tester.pumpAndSettle();
    expect(shown(tester), ['1']);
    expect(map(tester).pins.length, 1);
    expect(find.text('Showing 1 of 1 bins'), findsOneWidget);
    expect(
      find.text('Could not access Smart Bins. Sign in again and retry.'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  for (final (width, scale) in [(1280.0, 1.0), (390.0, 1.0), (320.0, 1.5)]) {
    testWidgets(
      'fill-level popup opens and closes at width $width and text scale $scale',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester, [bin(1)], textScale: scale);
        await tap(tester, find.widgetWithText(TextButton, 'Fill-level guide'));
        expect(tester.takeException(), isNull);
        expect(find.byType(AlertDialog), findsOneWidget);
        final labels = <Rect>[];
        for (final percent in ['0%', '70%', '90%', '100%']) {
          final label = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(percent),
          );
          expect(label, findsOneWidget);
          final rect = tester.getRect(label);
          expect(rect.width, greaterThan(0));
          for (final other in labels) {
            expect(
              rect.overlaps(other),
              isFalse,
              reason: 'Percentage labels must not overlap',
            );
          }
          labels.add(rect);
        }
        expect(find.text('70% to below 90%'), findsOneWidget);
        await tap(tester, find.byKey(const Key('dialog-close')));
        expect(find.byType(AlertDialog), findsNothing);
        expect(map(tester).pins.length, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'search and selection remain usable on narrow screens with larger text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await open(tester, [bin(1), bin(2)], textScale: 1.5);
      await search(tester, 'hall 2');
      expect(map(tester).pins.length, 1);
      centredOn(tester, bin(2));
      await tap(tester, find.byKey(const ValueKey('bin-result-2')));
      expect(tester.takeException(), isNull);
    },
  );
}
