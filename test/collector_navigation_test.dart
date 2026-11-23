import 'dart:async';

import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/screens/collector/collector_navigation_page.dart';
import 'package:ecocycle/src/services/collector_position_source.dart';
import 'package:ecocycle/src/services/road_routing_service.dart';
import 'package:ecocycle/src/widgets/eco_map.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

class _Gps implements CollectorPositionSource {
  final changes = StreamController<PositionSample>.broadcast();
  Object? error;
  PositionSample currentSample = PositionSample(
    point: const LatLng(2.5100, 102.8100),
    accuracyMeters: 10,
    sampledAt: DateTime.now(),
  );

  @override
  Future<PositionSample> current() async {
    if (error != null) throw error!;
    return currentSample;
  }

  @override
  Stream<PositionSample> updates() => changes.stream;
}

class _Routes implements RoadRoutingService {
  _Routes(this.result);
  final RoadRoute? result;
  int directionCalls = 0;

  @override
  Future<RoadRoute?> route(LatLng origin, LatLng destination) async => result;

  @override
  Future<RoadRoute?> directions(LatLng origin, LatLng destination) async {
    directionCalls++;
    return result;
  }
}

CollectionJob _job() => CollectionJob(
  bookingId: 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
  customerId: 'customer',
  itemId: 'item',
  pickupAddress: '18 Jalan Maju, Segamat',
  pickupDate: DateTime(2026, 10, 20),
  pickupTime: '09:00-11:00',
  bookingStatus: 'en_route',
  createdAt: DateTime(2026, 10, 18),
  customerName: 'Customer A',
  deviceName: 'iPhone 16',
  pickupTaskId: 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
  pickupPoint: const LatLng(2.5200, 102.8200),
);

RoadRoute _route() => RoadRoute(
  points: const [LatLng(2.5100, 102.8100), LatLng(2.5200, 102.8200)],
  distanceMeters: 2400,
  durationSeconds: 480,
  steps: const [
    RoadStep(
      type: 'depart',
      point: LatLng(2.5100, 102.8100),
      distanceMeters: 500,
    ),
    RoadStep(
      type: 'turn',
      modifier: 'left',
      roadName: 'Jalan Maju',
      point: LatLng(2.5150, 102.8150),
      distanceMeters: 1900,
    ),
    RoadStep(
      type: 'arrive',
      point: LatLng(2.5200, 102.8200),
      distanceMeters: 0,
    ),
  ],
);

