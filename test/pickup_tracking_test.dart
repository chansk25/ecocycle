import 'dart:async';
import 'dart:convert';

import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/screens/customer/live_tracking_page.dart';
import 'package:ecocycle/src/services/pickup_tracking_store.dart';
import 'package:ecocycle/src/services/road_routing_service.dart';
import 'package:ecocycle/src/widgets/eco_map.dart';
import 'package:ecocycle/src/widgets/road_route_map.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const bookingId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const taskId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

class _FakeTrackingStore implements PickupTrackingStore {
  _FakeTrackingStore(this.details, this.location);

  final PickupTrackingDetails details;
  final PickupTrackingLocation? location;

  @override
  Stream<PickupTrackingDetails?> watchDetails(String bookingId) =>
      Stream.value(details);
  @override
  Stream<PickupTrackingLocation?> watchLocation(String bookingId) =>
      Stream.value(location);
  @override
  Future<void> record(
    String pickupTaskId,
    List<PositionSample> samples,
  ) async {}
  @override
  Future<void> pause(String pickupTaskId) async {}
}

class _FakeRoutes implements RoadRoutingService {
  @override
  Future<RoadRoute?> route(LatLng origin, LatLng destination) async =>
      RoadRoute(
        points: [origin, destination],
        distanceMeters: 1200,
        durationSeconds: 240,
      );

  @override
  Future<RoadRoute?> directions(LatLng origin, LatLng destination) =>
      route(origin, destination);
}

PickupTrackingDetails _details(String status, {LatLng? pickupPoint}) =>
    PickupTrackingDetails(
      bookingId: bookingId,
      bookingStatus: status,
      pickupAddress: '18 Jalan Maju, Segamat',
      pickupDate: DateTime(2026, 10, 20),
      pickupTime: '09:00-11:00',
      pickupTaskId: taskId,
      collectorName: 'Collector B',
      vehicleNo: 'EC-22',
      pickupPoint: pickupPoint,
    );

