import 'package:ecocycle/src/models/booking_data.dart';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/models/pickup_exception_data.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/screens/collector/pickup_exception_report_page.dart';
import 'package:ecocycle/src/screens/customer/pickup_exception_page.dart';
import 'package:ecocycle/src/services/collector_position_source.dart';
import 'package:ecocycle/src/services/pickup_exception_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

const _bookingId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const _taskId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

PickupExceptionCase _visit(String status) => PickupExceptionCase.fromMap({
  'booking_id': _bookingId,
  'booking_status': status == 'closed' ? 'cancelled' : 'exception_review',
  'pickup_task_id': _taskId,
  'reason_code': 'no_show',
  'reported_at': '2026-10-18T04:00:00Z',
  'case_status': status,
  'pickup_address': '18 Jalan Maju, Segamat',
  'pickup_lat': 2.5200,
  'pickup_lng': 102.8200,
  'device_name': 'Apple iPhone 16 128GB',
  'collector_note': 'No response at the door after two calls.',
  'gps_accuracy_m': 12,
  'distance_to_pickup_m': 24,
  'contact_attempts': [
    {'method': 'call', 'attempted_at': '2026-10-18T04:01:00Z'},
    {'method': 'doorbell', 'attempted_at': '2026-10-18T04:05:00Z'},
  ],
});

class _FakeExceptionStore implements PickupExceptionStore {
  PickupExceptionCase visit = _visit('awaiting_customer');
  final contacts = <String>[];
  String? response;
  String? responseNote;
  String? reportReason;
  PositionSample? reportedPosition;
  bool? reportedDemo;
  DateTime arrivedAt = DateTime.now();
  List<PickupContactAttempt>? attempts;

  @override
  Future<DateTime?> arrivalTime(String taskId) async => arrivedAt;

  @override
  Future<void> logContact(String taskId, String method) async {
    contacts.add(method);
  }

  @override
  Future<List<PickupContactAttempt>> contactAttempts(String taskId) async =>
      attempts ?? visit.contactAttempts;

  @override
  Future<void> report({
    required String taskId,
    required String reasonCode,
    required String note,
    required PositionSample? position,
    bool demo = false,
  }) async {
    reportReason = reasonCode;
    reportedPosition = position;
    reportedDemo = demo;
  }

  @override
  Future<void> cancelBeforeInspection(String bookingId, String reason) async {}

  @override
  Future<PickupExceptionCase?> customerDetails(String bookingId) async => visit;

  @override
  Future<void> customerRespond(
    String bookingId,
    String action,
    String? note,
  ) async {
    response = action;
    responseNote = note;
    visit = _visit(action == 'confirm' ? 'closed' : 'disputed');
  }

  @override
  Future<void> adminResolve(
    String bookingId,
    String finding,
    String note,
  ) async {}

  @override
  Future<String> rebook({
    required String bookingId,
    required String address,
    required LatLng point,
    required DateTime date,
    required String slot,
  }) async => 'new-booking';
}

class _Position implements CollectorPositionSource {
  @override
  Future<PositionSample> current() async => PositionSample(
    point: const LatLng(2.5200, 102.8200),
    accuracyMeters: 12,
    sampledAt: DateTime.now(),
  );

  @override
  Stream<PositionSample> updates() => const Stream.empty();
}

