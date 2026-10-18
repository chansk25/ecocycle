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

  @override
  Future<DateTime?> arrivalTime(String taskId) async => DateTime.now();

  @override
  Future<void> logContact(String taskId, String method) async {
    contacts.add(method);
  }

  @override
  Future<List<PickupContactAttempt>> contactAttempts(String taskId) async =>
      visit.contactAttempts;

  @override
  Future<void> report({
    required String taskId,
    required String reasonCode,
    required String note,
    required PositionSample position,
  }) async {
    reportReason = reasonCode;
    reportedPosition = position;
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

  test('only a booking before inspection may use pre-inspection cancel', () {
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
    for (final status in ['assigned', 'en_route', 'arrived']) {
      expect(booking(status).canCancelBeforeInspection, isTrue);
    }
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
  });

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
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('collector logs contact attempts and sends a fresh GPS report', (
    tester,
  ) async {
    final store = _FakeExceptionStore();
    final job = CollectionJob(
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
    );
    await tester.binding.setSurfaceSize(const Size(420, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: PickupExceptionReportPage(
          job: job,
          store: store,
          positionSource: _Position(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('No one answered at the pickup address'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Log call'));
    await tester.tap(find.text('Log call'));
    await tester.pumpAndSettle();
    expect(store.contacts, ['call']);
    expect(find.textContaining('Wait 10 minutes'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField).first,
      'Waited at the entrance and could not reach the customer.',
    );
    await tester.ensureVisible(find.text('Submit exception report'));
    await tester.tap(find.text('Submit exception report'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit report'));
    await tester.pumpAndSettle();
    expect(store.reportReason, 'no_show');
    expect(store.reportedPosition!.accuracyMeters, 12);
    expect(tester.takeException(), isNull);
  });
}