void main() {
  test('tracking row parses a live GPS point and expires after 40 seconds', () {
    final now = DateTime.now();
    final row = PickupTrackingLocation.fromMap({
      'booking_id': bookingId,
      'pickup_task_id': taskId,
      'latitude': 2.5149,
      'longitude': 102.8158,
      'accuracy_m': 7.5,
      'sampled_at': now.toUtc().toIso8601String(),
      'updated_at': now.toUtc().toIso8601String(),
      'sharing_active': true,
    });
    expect(row.point, const LatLng(2.5149, 102.8158));
    expect(row.accuracyMeters, 7.5);
    expect(row.isFreshAt(now.add(const Duration(seconds: 39))), isTrue);
    expect(row.isFreshAt(now.add(const Duration(seconds: 40))), isFalse);
    expect(row.canShowPointAt(now.add(const Duration(seconds: 119))), isTrue);
    expect(row.canShowPointAt(now.add(const Duration(minutes: 2))), isFalse);
    expect(row.isFreshAt(now.subtract(const Duration(minutes: 1))), isFalse);
  });

  test('tracking can parse an old booking with no pickup coordinates', () {
    final row = PickupTrackingDetails.fromMap({
      'booking_id': bookingId,
      'booking_status': 'assigned',
      'pickup_address': '18 Jalan Maju, Segamat',
      'pickup_date': '2026-10-20',
      'pickup_time': '09:00-11:00',
      'pickup_task_id': taskId,
      'collector_name': 'Collector B',
      'vehicle_no': 'EC-22',
    });
    expect(row.pickupPoint, isNull);
    expect(row.isInProgress, isFalse);
  });

  testWidgets('customer sees assignment and waiting-for-GPS state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: LiveTrackingPage(
          bookingId: bookingId,
          store: _FakeTrackingStore(_details('assigned'), null),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Collector B'), findsOneWidget);
    expect(find.text('EC-22'), findsOneWidget);
    expect(
      find.text('Collector assigned. Tracking begins when the journey starts.'),
      findsOneWidget,
    );
    expect(find.text('Straight-line distance'), findsNothing);
  });

  testWidgets('completed pickup never displays its previous location', (
    tester,
  ) async {
    final location = PickupTrackingLocation(
      bookingId: bookingId,
      pickupTaskId: taskId,
      sharingActive: true,
      updatedAt: DateTime.now(),
      point: const LatLng(2.5149, 102.8158),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: LiveTrackingPage(
          bookingId: bookingId,
          store: _FakeTrackingStore(_details('completed'), location),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Pickup completed. Location sharing has ended.'),
      findsOneWidget,
    );
    expect(find.text('Straight-line distance'), findsNothing);
  });

  testWidgets('inspection stops tracking while customer reviews the offer', (
    tester,
  ) async {
    final location = PickupTrackingLocation(
      bookingId: bookingId,
      pickupTaskId: taskId,
      sharingActive: true,
      updatedAt: DateTime.now(),
      point: const LatLng(2.5149, 102.8158),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: LiveTrackingPage(
          bookingId: bookingId,
          store: _FakeTrackingStore(_details('awaiting_customer'), location),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Review offer'), findsOneWidget);
    expect(
      find.text(
        'Inspection submitted. Review the final offer in Activity. '
        'Location sharing has ended.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Waiting for the collector\'s first GPS update.'),
      findsNothing,
    );
  });

  testWidgets('visit exception hides the collector map and live position', (
    tester,
  ) async {
    final location = PickupTrackingLocation(
      bookingId: bookingId,
      pickupTaskId: taskId,
      sharingActive: true,
      updatedAt: DateTime.now(),
      point: const LatLng(2.5149, 102.8158),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: LiveTrackingPage(
          bookingId: bookingId,
          store: _FakeTrackingStore(_details('exception_review'), location),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Visit exception'), findsOneWidget);
    expect(
      find.text(
        'A visit exception was reported. Review it in Activity. '
        'Location sharing has ended.',
      ),
      findsOneWidget,
    );
    expect(find.text('Last known position'), findsNothing);
    expect(find.text('Collector location is live.'), findsNothing);
    expect(find.byType(EcoMap), findsNothing);
    expect(find.byType(RoadRouteMap), findsNothing);
  });

  testWidgets('old GPS coordinate is hidden when sharing times out', (
    tester,
  ) async {
    final location = PickupTrackingLocation(
      bookingId: bookingId,
      pickupTaskId: taskId,
      sharingActive: true,
      updatedAt: DateTime.now().subtract(const Duration(minutes: 3)),
      point: const LatLng(2.5149, 102.8158),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: LiveTrackingPage(
          bookingId: bookingId,
          store: _FakeTrackingStore(_details('en_route'), location),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Location unavailable. Waiting for a new GPS update.'),
      findsOneWidget,
    );
    expect(find.text('Straight-line distance'), findsNothing);
  });

  testWidgets('customer sees an approximate road route with 159 m live GPS', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 840));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final location = PickupTrackingLocation(
      bookingId: bookingId,
      pickupTaskId: taskId,
      sharingActive: true,
      updatedAt: DateTime.now(),
      point: const LatLng(2.5149, 102.8158),
      accuracyMeters: 159,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: LiveTrackingPage(
          bookingId: bookingId,
          store: _FakeTrackingStore(
            _details('en_route', pickupPoint: const LatLng(2.5200, 102.8200)),
            location,
          ),
          routingService: _FakeRoutes(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(RoadRouteMap), findsOneWidget);
    expect(find.textContaining('Approx. 1.2 km by road'), findsOneWidget);
    expect(tester.widget<EcoMap>(find.byType(EcoMap)).route, hasLength(2));
    expect(find.textContaining('approximate position'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('customer does not get a road route from 650 m GPS', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 840));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final location = PickupTrackingLocation(
      bookingId: bookingId,
      pickupTaskId: taskId,
      sharingActive: true,
      updatedAt: DateTime.now(),
      point: const LatLng(2.5149, 102.8158),
      accuracyMeters: 650,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: LiveTrackingPage(
          bookingId: bookingId,
          store: _FakeTrackingStore(
            _details('en_route', pickupPoint: const LatLng(2.5200, 102.8200)),
            location,
          ),
          routingService: _FakeRoutes(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(RoadRouteMap), findsNothing);
    expect(find.textContaining('too inaccurate'), findsOneWidget);
  });

  test('collector RPC sends a recent GPS sample and can pause sharing', () async {
    final requests = <http.Request>[];
    String tokenPart(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    final token =
        '${tokenPart({'alg': 'HS256'})}.'
        '${tokenPart({'sub': bookingId, 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        requests.add(request);
        final body = request.url.path.endsWith('/token')
            ? {
                'access_token': token,
                'refresh_token': 'refresh',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': {
                  'id': bookingId,
                  'email': 'collector@example.com',
                  'aud': 'authenticated',
                  'app_metadata': <String, dynamic>{},
                  'user_metadata': <String, dynamic>{},
                  'created_at': '2026-10-01T00:00:00Z',
                },
              }
            : null;
        return http.Response(
          jsonEncode(body),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    addTearDown(client.dispose);
    await client.auth.signInWithPassword(
      email: 'collector@example.com',
      password: 'GoodPass9',
    );
    final store = SupabasePickupTrackingStore(client);
    final sample = PositionSample(
      point: const LatLng(2.5149, 102.8158),
      accuracyMeters: 8,
      sampledAt: DateTime.utc(2026, 10, 18, 4),
    );
    await store.record(taskId, [sample]);
    expect(
      requests.last.url.path,
      endsWith('/collector_record_pickup_locations'),
    );
    expect(jsonDecode(requests.last.body), {
      'p_pickup_task_id': taskId,
      'p_points': [
        {
          'latitude': 2.5149,
          'longitude': 102.8158,
          'accuracy_m': 8,
          'sampled_at': '2026-10-18T04:00:00.000Z',
        },
      ],
    });
    final trip = List.generate(
      SupabasePickupTrackingStore.maxBatch + 5,
      (i) => PositionSample(
        point: const LatLng(2.5149, 102.8158),
        accuracyMeters: 8,
        sampledAt: DateTime.utc(2026, 10, 18, 4).add(Duration(seconds: i)),
      ),
    );
    final before = requests.length;
    await store.record(taskId, trip);
    // Long offline stretches are sent in server-sized batches, none dropped.
    final batches = requests.sublist(before);
    expect(batches, hasLength(2));
    expect(
      batches
          .map((r) => (jsonDecode(r.body)['p_points'] as List).length)
          .toList(),
      [SupabasePickupTrackingStore.maxBatch, 5],
    );
    await store.pause(taskId);
    expect(
      requests.last.url.path,
      endsWith('/collector_pause_pickup_location'),
    );
    expect(jsonDecode(requests.last.body), {'p_pickup_task_id': taskId});
  });
}
