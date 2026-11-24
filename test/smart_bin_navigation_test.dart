import 'dart:async';

import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_navigation_page.dart';
import 'package:ecocycle/src/services/road_routing_service.dart';
import 'package:ecocycle/src/services/smart_bin_position_source.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'support/smart_bin_navigation_fixtures.dart';

void main() {
  late DateTime now;
  late NavigationGps gps;
  late NavigationRoutes routes;
  PositionSample sample(LatLng point, {double accuracy = 8, DateTime? at}) =>
      PositionSample(
        point: point,
        accuracyMeters: accuracy,
        sampledAt: at ?? now,
      );
  setUp(() {
    now = DateTime.utc(2026, 11, 8, 12);
    gps = NavigationGps(sample(const LatLng(2.51, 102.81)));
    routes = NavigationRoutes(navigationRoute());
  });
  tearDown(() => gps.changes.close());
  Future<void> startNavigation(WidgetTester tester) async {
    final button = find.byKey(const ValueKey('bin-start-navigation'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    bool narrow = false,
    bool start = true,
    bool auto = false,
  }) async {
    await tester.binding.setSurfaceSize(
      narrow ? const Size(320, 650) : const Size(390, 780),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(narrow ? 1.5 : 1)),
          child: child!,
        ),
        home: SmartBinNavigationPage(
          bin: navigationBin,
          positionSource: gps,
          routingService: routes,
          tileProvider: NavigationTiles(),
          now: () => now,
          autoStartNavigation: auto,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('bin-start-navigation'));
    if (start && tester.widget<FilledButton>(button).onPressed != null) {
      await startNavigation(tester);
    }
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  testWidgets(
    'valid browser GPS without the accuracy-presence flag displays a route',
    (tester) async {
      gps.sample = smartBinPositionSample(
        Position(
          latitude: 2.51,
          longitude: 102.81,
          timestamp: now,
          accuracy: 8,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        ),
        browser: true,
      );
      await open(tester, start: false);
      expect(routes.requests, hasLength(1));
      expect(find.text('Route preview'), findsOneWidget);
      expect(find.byType(PolylineLayer), findsOneWidget);
      expect(find.text('Location accuracy: ±8 m'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('bin-start-navigation')),
            )
            .onPressed,
        isNotNull,
      );
      await finish(tester);
    },
  );

  testWidgets(
    'unknown and coarse location explain why a route is unavailable',
    (tester) async {
      gps.sample = sample(
        const LatLng(2.51, 102.81),
        accuracy: double.infinity,
      );
      await open(tester, start: false);
      expect(routes.requests, isEmpty);
      expect(
        find.text('Location accuracy is unavailable. Retry location.'),
        findsOneWidget,
      );
      expect(find.byType(PolylineLayer), findsNothing);
      gps.changes.add(sample(const LatLng(2.51, 102.81), accuracy: 900));
      await tester.pumpAndSettle();
      expect(
        find.text('Location is too approximate to calculate a route.'),
        findsOneWidget,
      );
      expect(find.text('Location accuracy: ±900 m'), findsOneWidget);
      expect(routes.requests, isEmpty);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('bin-start-navigation')),
            )
            .onPressed,
        isNull,
      );
      await finish(tester);
    },
  );

  testWidgets(
    'future-dated GPS asks for a new reading rather than waiting silently',
    (tester) async {
      gps.sample = sample(
        const LatLng(2.51, 102.81),
        at: now.add(const Duration(minutes: 2)),
      );
      await open(tester, start: false);
      expect(
        find.text('The device location time is invalid. Retry location.'),
        findsOneWidget,
      );
      expect(routes.requests, isEmpty);
      gps.changes.add(sample(const LatLng(2.51, 102.81)));
      await tester.pumpAndSettle();
      expect(find.text('Route preview'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'Get directions previews whole route and waits for explicit Start navigation',
    (tester) async {
      await open(tester, start: false);
      expect(find.text('Route to Smart Bin'), findsOneWidget);
      expect(find.text('Route preview'), findsOneWidget);
      expect(find.text('Turn left onto Jalan Maju'), findsNothing);
      expect(find.text('In about 500 m'), findsNothing);
      expect(find.text('2.4 km remaining · about 8 min 00 s'), findsOneWidget);
      final camera = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!
          .camera;
      expect(camera.visibleBounds.contains(navigationBin.point), isTrue);
      expect(camera.visibleBounds.contains(gps.sample.point), isTrue);
      expect(find.text('Close preview'), findsOneWidget);
      await startNavigation(tester);
      expect(find.text('Navigate to Smart Bin'), findsOneWidget);
      expect(find.text('Turn left onto Jalan Maju'), findsOneWidget);
      expect(find.text('End navigation'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'preview stays in overview on GPS updates and cannot start with approximate GPS',
    (tester) async {
      await open(tester, start: false);
      final map = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      final center = map.camera.center;
      gps.changes.add(sample(const LatLng(2.512, 102.812), accuracy: 250));
      await tester.pumpAndSettle();
      expect(map.camera.center, center);
      expect(find.text('Turn left onto Jalan Maju'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('bin-start-navigation')),
            )
            .onPressed,
        isNull,
      );
      expect(
        find.text('Waiting for more accurate GPS to start navigation.'),
        findsOneWidget,
      );
      gps.changes.add(sample(const LatLng(2.512, 102.812)));
      await tester.pumpAndSettle();
      await startNavigation(tester);
      expect(find.text('Turn left onto Jalan Maju'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'live GPS requests exact bin, follows movement and updates visual guidance',
    (tester) async {
      await open(tester);
      expect(routes.requests.single, (
        const LatLng(2.51, 102.81),
        navigationBin.point,
      ));
      expect(find.text('Turn left onto Jalan Maju'), findsOneWidget);
      expect(find.text('In about 500 m'), findsOneWidget);
      expect(find.textContaining('2.4 km remaining'), findsOneWidget);
      expect(find.byType(PolylineLayer), findsOneWidget);
      gps.changes.add(sample(const LatLng(2.516, 102.816)));
      await tester.pumpAndSettle();
      expect(find.textContaining('2.4 km remaining'), findsNothing);
      expect(find.text('Approach the Smart Bin'), findsOneWidget);
      expect(find.textContaining('pickup'), findsNothing);
      final map = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      expect(map.camera.center, const LatLng(2.516, 102.816));
      final markers = tester
          .widgetList<MarkerLayer>(find.byType(MarkerLayer))
          .expand((layer) => layer.markers);
      expect(markers.last.point, const LatLng(2.516, 102.816));
      expect(routes.requests.length, 1); // Moving does not flood the router.
      expect(tester.takeException(), isNull);
      await finish(tester);
      expect(gps.changes.hasListener, isFalse);
    },
  );

  testWidgets('denied GPS gives a retry without inventing a route', (
    tester,
  ) async {
    gps.error = const SmartBinLocationException(
      'Allow location access to navigate from your current position.',
    );
    await open(tester);
    expect(find.textContaining('Allow location access'), findsOneWidget);
    expect(find.byType(PolylineLayer), findsNothing);
    expect(routes.requests, isEmpty);
    gps.error = null;
    await tester.ensureVisible(find.text('Retry location'));
    await tester.tap(find.text('Retry location'));
    await tester.pumpAndSettle();
    expect(gps.reads, 2);
    await startNavigation(tester);
    expect(find.text('Turn left onto Jalan Maju'), findsOneWidget);
    await finish(tester);
  });

  for (final failure in ['no route', 'network']) {
    testWidgets('$failure keeps a map and allows road route retry', (
      tester,
    ) async {
      if (failure == 'no route') {
        routes.result = null;
      } else {
        routes.error = StateError('unavailable');
      }
      await open(tester);
      expect(find.byType(PolylineLayer), findsNothing);
      expect(find.textContaining('remaining'), findsNothing);
      routes.result = navigationRoute();
      routes.error = null;
      await tester.ensureVisible(find.text('Retry route'));
      await tester.tap(find.text('Retry route'));
      await tester.pumpAndSettle();
      await startNavigation(tester);
      expect(find.text('Turn left onto Jalan Maju'), findsOneWidget);
      expect(routes.requests.length, 2);
      await finish(tester);
    });
  }

  testWidgets(
    'stale and inaccurate GPS hide current guidance until accurate readings resume',
    (tester) async {
      await open(tester);
      gps.changes.add(sample(const LatLng(2.511, 102.811), accuracy: 250));
      await tester.pumpAndSettle();
      expect(find.text('Turn left onto Jalan Maju'), findsNothing);
      expect(find.textContaining('Approx. '), findsOneWidget);
      gps.changes.add(sample(const LatLng(2.511, 102.811), accuracy: 900));
      await tester.pumpAndSettle();
      expect(find.byType(PolylineLayer), findsNothing);
      gps.changes.add(sample(const LatLng(2.511, 102.811)));
      await tester.pumpAndSettle();
      expect(find.byType(PolylineLayer), findsOneWidget);
      now = now.add(const Duration(seconds: 45));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(
        find.text('Your location is out of date. Retry location.'),
        findsOneWidget,
      );
      expect(find.byType(PolylineLayer), findsNothing);
      expect(find.byKey(const ValueKey('bin-live-position')), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'browser unavailable pulses followed by valid readings do not clear or reload the route',
    (tester) async {
      await open(tester, start: false);
      for (var i = 0; i < 15; i++) {
        now = now.add(const Duration(seconds: 1));
        gps.changes.addError(const PositionUpdateException(''));
        await tester.pump(const Duration(milliseconds: 20));
        expect(find.text('Route preview'), findsOneWidget);
        expect(find.byType(PolylineLayer), findsOneWidget);
        gps.changes.add(sample(const LatLng(2.51, 102.81)));
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(routes.requests, hasLength(1));
      expect(find.text('Route preview'), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'persistent unavailable GPS clears guidance after the recovery window; permission loss is immediate',
    (tester) async {
      await open(tester);
      gps.changes.addError(const PositionUpdateException('unavailable'));
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('Turn left onto Jalan Maju'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 360));
      await tester.pump();
      expect(find.byType(PolylineLayer), findsNothing);
      gps.changes.add(sample(const LatLng(2.51, 102.81)));
      await tester.pumpAndSettle();
      expect(find.byType(PolylineLayer), findsOneWidget);
      gps.changes.addError(const PermissionDeniedException('revoked'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(PolylineLayer), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'stationary preview retains its route and chosen map view across fresh GPS heartbeats',
    (tester) async {
      await open(tester, start: false);
      final map = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!;
      const chosenCenter = LatLng(2.508, 102.809);
      map.move(chosenCenter, 14);
      await tester.pumpAndSettle();
      for (var i = 0; i < 30; i++) {
        now = now.add(const Duration(seconds: 5));
        gps.changes.add(sample(const LatLng(2.51, 102.81)));
        await tester.pump();
        await tester.pump(const Duration(seconds: 5));
      }
      expect(routes.requests, hasLength(1));
      expect(find.text('Route preview'), findsOneWidget);
      expect(map.camera.center, chosenCenter);
      expect(map.camera.zoom, 14);
      expect(find.byType(PolylineLayer), findsOneWidget);
      expect(find.text('Calculating road route…'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'stationary navigation keeps guidance fresh without automatic reroutes; manual refresh still works',
    (tester) async {
      await open(tester);
      for (var i = 0; i < 30; i++) {
        now = now.add(const Duration(seconds: 5));
        gps.changes.add(sample(const LatLng(2.51, 102.81)));
        await tester.pump();
        await tester.pump(const Duration(seconds: 5));
      }
      expect(routes.requests, hasLength(1));
      expect(find.text('Turn left onto Jalan Maju'), findsOneWidget);
      expect(find.textContaining('2.4 km remaining'), findsOneWidget);
      expect(
        find.text('Your location is out of date. Retry location.'),
        findsNothing,
      );
      await tester.tap(find.byTooltip('Refresh route'));
      await tester.pumpAndSettle();
      expect(routes.requests, hasLength(2));
      await finish(tester);
    },
  );

  testWidgets(
    'small stationary GPS jitter does not reroute, while real movement still refreshes',
    (tester) async {
      await open(tester);
      now = now.add(const Duration(seconds: 65));
      gps.changes.add(sample(const LatLng(2.51005, 102.81005)));
      await tester.pumpAndSettle();
      expect(routes.requests, hasLength(1));
      gps.changes.add(sample(const LatLng(2.5103, 102.8103)));
      await tester.pumpAndSettle();
      expect(routes.requests, hasLength(2));
      expect(routes.requests.last.$1, const LatLng(2.5103, 102.8103));
      await finish(tester);
    },
  );

  testWidgets(
    'leaving the route triggers throttled rerouting from latest GPS',
    (tester) async {
      await open(tester);
      final response = Completer<RoadRoute?>();
      routes.pending = response;
      now = now.add(const Duration(seconds: 11));
      const moved = LatLng(2.50, 102.82);
      gps.changes.add(sample(moved));
      await tester.pump();
      expect(routes.requests.last, (moved, navigationBin.point));
      expect(routes.requests.length, 2);
      await tester.pump();
      expect(find.byType(PolylineLayer), findsNothing);
      response.complete(navigationRoute(origin: moved));
      await tester.pumpAndSettle();
      expect(find.byType(PolylineLayer), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'navigation pauses GPS in background and resumes with a fresh reading',
    (tester) async {
      await open(tester);
      expect(gps.changes.hasListener, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(gps.changes.hasListener, isFalse);
      final requestsBeforeResume = routes.requests.length;
      gps.changes.add(sample(const LatLng(2.519, 102.819)));
      await tester.pump();
      expect(routes.requests.length, requestsBeforeResume);
      gps.sample = sample(const LatLng(2.512, 102.812));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(gps.reads, 2);
      expect(gps.changes.hasListener, isTrue);
      expect(routes.requests.last.$1, gps.sample.point);
      await finish(tester);
    },
  );

  testWidgets(
    'late route result after closing cannot update disposed navigation',
    (tester) async {
      final response = Completer<RoadRoute?>();
      routes.pending = response;
      // Do not settle an intentionally pending progress indicator.
      await tester.pumpWidget(
        MaterialApp(
          home: SmartBinNavigationPage(
            bin: navigationBin,
            positionSource: gps,
            routingService: routes,
            tileProvider: NavigationTiles(),
            now: () => now,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await finish(tester);
      response.complete(navigationRoute());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(gps.changes.hasListener, isFalse);
    },
  );

  testWidgets('preview updates remaining distance and seconds as GPS moves', (
    t,
  ) async {
    await open(t, start: false);
    expect(find.text('Route preview'), findsOneWidget);
    final initial = t
        .widget<Text>(find.byKey(const ValueKey('bin-navigation-remaining')))
        .data;
    expect(initial, contains('8 min 00 s'));
    gps.changes.add(sample(const LatLng(2.515, 102.815)));
    await t.pumpAndSettle();
    final updated = t
        .widget<Text>(find.byKey(const ValueKey('bin-navigation-remaining')))
        .data;
    expect(updated, isNot(initial));
    expect(updated, contains('1.2 km remaining'));
    expect(updated, contains('4 min'));
    expect(find.text('Route preview'), findsOneWidget);
    expect(routes.requests, hasLength(1));
    await finish(t);
  });

  testWidgets(
    'demo automatically follows GPS and the path split stays attached to the animated marker',
    (t) async {
      await open(t, start: false, auto: true);
      expect(find.text('Navigate to Smart Bin'), findsOneWidget);
      expect(find.text('Route preview'), findsNothing);
      gps.changes.add(sample(const LatLng(2.516, 102.816)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 90));
      final marker = t
          .widgetList<MarkerLayer>(find.byType(MarkerLayer))
          .last
          .markers
          .single
          .point;
      final lines = t
          .widget<PolylineLayer>(find.byType(PolylineLayer))
          .polylines;
      expect(lines, hasLength(2));
      expect(
        const Distance().as(LengthUnit.Meter, lines.last.points.first, marker),
        lessThan(.2),
      );
      expect(lines.first.points.last, lines.last.points.first);
      expect(lines.first.color, isNot(lines.last.color));
      await t.pumpAndSettle();
      final map = t.widget<FlutterMap>(find.byType(FlutterMap)).mapController!;
      expect(map.camera.center, const LatLng(2.516, 102.816));
      expect(find.textContaining('2.4 km remaining'), findsNothing);
      await finish(t);
    },
  );

  testWidgets(
    'narrow large-text layout supports nearby-bin arrival and ending navigation',
    (tester) async {
      gps.sample = sample(navigationBin.point);
      await open(tester, narrow: true);
      expect(find.text('You’re near the Smart Bin'), findsOneWidget);
      expect(routes.requests, isEmpty);
      expect(find.textContaining('points'), findsNothing);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );
}