void main() {
  test('exception details retain evidence, point and response state', () {
    final visit = _visit('awaiting_customer');
    expect(visit.awaitingCustomer, isTrue);
    expect(visit.isClosed, isFalse);
    expect(visit.contactAttempts.map((a) => a.method), ['call', 'doorbell']);
    expect(visit.pickupPoint, const LatLng(2.5200, 102.8200));
    expect(visit.distanceToPickupMeters, 24);
  });

  test(
    'only an assigned booking before the journey may use pre-inspection cancel',
    () {
      BookingAppointment booking(
        String status, {
        String? inspection,
        String? exception,
      }) => BookingAppointment(
        bookingId: _bookingId,
        customerId: 'customer',
        itemId: 'item',
        pickupAddress: '18 Jalan Maju, Segamat',
        pickupDate: DateTime(2026, 10, 20),
        pickupTime: '09:00-11:00',
        bookingStatus: status,
        createdAt: DateTime(2026, 10, 18),
        inspectionStatus: inspection,
        exceptionStatus: exception,
      );
      expect(booking('assigned').canCancelBeforeInspection, isTrue);
      for (final status in [
        'en_route',
        'arrived',
        'awaiting_customer',
        'completed',
        'cancelled',
      ]) {
        expect(booking(status).canCancelBeforeInspection, isFalse);
      }
      expect(
        booking(
          'assigned',
          inspection: 'pending_customer',
        ).canCancelBeforeInspection,
        isFalse,
      );
      expect(
        booking('assigned', exception: 'disputed').canCancelBeforeInspection,
        isFalse,
      );
      expect(booking('pending').canCancelBeforeInspection, isFalse);
      expect(
        booking(
          'arrived',
          inspection: 'pending_customer',
        ).canCancelBeforeInspection,
        isFalse,
      );
      expect(
        booking(
          'exception_review',
          exception: 'disputed',
        ).canCancelBeforeInspection,
        isFalse,
      );
    },
  );

  testWidgets(
    'customer can dispute an uninspected visit with a written account',
    (tester) async {
      final store = _FakeExceptionStore();
      await tester.binding.setSurfaceSize(const Size(420, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: PickupExceptionPage(bookingId: _bookingId, store: store),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('No one answered at the pickup address'),
        findsOneWidget,
      );
      expect(find.text('Logged contact attempts'), findsOneWidget);
      await tester.ensureVisible(find.text('Dispute this report'));
      await tester.tap(find.text('Dispute this report'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'I was home and no collector rang the doorbell.',
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.ancestor(
                of: find.text('Submit dispute'),
                matching: find.byType(FilledButton),
              ),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.text('Submit dispute'));
      await tester.pumpAndSettle();
      expect(store.response, 'dispute');
      expect(store.responseNote, contains('I was home'));
      expect(find.text('Admin review pending'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'customer confirmation closes visit without sale and allows rebooking',
    (tester) async {
      final store = _FakeExceptionStore();
      await tester.binding.setSurfaceSize(const Size(420, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: PickupExceptionPage(bookingId: _bookingId, store: store),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Confirm no collection'));
      await tester.tap(find.text('Confirm no collection'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No fee will be charged'), findsOneWidget);
      await tester.tap(find.text('Confirm cancellation'));
      await tester.pumpAndSettle();
      expect(store.response, 'confirm');
      expect(find.text('Book a new pickup'), findsOneWidget);
      await tester.ensureVisible(find.text('Book a new pickup'));
      await tester.tap(find.text('Book a new pickup'));
      await tester.pumpAndSettle();
      // The previous pin and address are kept; the customer may change them.
      expect(find.text('Previous pickup point · Change'), findsOneWidget);
      expect(find.text('18 Jalan Maju, Segamat'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  CollectionJob arrivedJob() => CollectionJob(
    bookingId: _bookingId,
    customerId: 'customer',
    itemId: 'item',
    pickupAddress: '18 Jalan Maju, Segamat',
    pickupDate: DateTime(2026, 10, 20),
    pickupTime: '09:00-11:00',
    bookingStatus: 'arrived',
    createdAt: DateTime(2026, 10, 18),
    customerName: 'Customer A',
    deviceName: 'Apple iPhone 16 128GB',
    pickupTaskId: _taskId,
    customerPhone: '0123456789',
    pickupPoint: const LatLng(2.5200, 102.8200),
  );

  Future<void> showReport(
    WidgetTester tester,
    _FakeExceptionStore store,
  ) async {
    await tester.binding.setSurfaceSize(const Size(420, 1300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PickupExceptionReportPage(
          job: arrivedJob(),
          store: store,
          positionSource: _Position(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<FilledButton> submitButton(WidgetTester tester) async {
    final label = find.text('Submit exception report');
    await tester.scrollUntilVisible(
      label,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    return tester.widget<FilledButton>(
      find.ancestor(
        of: label,
        matching: find.byWidgetPredicate((widget) => widget is FilledButton),
      ),
    );
  }

  testWidgets('no-show stays locked until the server rules are met', (
    tester,
  ) async {
    final store = _FakeExceptionStore()..attempts = const [];
    await showReport(tester, store);
    expect(find.textContaining('0 m from the pickup point'), findsOneWidget);
    await tester.tap(find.text('No one answered at the pickup address'));
    await tester.pumpAndSettle();
    expect(find.textContaining('10 minutes after arrival'), findsOneWidget);
    expect(find.textContaining('Wait 10 minutes'), findsOneWidget);
    expect((await submitButton(tester)).onPressed, isNull);
    await tester.ensureVisible(find.text('Log call'));
    await tester.tap(find.text('Log call'));
    await tester.pumpAndSettle();
    expect(store.contacts, ['call']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('collector logs contact attempts and sends a fresh GPS report', (
    tester,
  ) async {
    final now = DateTime.now();
    final store = _FakeExceptionStore()
      ..arrivedAt = now.subtract(const Duration(minutes: 12))
      ..attempts = [
        PickupContactAttempt(
          method: 'call',
          attemptedAt: now.subtract(const Duration(minutes: 9)),
        ),
        PickupContactAttempt(
          method: 'doorbell',
          attemptedAt: now.subtract(const Duration(minutes: 5)),
        ),
      ];
    await showReport(tester, store);
    await tester.tap(find.text('No one answered at the pickup address'));
    await tester.pumpAndSettle();
    expect(find.textContaining('10 minutes after arrival'), findsNothing);
    await tester.enterText(
      find.byType(TextField).first,
      'Waited at the entrance and could not reach the customer.',
    );
    await tester.pumpAndSettle();
    expect((await submitButton(tester)).onPressed, isNotNull);
    await tester.ensureVisible(find.text('Submit exception report'));
    await tester.tap(find.text('Submit exception report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit report'));
    await tester.pumpAndSettle();
    expect(store.reportReason, 'no_show');
    expect(store.reportedPosition!.accuracyMeters, 12);
    expect(store.reportedDemo, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('demo report skips the locked rules after confirmation', (
    tester,
  ) async {
    final store = _FakeExceptionStore()..attempts = const [];
    await showReport(tester, store);
    await tester.tap(find.text('No one answered at the pickup address'));
    await tester.pumpAndSettle();
    expect((await submitButton(tester)).onPressed, isNull);
    await tester.enterText(
      find.byType(TextField).first,
      'Demo: nobody answered at the door.',
    );
    await tester.ensureVisible(find.text('Demo: submit report'));
    await tester.tap(find.text('Demo: submit report'));
    await tester.pumpAndSettle();
    expect(find.text('Demo report'), findsOneWidget);
    expect(store.reportReason, isNull);
    await tester.tap(find.text('Submit demo report'));
    await tester.pumpAndSettle();
    expect(store.reportReason, 'no_show');
    expect(store.reportedDemo, isTrue);
    expect(tester.takeException(), isNull);
  });

  group('exception rules match the server', () {
    final pin = const LatLng(2.5200, 102.8200);
    PositionSample at(LatLng point, double accuracy) => PositionSample(
      point: point,
      accuracyMeters: accuracy,
      sampledAt: DateTime.now(),
    );

    test('unreachable address needs no presence proof', () {
      expect(
        pickupExceptionBlocker(
          'address_unreachable',
          pickupPoint: null,
          reading: null,
          arrivedAt: null,
          attempts: const [],
          now: DateTime.now(),
        ),
        isNull,
      );
    });

    test('refusal needs a pin, precise GPS and to be within 250 m', () {
      String? blocker(LatLng? pickupPoint, PositionSample? reading) =>
          pickupExceptionBlocker(
            'customer_refused',
            pickupPoint: pickupPoint,
            reading: reading,
            arrivedAt: DateTime.now(),
            attempts: const [],
            now: DateTime.now(),
          );
      expect(blocker(null, at(pin, 10)), contains('map point'));
      expect(blocker(pin, at(pin, 150)), contains('100 m or better'));
      expect(
        blocker(pin, at(const LatLng(2.5300, 102.8200), 10)),
        contains('be within 250 m'),
      );
      expect(blocker(pin, at(const LatLng(2.5210, 102.8200), 10)), isNull);
    });

    test('no-show needs 10 minutes and two attempts 3 minutes apart', () {
      final now = DateTime(2026, 10, 20, 10, 30);
      String? blocker(DateTime arrivedAt, List<DateTime> attempts) =>
          pickupExceptionBlocker(
            'no_show',
            pickupPoint: pin,
            reading: at(pin, 10),
            arrivedAt: arrivedAt,
            attempts: [
              for (final time in attempts)
                PickupContactAttempt(method: 'call', attemptedAt: time),
            ],
            now: now,
          );
      final early = now.subtract(const Duration(minutes: 5));
      final late = now.subtract(const Duration(minutes: 15));
      expect(blocker(early, const []), contains('10:35'));
      expect(blocker(late, [late]), contains('1 logged'));
      expect(
        blocker(late, [late, late.add(const Duration(minutes: 2))]),
        contains('3 minutes apart'),
      );
      expect(
        blocker(late, [late, late.add(const Duration(minutes: 4))]),
        isNull,
      );
    });
  });
}
