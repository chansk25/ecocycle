import 'buyback_accounts_test.dart' as payment_qa;
import 'support/notice_helpers.dart';
import 'support/schedule_fixture.dart';
import 'dart:async';
import 'package:ecocycle/src/models/collector_schedule.dart';
import 'dart:typed_data';

import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/screens/admin/home_collection_admin_page.dart';
import 'package:ecocycle/src/screens/admin/admin_shell.dart';
import 'package:ecocycle/src/screens/collector/home_collection_collector_page.dart';
import 'package:ecocycle/src/screens/collector/collector_shell.dart';
import 'package:ecocycle/src/services/home_collection_store.dart';
import 'package:ecocycle/src/services/collector_position_source.dart';
import 'package:ecocycle/src/services/pickup_tracking_store.dart';
import 'package:ecocycle/src/services/road_routing_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart' show EcoBottomNav;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

const bookingId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const collectorId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
const taskId = 'cccccccc-cccc-cccc-cccc-cccccccccccc';

CollectionJob jobWithStatus(
  String status, {
  bool withPoint = false,
  String deviceName = 'Apple iPhone 16 128GB',
}) => CollectionJob.fromMap({
  'booking_id': bookingId,
  'customer_id': 'dddddddd-dddd-dddd-dddd-dddddddddddd',
  'item_id': 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee',
  'pickup_address': '18 Jalan Maju, Segamat',
  if (withPoint) 'pickup_lat': 2.5200,
  if (withPoint) 'pickup_lng': 102.8200,
  'pickup_date': '2026-10-20',
  'pickup_time': '09:00-11:00',
  'booking_status': status,
  'created_at': '2026-10-18T02:00:00Z',
  'customer_name': 'Customer A',
  'customer_phone': '0123456789',
  'device_name': deviceName,
  'estimated_price': 788,
  'final_price': null,
  'pickup_task_id':
      const {'assigned', 'en_route', 'arrived', 'completed'}.contains(status)
      ? taskId
      : null,
  'collector_id':
      const {'assigned', 'en_route', 'arrived', 'completed'}.contains(status)
      ? collectorId
      : null,
  'task_status':
      const {'assigned', 'en_route', 'arrived', 'completed'}.contains(status)
      ? status
      : null,
  'collector_name': 'Collector B',
});

class FakeCollectionStore implements HomeCollectionStore {
  FakeCollectionStore(this.job);
  CollectionJob job;
  List<CollectionJob> otherJobs = [];
  final calls = <String>[];
  final arrivalPositions = <PositionSample?>[];
  int collectorLoads = 0;
  CollectorAccount collector = const CollectorAccount(
    collectorId: collectorId,
    userId: bookingId,
    name: 'Collector B',
    vehicleNo: 'EC-22',
    availabilityStatus: 'available',
    assignedArea: 'Segamat',
  );

  @override
  Stream<List<CollectionJob>> watchJobs() => Stream.value([job, ...otherJobs]);
  @override
  Future<List<CollectionJob>> loadJobs() async => [job, ...otherJobs];
  @override
  Future<List<CollectorAccount>> loadCollectors() async {
    collectorLoads++;
    return [collector];
  }

  @override
  Future<CollectorAccount?> loadMyCollectorProfile() async =>
      (await loadCollectors()).first;

  @override
  Future<List<CollectorAssignmentOption>> loadAssignmentOptions(
    String bookingId,
  ) async {
    final people = await loadCollectors();
    return people.map((person) {
      final conflict = otherJobs.any(
        (other) =>
            other.collectorId == person.collectorId &&
            other.bookingId != bookingId &&
            other.pickupDate == job.pickupDate &&
            other.pickupTime == job.pickupTime &&
            other.isActive,
      );
      final ready = person.readyForAssignment && !conflict;
      return CollectorAssignmentOption(
        collector: person,
        eligible: ready,
        reason: conflict
            ? 'Already assigned in this slot'
            : ready
            ? null
            : person.missingAssignmentDetails.join(', '),
      );
    }).toList();
  }