void main() {
  testWidgets('dark navigation preserves road guidance and readable controls', (
    tester,
  ) async {
    final gps = _Gps();
    final routes = _Routes(_route());
    addTearDown(gps.changes.close);
    await tester.binding.setSurfaceSize(const Size(390, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: CollectorNavigationPage(
          job: _job(),
          positionSource: gps,
          routingService: routes,
          onMarkArrival: (_, {demo = false}) async => false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final initialReads = routes.directionCalls;
    await tester.dragFrom(const Offset(120, 220), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(routes.directionCalls, initialReads);
    final panel = tester.getTopLeft(find.byType(RefreshIndicator));
    await tester.dragFrom(panel + const Offset(24, 12), const Offset(0, 190));
    await tester.pumpAndSettle();
    expect(routes.directionCalls, initialReads + 1);
    expect(find.byType(PolylineLayer), findsOneWidget);
    expect(find.text('Turn left onto Jalan Maju'), findsOneWidget);
    expect(find.textContaining('2.4 km remaining'), findsOneWidget);
    expect(find.text('Mark arrival available within 200 m'), findsOneWidget);
    final context = tester.element(find.byType(CollectorNavigationPage));
    expect(Theme.of(context).brightness, Brightness.dark);
    final label = tester.widget<Text>(find.text('Turn left onto Jalan Maju'));
    expect(label.style?.color, Colors.white);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('navigation shows OSRM turns, follows GPS and gates arrival', (
    tester,
  ) async {
    final gps = _Gps();
    final routes = _Routes(_route());
    addTearDown(gps.changes.close);
    await tester.binding.setSurfaceSize(const Size(390, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var arrivalCalls = 0;
    PositionSample? arrivalReading;
    bool? arrivalDemo;
    await tester.pumpWidget(
      MaterialApp(
        home: CollectorNavigationPage(
          job: _job(),
          positionSource: gps,
          routingService: routes,
          onMarkArrival: (position, {demo = false}) async {
            arrivalCalls++;
            arrivalReading = position;
            arrivalDemo = demo;
            return false;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(routes.directionCalls, 1);
    expect(find.text('Turn left onto Jalan Maju'), findsOneWidget);
    expect(find.text('In about 500 m'), findsOneWidget);
    expect(find.textContaining('2.4 km remaining'), findsOneWidget);
    expect(find.byType(EcoMap), findsNothing);
    expect(find.text('Mark arrival available within 200 m'), findsOneWidget);
    expect(find.textContaining('straight-line from pickup.'), findsOneWidget);
    expect(find.textContaining('Move within 200 m'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
      isNull,
    );

    gps.changes.add(
      PositionSample(
        point: const LatLng(2.5184, 102.8184),
        accuracyMeters: 8,
        sampledAt: DateTime.now(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mark arrival available within 200 m'), findsOneWidget);
    expect(find.textContaining('Move within 200 m'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
      isNull,
    );

    gps.changes.add(
      PositionSample(
        point: const LatLng(2.5190, 102.8190),
        accuracyMeters: 250,
        sampledAt: DateTime.now(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mark arrival available within 200 m'), findsOneWidget);
    expect(
      find.textContaining('GPS accuracy must be +/-100 m'),
      findsOneWidget,
    );
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
      isNull,
    );

    // Arrival needs the same 100 m accuracy the server enforces.
    gps.changes.add(
      PositionSample(
        point: const LatLng(2.5190, 102.8190),
        accuracyMeters: 159,
        sampledAt: DateTime.now(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mark arrival available within 200 m'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
      isNull,
    );

    gps.changes.add(
      PositionSample(
        point: const LatLng(2.5190, 102.8190),
        accuracyMeters: 80,
        sampledAt: DateTime.now(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mark arrival at pickup'), findsOneWidget);
    expect(find.textContaining('Arrival can now be marked'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
      isNotNull,
    );

    gps.changes.add(
      PositionSample(
        point: const LatLng(2.5190, 102.8190),
        accuracyMeters: 8,
        sampledAt: DateTime.now(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Arrive at the pickup point'), findsOneWidget);
    expect(find.text('Mark arrival at pickup'), findsOneWidget);
    await tester.tap(find.text('Mark arrival at pickup'));
    await tester.pumpAndSettle();
    expect(arrivalCalls, 1);
    // The server re-checks the exact reading the Collector saw.
    expect(arrivalReading?.accuracyMeters, 8);
    expect(arrivalDemo, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('demo arrival requires confirmation and bypasses GPS distance', (
    tester,
  ) async {
    final gps = _Gps();
    addTearDown(gps.changes.close);
    await tester.binding.setSurfaceSize(const Size(390, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var arrivalCalls = 0;
    var demoRequested = false;
    await tester.pumpWidget(
      MaterialApp(
        home: CollectorNavigationPage(
          job: _job(),
          positionSource: gps,
          routingService: _Routes(_route()),
          onMarkArrival: (_, {demo = false}) async {
            arrivalCalls++;
            demoRequested = demo;
            return false;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Mark arrival available within 200 m'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
      isNull,
    );
    expect(find.text('Demo: mark arrival'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Demo: mark arrival'));
    await tester.pumpAndSettle();
    expect(find.text('Demo arrival'), findsOneWidget);
    expect(arrivalCalls, 0);
    await tester.tap(find.byTooltip('Close dialog'));
    await tester.pumpAndSettle();
    expect(arrivalCalls, 0);

    await tester.tap(find.text('Demo: mark arrival'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark arrived'));
    await tester.pumpAndSettle();
    expect(arrivalCalls, 1);
    expect(demoRequested, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('navigation keeps road guidance absent when routing fails', (
    tester,
  ) async {
    final gps = _Gps();
    addTearDown(gps.changes.close);
    await tester.binding.setSurfaceSize(const Size(390, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: CollectorNavigationPage(
          job: _job(),
          positionSource: gps,
          routingService: _Routes(null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Road route unavailable'), findsWidgets);
    expect(find.text('Turn left onto Jalan Maju'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    '159 m GPS shows an approximate road route without precise turns',
    (tester) async {
      final gps = _Gps()
        ..currentSample = PositionSample(
          point: const LatLng(2.5100, 102.8100),
          accuracyMeters: 159,
          sampledAt: DateTime.now(),
        );
      final routes = _Routes(_route());
      addTearDown(gps.changes.close);
      await tester.binding.setSurfaceSize(const Size(390, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: CollectorNavigationPage(
            job: _job(),
            positionSource: gps,
            routingService: routes,
            onMarkArrival: (_, {demo = false}) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(routes.directionCalls, 1);
      expect(find.textContaining('Approximate route only'), findsOneWidget);
      expect(find.textContaining('Approx. 2.4 km remaining'), findsOneWidget);
      expect(find.byType(PolylineLayer), findsOneWidget);
      expect(find.text('Turn left onto Jalan Maju'), findsNothing);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('GPS above 500 m does not request a misleading road route', (
    tester,
  ) async {
    final gps = _Gps()
      ..currentSample = PositionSample(
        point: const LatLng(2.5100, 102.8100),
        accuracyMeters: 650,
        sampledAt: DateTime.now(),
      );
    final routes = _Routes(_route());
    addTearDown(gps.changes.close);
    await tester.pumpWidget(
      MaterialApp(
        home: CollectorNavigationPage(
          job: _job(),
          positionSource: gps,
          routingService: routes,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(routes.directionCalls, 0);
    expect(find.textContaining('too inaccurate or stale'), findsOneWidget);
    expect(find.textContaining('remaining'), findsNothing);
  });

  testWidgets('navigation stops guidance when the pickup is no longer active', (
    tester,
  ) async {
    final gps = _Gps();
    final jobs = StreamController<List<CollectionJob>>.broadcast();
    addTearDown(gps.changes.close);
    addTearDown(jobs.close);
    await tester.binding.setSurfaceSize(const Size(390, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var stopped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: CollectorNavigationPage(
          job: _job(),
          positionSource: gps,
          routingService: _Routes(_route()),
          onMarkArrival: (_, {demo = false}) async => false,
          jobsStream: jobs.stream,
          onTaskClosed: () async => stopped = true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Turn left onto Jalan Maju'), findsOneWidget);
    jobs.add([]);
    await tester.pumpAndSettle();
    expect(stopped, isTrue);
    expect(find.text('This pickup is no longer active'), findsOneWidget);
    expect(find.text('Turn left onto Jalan Maju'), findsNothing);
    expect(find.text('Close navigation'), findsOneWidget);
    expect(find.text('Demo: mark arrival'), findsNothing);
  });
}