  @override
  Future<void> updateCollectorProfile({
    required String vehicleNo,
    required String assignedArea,
    required bool available,
  }) async {}
  @override
  Future<void> decideBooking(String bookingId, String action) async {
    calls.add('decide:$action');
    job = jobWithStatus(action == 'confirm' ? 'confirmed' : 'rejected');
  }

  @override
  Future<void> assignPickup(String bookingId, String collectorId) async {
    calls.add('assign:$collectorId');
    job = jobWithStatus('assigned');
  }

  @override
  Future<void> advancePickup(
    String taskId,
    String nextStatus, {
    Uint8List? proof,
    bool demo = false,
  }) async {
    calls.add(demo ? 'advance:$nextStatus:demo' : 'advance:$nextStatus');
    job = jobWithStatus(nextStatus, withPoint: job.pickupPoint != null);
  }

  /// The code the fake customer shows; anything else is a wrong code.
  String handoverCode = '482913';
  int handoverAttempts = 5;

  @override
  Future<HandoverResult> verifyHandover(
    String taskId, {
    required String code,
    required String deviceSerial,
    bool demo = false,
  }) async {
    calls.add(
      demo ? 'verify:demo:$deviceSerial' : 'verify:$code:$deviceSerial',
    );
    if (demo || code == handoverCode) {
      return HandoverResult(
        verified: true,
        attemptsLeft: handoverAttempts,
        deviceSerial: deviceSerial.toUpperCase(),
        method: demo ? 'demo' : 'code',
      );
    }
    handoverAttempts--;
    return HandoverResult(verified: false, attemptsLeft: handoverAttempts);
  }

  @override
  Future<void> markCashPaid(String taskId) async => calls.add('cash:$taskId');

  @override
  Future<void> markPayoutPaid(String bookingId, String reference) async =>
      calls.add('payout:$reference');

  @override
  Future<void> startDataWipe(String bookingId) async {
    calls.add('wipe-start:$bookingId');
    job = serviceJob(
      'completed',
      extra: {
        'wipe_consented_at': '2026-10-18T02:00:00Z',
        'wipe_certificate_requested': true,
        'wipe_started_at': '2026-10-24T02:00:00Z',
      },
    );
  }

  @override
  Future<void> issueWipeCertificate(String bookingId) async {
    calls.add('certificate:$bookingId');
    job = serviceJob(
      'completed',
      extra: {
        'wipe_consented_at': '2026-10-18T02:00:00Z',
        'wipe_certificate_requested': true,
        'wipe_started_at': '2026-10-24T02:00:00Z',
        'wipe_completed_at': '2026-10-24T03:00:00Z',
        'wipe_certified_at': '2026-10-24T03:00:00Z',
      },
    );
  }

  @override
  Future<void> markArrival(
    String taskId, {
    PositionSample? position,
    bool demo = false,
  }) async {
    calls.add(demo ? 'arrive:demo' : 'arrive:gps');
    arrivalPositions.add(position);
    job = jobWithStatus('arrived', withPoint: job.pickupPoint != null);
  }

  @override
  Future<void> finalizePrice(
    String bookingId,
    double price,
    String note,
  ) async {}
  @override
  Future<String> signedProofUrl(String path) async =>
      'https://example.com/proof';
}

class FakePositionSource implements CollectorPositionSource {
  final updatesController = StreamController<PositionSample>.broadcast();
  Object? currentError;
  double currentAccuracy = 8;
  int currentCalls = 0;

  @override
  Future<PositionSample> current() async {
    currentCalls++;
    if (currentError != null) throw currentError!;
    return PositionSample(
      point: const LatLng(2.5149, 102.8158),
      accuracyMeters: currentAccuracy,
      sampledAt: DateTime.now(),
    );
  }

  @override
  Stream<PositionSample> updates() => updatesController.stream;
}

class FakeTrackingStore implements PickupTrackingStore {
  final published = <String>[];
  final samples = <PositionSample>[];
  final paused = <String>[];

  @override
  Stream<PickupTrackingDetails?> watchDetails(String bookingId) =>
      const Stream.empty();
  @override
  Stream<PickupTrackingLocation?> watchLocation(String bookingId) =>
      const Stream.empty();
  @override
  Future<void> record(String pickupTaskId, List<PositionSample> batch) async {
    published.add(pickupTaskId);
    samples.addAll(batch);
  }

  @override
  Future<void> pause(String pickupTaskId) async {
    paused.add(pickupTaskId);
  }
}

class FakeDirections implements RoadRoutingService {
  @override
  Future<RoadRoute?> route(LatLng origin, LatLng destination) async =>
      directions(origin, destination);

  @override
  Future<RoadRoute?> directions(LatLng origin, LatLng destination) async =>
      RoadRoute(
        points: [origin, destination],
        distanceMeters: 1200,
        durationSeconds: 240,
        steps: [
          RoadStep(type: 'depart', point: origin, distanceMeters: 1200),
          RoadStep(type: 'arrive', point: destination, distanceMeters: 0),
        ],
      );
}

String _ymd(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// [jobWithStatus] with extra fields from service_flow_setup.sql.
CollectionJob serviceJob(
  String status, {
  DateTime? pickupDate,
  Map<String, dynamic> extra = const {},
}) {
  final base = jobWithStatus(status);
  return CollectionJob.fromMap({
    'booking_id': base.bookingId,
    'customer_id': base.customerId,
    'item_id': base.itemId,
    'pickup_address': base.pickupAddress,
    'pickup_date': _ymd(pickupDate ?? base.pickupDate),
    'pickup_time': base.pickupTime,
    'booking_status': status,
    'created_at': '2026-10-18T02:00:00Z',
    'customer_name': base.customerName,
    'device_name': base.deviceName,
    'estimated_price': base.estimatedPrice,
    'pickup_task_id': taskId,
    'collector_id': collectorId,
    'task_status': status,
    'collector_name': 'Collector B',
    ...extra,
  });
}

void main() {
  test('dictionary booking and pickup fields parse without losing values', () {
    final job = jobWithStatus('en_route');
    expect(job.bookingId, bookingId);
    expect(job.customerId, isNotEmpty);
    expect(job.itemId, isNotEmpty);
    expect(job.pickupAddress, '18 Jalan Maju, Segamat');
    expect(job.pickupDate, DateTime(2026, 10, 20));
    expect(job.pickupTime, '09:00-11:00');
    expect(job.bookingStatus, 'en_route');
    expect(job.createdAt, isA<DateTime>());
    expect(job.pickupTaskId, taskId);
    expect(job.collectorId, collectorId);
    expect(job.taskStatus, 'en_route');
    expect(job.estimatedPrice, 788);
    expect(job.isActive, isTrue);
  });

  test('collector needs vehicle, area and availability to be assigned', () {
    const incomplete = CollectorAccount(
      collectorId: collectorId,
      userId: bookingId,
      name: 'Collector B',
      availabilityStatus: 'available',
    );
    expect(incomplete.readyForAssignment, isFalse);
    expect(incomplete.missingAssignmentDetails, [
      'vehicle number is missing',
      'assigned area is missing',
    ]);
    expect(collectionStatusLabel('arrived'), 'At pickup');
  });

  testWidgets('admin reloads collector status before every assignment', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = FakeCollectionStore(jobWithStatus('confirmed'));
    store.collector = const CollectorAccount(
      collectorId: collectorId,
      userId: bookingId,
      name: 'Collector B',
      availabilityStatus: 'unavailable',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HomeCollectionAdminPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(store.collectorLoads, 1);
    store.collector = const CollectorAccount(
      collectorId: collectorId,
      userId: bookingId,
      name: 'Collector B',
      vehicleNo: 'EC-22',
      availabilityStatus: 'available',
      assignedArea: 'Segamat',
    );
    await tester.ensureVisible(find.text('Assign collector'));
    await tapAfterNotice(tester, find.text('Assign collector'));
    await tester.pumpAndSettle();
    expect(store.collectorLoads, 2);
    expect(find.text('Available collector'), findsOneWidget);
    await tapAfterNotice(tester, find.text('Assign').last);
    await tester.pumpAndSettle();
    expect(store.calls, contains('assign:$collectorId'));
  });

  testWidgets('admin cannot assign a collector in a conflicting slot', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = FakeCollectionStore(jobWithStatus('confirmed'));
    store.otherJobs = [
      CollectionJob(
        bookingId: 'another-booking',
        customerId: 'another-customer',
        itemId: 'another-item',
        pickupAddress: '20 Jalan Maju, Segamat',
        pickupDate: DateTime(2026, 10, 20),
        pickupTime: '09:00-11:00',
        bookingStatus: 'assigned',
        createdAt: DateTime(2026, 10, 18),
        customerName: 'Customer B',
        deviceName: 'Samsung Galaxy S22',
        collectorId: collectorId,
        taskStatus: 'assigned',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HomeCollectionAdminPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Assign collector'));
    await tapAfterNotice(tester, find.text('Assign collector'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Already assigned in this slot'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Assign'))
          .onPressed,
      isNull,
    );
    expect(store.calls, isNot(contains('assign:$collectorId')));
  });

  testWidgets('admin sees the missing collector shift details', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = FakeCollectionStore(jobWithStatus('confirmed'));
    store.collector = const CollectorAccount(
      collectorId: collectorId,
      userId: bookingId,
      name: 'Collector B',
      availabilityStatus: 'unavailable',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HomeCollectionAdminPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Assign collector'));
    await tapAfterNotice(tester, find.text('Assign collector'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('No collector can take this slot.'),
      findsOneWidget,
    );
    expect(
      find.textContaining('availability is not Available'),
      findsOneWidget,
    );
    expect(find.textContaining('vehicle number is missing'), findsOneWidget);
    expect(find.textContaining('assigned area is missing'), findsOneWidget);
  });

  testWidgets('admin confirms a pending booking and can then assign it', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = FakeCollectionStore(jobWithStatus('pending'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HomeCollectionAdminPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Customer A'), findsOneWidget);
    await tester.ensureVisible(find.text('Confirm'));
    await tapAfterNotice(tester, find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(store.calls, contains('decide:confirm'));
    expect(find.text('Assign collector'), findsOneWidget);
  });

  testWidgets('collector advances only the assigned task', (tester) async {
    final store = FakeCollectionStore(jobWithStatus('assigned'));
    final position = FakePositionSource();
    final tracking = FakeTrackingStore();
    addTearDown(position.updatesController.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionCollectorPage(
            view: 0,
            store: store,
            trackingStore: tracking,
            positionSource: position,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('18 Jalan Maju, Segamat'), findsOneWidget);
    await Scrollable.ensureVisible(
      tester.element(find.text('Start journey')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('Start journey'));
    await tester.pumpAndSettle();
    await tester.pump();
    await tester.pump();
    expect(store.calls, contains('advance:en_route'));
    expect(find.textContaining('Journey started, but'), findsNothing);
    expect(find.text('Mark arrival'), findsOneWidget);
    expect(tracking.published, [taskId]);
    expect(find.text('Pause live location'), findsOneWidget);
    await tester.ensureVisible(find.text('Pause live location'));
    expect(
      tester
          .widget<OutlinedButton>(
            find.ancestor(
              of: find.text('Pause live location'),
              matching: find.byType(OutlinedButton),
            ),
          )
          .onPressed,
      isNotNull,
    );
    await tapAfterNotice(tester, find.text('Pause live location'));
    await tester.pumpAndSettle();
    expect(tracking.paused, [taskId]);
    expect(find.text('Share live location'), findsOneWidget);
  });

  testWidgets('every GPS sample is stored and none is dropped', (tester) async {
    final store = FakeCollectionStore(jobWithStatus('assigned'));
    final position = FakePositionSource();
    final tracking = FakeTrackingStore();
    addTearDown(position.updatesController.close);
    final schedule = MemoryScheduleStore()..onlySelf = true;
    Widget view(int index) => MaterialApp(
      home: Scaffold(
        body: HomeCollectionCollectorPage(
          view: index,
          store: store,
          trackingStore: tracking,
          positionSource: position,
          scheduleStore: schedule,
        ),
      ),
    );
    await tester.pumpWidget(view(0));
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(find.text('Start journey')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('Start journey'));
    await tester.pumpAndSettle();
    expect(tracking.samples, hasLength(1));

    await dismissNotice(tester);
    await tester.pumpWidget(view(2));
    await tester.pumpAndSettle();
    expect(find.text('My schedule'), findsOneWidget);
    expect(tracking.paused, isEmpty);
    final start = DateTime.now();
    for (var i = 1; i <= 5; i++) {
      position.updatesController.add(
        PositionSample(
          point: LatLng(2.5149 + i * 0.0005, 102.8158),
          accuracyMeters: 5,
          sampledAt: start.add(Duration(seconds: i)),
        ),
      );
      await tester.pump();
    }
    // Samples between uploads wait in the queue instead of being skipped.
    expect(tracking.samples, hasLength(1));

    await tester.pumpWidget(view(0));
    await tester.pumpAndSettle();
    final pause = find.text('Pause live location');
    await Scrollable.ensureVisible(tester.element(pause), alignment: 0.5);
    await tester.pumpAndSettle();
    expect(pause.hitTestable(), findsOneWidget);
    await tapAfterNotice(tester, find.text('Pause live location'));
    await tester.pumpAndSettle();
    expect(tracking.samples, hasLength(6));
    expect(tracking.samples.skip(1).map((s) => s.sampledAt).toList(), [
      for (var i = 1; i <= 5; i++) start.add(Duration(seconds: i)),
    ]);
    expect(tracking.paused, [taskId]);
  });

  testWidgets('arrival sends the current GPS reading for the server check', (
    tester,
  ) async {
    final store = FakeCollectionStore(jobWithStatus('en_route'));
    final position = FakePositionSource();
    final tracking = FakeTrackingStore();
    addTearDown(position.updatesController.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionCollectorPage(
            view: 0,
            store: store,
            trackingStore: tracking,
            positionSource: position,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(find.text('Mark arrival')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('Mark arrival'));
    await tester.pumpAndSettle();
    expect(store.calls, ['arrive:gps']);
    expect(store.arrivalPositions.single?.accuracyMeters, 8);
  });

  testWidgets('collector cannot start tracking without device location', (
    tester,
  ) async {
    final store = FakeCollectionStore(jobWithStatus('assigned'));
    final position = FakePositionSource()
      ..currentError = const PositionSourceException('Location is off.');
    final tracking = FakeTrackingStore();
    addTearDown(position.updatesController.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionCollectorPage(
            view: 0,
            store: store,
            trackingStore: tracking,
            positionSource: position,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await Scrollable.ensureVisible(
      tester.element(find.text('Start journey')),
      alignment: .5,
    );
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('Start journey'));
    await tester.pump();
    expect(store.calls, isEmpty);
    expect(tracking.published, isEmpty);
    expect(find.text('Location is off.'), findsOneWidget);
  });

  testWidgets('collector starts sharing and opens in-app pickup navigation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 780));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = FakeCollectionStore(
      jobWithStatus('assigned', withPoint: true),
    );
    final position = FakePositionSource();
    final tracking = FakeTrackingStore();
    addTearDown(position.updatesController.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionCollectorPage(
            view: 0,
            store: store,
            trackingStore: tracking,
            positionSource: position,
            routingService: FakeDirections(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final start = find.text('Start journey & navigate');
    await tester.scrollUntilVisible(
      start,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(start.hitTestable(), findsOneWidget);
    await tapAfterNotice(tester, start);
    await tester.pumpAndSettle();
    expect(store.calls, contains('advance:en_route'));
    expect(tracking.published, [taskId]);
    expect(find.text('Navigate to pickup'), findsOneWidget);
    expect(find.text('Arrive at the pickup point'), findsOneWidget);
  });

  testWidgets('collector previews actual GPS without publishing it', (
    tester,
  ) async {
    final source = FakePositionSource()..currentAccuracy = 150;
    final tracking = FakeTrackingStore();
    addTearDown(source.updatesController.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionCollectorPage(
            view: 1,
            store: FakeCollectionStore(
              jobWithStatus('assigned', withPoint: true),
            ),
            trackingStore: tracking,
            positionSource: source,
            routingService: FakeDirections(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('Measure route from my GPS'));
    await tester.pumpAndSettle();
    expect(source.currentCalls, 1);
    expect(tracking.published, isEmpty);
    expect(
      find.text(
        'One-time GPS preview. Start the journey to share live location.',
      ),
      findsOneWidget,
    );
    expect(find.text('Refresh my GPS point'), findsOneWidget);
    expect(find.textContaining('Approx. 1.2 km by road'), findsOneWidget);
  });

  testWidgets('staff pages fit a narrow phone viewport', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = FakeCollectionStore(jobWithStatus('assigned'));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionCollectorPage(view: 0, store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HomeCollectionAdminPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final (status, actionLabel, expectedCall) in [
    ('assigned', 'Start journey', 'advance:en_route'),
    ('en_route', 'Mark arrival', 'arrive:gps'),
  ]) {
    testWidgets('small-phone $actionLabel stays ahead of appraisal evidence', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final store = FakeCollectionStore(jobWithStatus(status));
      final position = FakePositionSource();
      final tracking = FakeTrackingStore();
      addTearDown(position.updatesController.close);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeCollectionCollectorPage(
              view: 0,
              store: store,
              trackingStore: tracking,
              positionSource: position,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final action = find.text(actionLabel);
      final evidence = find.text('Customer photo & check');
      expect(action, findsOneWidget);
      expect(evidence, findsOneWidget);
      // Optional evidence must not push the primary pickup action down.
      expect(
        tester.getRect(action).bottom,
        lessThan(tester.getRect(evidence).top),
      );
      // On short screens, scrolling is a real part of the user interaction.
      // Pump the new viewport before checking hit testing and tapping.
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
      await tapAfterNotice(tester, action);
      await tester.pumpAndSettle();

      expect(store.calls, [expectedCall]);
      if (status == 'assigned') {
        expect(tracking.published, [taskId]);
      } else {
        expect(store.arrivalPositions.single?.accuracyMeters, 8);
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final dark in [false, true]) {
    testWidgets(
      'collector nav limits touch feedback to the green icon pill (dark=$dark)',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.dark : AppTheme.light,
            home: CollectorShell(
              collectionStore: FakeCollectionStore(jobWithStatus('assigned')),
              scheduleStore: MemoryScheduleStore()..onlySelf = true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final nav = find.byType(EcoBottomNav);
        final tabs = find.descendant(of: nav, matching: find.byType(InkWell));
        expect(tabs, findsNWidgets(4));
        for (final button in tester.widgetList<InkWell>(tabs)) {
          expect(
            button.overlayColor?.resolve({WidgetState.pressed}),
            Colors.transparent,
          );
          expect(button.splashFactory, NoSplash.splashFactory);
        }
        Color? pillColor(int tab) {
          final pill = tester.widget<AnimatedContainer>(
            find.descendant(
              of: tabs.at(tab),
              matching: find.byType(AnimatedContainer),
            ),
          );
          return (pill.decoration! as BoxDecoration).color;
        }

        final green = AppColors.green.withValues(alpha: 0.13);
        expect(pillColor(1), Colors.transparent);
        final routeLabel = find.descendant(
          of: nav,
          matching: find.text('Schedule'),
        );
        final touch = await tester.startGesture(tester.getCenter(routeLabel));
        await tester.pump(const Duration(milliseconds: 200));
        expect(pillColor(1), green);
        await touch.up();
        await tester.pumpAndSettle();
        expect(find.text('My schedule'), findsOneWidget);
        expect(pillColor(1), green);
        expect(pillColor(0), Colors.transparent);
      },
    );
  }

  testWidgets('collector navigation opens four tabs with route under Tasks', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = FakeCollectionStore(jobWithStatus('assigned'));
    await tester.pumpWidget(
      MaterialApp(
        home: CollectorShell(
          collectionStore: store,
          scheduleStore: MemoryScheduleStore()..onlySelf = true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('My tasks'), findsOneWidget);
    await tapAfterNotice(tester, find.text('View route'));
    await tester.pumpAndSettle();
    expect(find.text('Scheduled stops'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('My tasks'), findsOneWidget);
    await tapAfterNotice(tester, find.text('Schedule'));
    await tester.pumpAndSettle();
    expect(find.text('My schedule'), findsOneWidget);
    await tapAfterNotice(tester, find.text('History').first);
    await tester.pumpAndSettle();
    expect(find.text('Pickup history'), findsOneWidget);
    await tapAfterNotice(tester, find.text('Me').first);
    await tester.pumpAndSettle();
    expect(find.text('Work details'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('admin desktop dashboard opens live collection dispatch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = FakeCollectionStore(jobWithStatus('pending'));
    await tester.pumpWidget(
      MaterialApp(
        home: AdminShell(
          collectionStore: store,
          collectorAccountStore: payment_qa.MemoryCollectorAccounts(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Operations Dashboard'), findsOneWidget);
    await tapAfterNotice(tester, find.text('Home Collection').first);
    await tester.pumpAndSettle();
    expect(find.text('Collection Dispatch'), findsOneWidget);
    expect(find.text('Pickup assignment queue'), findsOneWidget);
    expect(find.text('Confirm'), findsOneWidget);
    await tapAfterNotice(tester, find.text('Collectors').first);
    await tester.pumpAndSettle();
    expect(find.text('Collector Team'), findsOneWidget);
    expect(find.text('Collector B'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('collector cannot start a journey before the pickup date', (
    tester,
  ) async {
    final store = FakeCollectionStore(
      serviceJob(
        'assigned',
        pickupDate: DateTime.now().add(const Duration(days: 3)),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionCollectorPage(
            view: 0,
            store: store,
            trackingStore: FakeTrackingStore(),
            positionSource: FakePositionSource(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final locked = find.textContaining('Starts on');
    expect(locked, findsOneWidget);
    expect(find.text('Start journey'), findsNothing);
    expect(find.text('Start journey & navigate'), findsNothing);
    // Debug builds keep a demo start; the server checks its demo switch.
    final demo = find.text('Demo: start today');
    await tester.scrollUntilVisible(
      demo,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(demo.hitTestable(), findsOneWidget);
    await tapAfterNotice(tester, demo);
    await tester.pumpAndSettle();
    expect(store.calls, contains('advance:en_route:demo'));
  });

  testWidgets('collector verifies the handover code before the device check', (
    tester,
  ) async {
    final store = FakeCollectionStore(
      serviceJob(
        'arrived',
        extra: {'wipe_consented_at': '2026-10-18T02:00:00Z'},
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionCollectorPage(
            view: 0,
            store: store,
            trackingStore: FakeTrackingStore(),
            positionSource: FakePositionSource(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final verify = find.widgetWithText(FilledButton, 'Verify handover');
    expect(find.text('Start inspection'), findsNothing);
    await tester.ensureVisible(verify);
    await tapAfterNotice(tester, verify);
    await tester.pumpAndSettle();
    expect(find.text('Pickup verification'), findsOneWidget);
    await enterAfterNotice(
      tester,
      find.byKey(const Key('handover-code-field')),
      '111111',
    );
    await enterAfterNotice(
      tester,
      find.byKey(const Key('handover-serial-field')),
      'sn 12345',
    );
    await tester.ensureVisible(find.byKey(const Key('verify-handover')));
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.byKey(const Key('verify-handover')));
    await tester.pumpAndSettle();
    expect(find.text('Wrong code. 4 tries left.'), findsOneWidget);
    expect(store.calls, contains('verify:111111:sn12345'));

    await enterAfterNotice(
      tester,
      find.byKey(const Key('handover-code-field')),
      '482913',
    );
    await tester.ensureVisible(find.byKey(const Key('verify-handover')));
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.byKey(const Key('verify-handover')));
    await tester.pumpAndSettle();
    expect(store.calls, contains('verify:482913:sn12345'));
    expect(find.byKey(const Key('verify-handover')), findsNothing);
    expect(find.text('Pickup verification'), findsNothing);
    expect(find.text('Start inspection'), findsOneWidget);
    expect(find.text('Verify handover'), findsNothing);
  });

  testWidgets('collector records a cash payout after the offer is accepted', (
    tester,
  ) async {
    final store = FakeCollectionStore(
      serviceJob(
        'completed',
        extra: {
          'payout_method': 'cash',
          'payout_status': 'pending',
          'payout_amount': 788,
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionCollectorPage(
            view: 3,
            store: store,
            trackingStore: FakeTrackingStore(),
            positionSource: FakePositionSource(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.text('Mark cash paid · RM 788.00');
    await tester.ensureVisible(button);
    await tapAfterNotice(tester, button);
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('Cash paid'));
    await tester.pumpAndSettle();
    expect(store.calls, contains('cash:$taskId'));
  });

  testWidgets('admin cannot record a cash payout', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = FakeCollectionStore(
      serviceJob(
        'completed',
        extra: {
          'payout_method': 'cash',
          'payout_status': 'pending',
          'payout_amount': 700,
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HomeCollectionAdminPage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('History'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Cash on collection'), findsOneWidget);
    expect(find.text('Mark payout paid'), findsNothing);
  });

  testWidgets('admin opens transfer management and issues a wipe certificate', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = FakeCollectionStore(
      serviceJob(
        'completed',
        extra: {
          'payout_method': 'duitnow',
          'payout_status': 'pending',
          'payout_amount': 700,
          'payout_account_name': 'Customer A',
          'payout_account_ref': '0123456789',
          'wipe_consented_at': '2026-10-18T02:00:00Z',
          'wipe_certificate_requested': true,
          'handover_verified_at': '2026-10-20T03:00:00Z',
          'handover_method': 'code',
          'device_serial': 'SN12345',
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionAdminPage(
            store: store,
            payoutStore: payment_qa.MemoryPayoutStore(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('History'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('DuitNow transfer · Customer A'),
      findsOneWidget,
    );
    expect(find.text('Code matched · SN12345'), findsOneWidget);

    await tester.ensureVisible(find.text('Mark payout paid'));
    await tapAfterNotice(tester, find.text('Mark payout paid'));
    await tester.pumpAndSettle();
    expect(find.text('Buyback payment'), findsOneWidget);
    expect(find.text('Record successful transfer'), findsOneWidget);
    expect(store.calls.where((c) => c.startsWith('payout:')), isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Complete wipe & issue certificate'), findsNothing);
    await tester.ensureVisible(find.text('Start data wipe'));
    await tapAfterNotice(tester, find.text('Start data wipe'));
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('Confirm start'));
    await tester.pumpAndSettle();
    expect(store.calls, contains('wipe-start:$bookingId'));
    expect(find.text('Data wipe in progress at facility'), findsOneWidget);
    expect(find.text('Start data wipe'), findsNothing);
    await tester.ensureVisible(find.text('Complete wipe & issue certificate'));
    await tapAfterNotice(
      tester,
      find.text('Complete wipe & issue certificate'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Confirm actual wipe completion'), findsOneWidget);
    expect(store.calls, isNot(contains('certificate:$bookingId')));
    await tapAfterNotice(
      tester,
      find.text('Wipe completed — issue certificate'),
    );
    await tester.pumpAndSettle();
    expect(store.calls, contains('certificate:$bookingId'));
    expect(find.text('Data wipe certificate issued'), findsOneWidget);
    expect(find.text('Complete wipe & issue certificate'), findsNothing);
  });
}
