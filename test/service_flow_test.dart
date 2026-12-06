import 'order_returns_test.dart' show MemoryDocuments;
import 'support/notice_helpers.dart';
import 'dart:async';
import 'dart:convert';

import 'package:ecocycle/src/app.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/models/booking_data.dart';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/screens/admin/admin_notifications_page.dart';
import 'package:ecocycle/src/screens/customer/activity_page.dart';
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/services/appraisal_store.dart';
import 'package:ecocycle/src/services/booking_store.dart';
import 'package:ecocycle/src/services/notification_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_auth_service.dart';

class _FakeNotificationStore implements NotificationStore {
  _FakeNotificationStore(this.rows);

  final List<AppNotification> rows;
  final _controller = StreamController<List<AppNotification>>.broadcast();
  final read = <String>[];
  int markAllCalls = 0;
  int syncCalls = 0;
  int audience = 12;
  final sent = <String>[];
  final deleted = <String>[];
  final toggled = <String>[];
  List<Announcement> announcements = [];

  @override
  Stream<List<AppNotification>> watch() async* {
    yield rows;
    yield* _controller.stream;
  }

  @override
  Future<void> markRead(List<String> ids) async => read.addAll(ids);

  @override
  Future<void> markAllRead() async => markAllCalls++;

  @override
  Future<void> syncReminders() async => syncCalls++;

  @override
  Future<List<Announcement>> loadAnnouncements() async => announcements;

  @override
  Future<int> audienceCount(String audience) async => this.audience;

  @override
  Future<int> sendAnnouncement({
    required String subsystem,
    required String audience,
    required String title,
    required String body,
  }) async {
    sent.add('$subsystem|$audience|$title|$body');
    return this.audience;
  }

  @override
  Future<void> deleteAnnouncement(String announcementId) async =>
      deleted.add(announcementId);

  @override
  Future<List<NotificationSetting>> loadSettings() async => const [
    NotificationSetting(
      eventKey: 'booking_confirmed',
      category: 'collection',
      audience: 'customer',
      label: 'Pickup confirmed',
      enabled: true,
    ),
    NotificationSetting(
      eventKey: 'task_assigned',
      category: 'collection',
      audience: 'collector',
      label: 'New pickup assigned',
      enabled: true,
    ),
  ];

  @override
  Future<void> setSetting(String eventKey, bool enabled) async =>
      toggled.add('$eventKey:$enabled');
}

AppNotification _notice(
  String id,
  String event,
  String category, {
  bool unread = true,
}) => AppNotification(
  id: id,
  category: category,
  eventKey: event,
  title: '$event title',
  body: '$event body',
  createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
  readAt: unread ? null : DateTime.now(),
);

class _BookingStore implements BookingStore {
  _BookingStore(this.bookings);

  final List<BookingAppointment> bookings;
  final refreshed = <String>[];

  @override
  Stream<List<BookingAppointment>> watch({String? bookingId}) =>
      Stream.value(bookings);

  @override
  Future<void> refreshHandoverCode(String bookingId) async =>
      refreshed.add(bookingId);

  @override
  Future<List<SlotAvailability>> slotAvailability(
    DateTime date, {
    LatLng? pickupPoint,
  }) async => const [];

  @override
  Future<void> cancel(String bookingId) async {}

  @override
  Future<void> reschedule({
    required String bookingId,
    required DateTime pickupDate,
    required String pickupTime,
  }) async {}

  @override
  Future<String> create({
    required String itemId,
    required String pickupAddress,
    required LatLng pickupPoint,
    required DateTime pickupDate,
    required String pickupTime,
    required bool dataRemovalConfirmed,
    required bool factoryResetAllowed,
    required bool wipeCertificateRequested,
    required PayoutDetails payout,
  }) async => 'booking-1';
}

class _QuoteStore implements AppraisalStore {
  _QuoteStore(this.quotes);

  final List<AppraisalRecord> quotes;

  @override
  Future<List<AppraisalRecord>> recent({int limit = 5, int offset = 0}) async =>
      quotes.skip(offset).take(limit).toList();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

BookingAppointment _booking(
  String status, {
  HandoverStatus? handover,
  Map<String, dynamic>? collector,
  Map<String, dynamic>? payout,
  Map<String, dynamic>? wipe,
}) => BookingAppointment.fromMap(
  {
    'booking_id': '1a2b3c4d-0000-0000-0000-000000000000',
    'customer_id': 'customer-1',
    'item_id': 'item-1',
    'pickup_address': '18 Jalan Maju, Segamat',
    'pickup_date': '2026-10-22',
    'pickup_time': '09:00-11:00',
    'booking_status': status,
    'created_at': '2026-10-18T02:00:00Z',
  },
  item: {'brand': 'Apple', 'model': 'iPhone 13', 'capacity': '128GB'},
  handover: handover,
  collector: collector,
  payout: payout,
  wipeConsent: wipe,
);

AppraisalRecord _quote(DateTime appraisedAt, String itemId) => AppraisalRecord(
  appraisalId: 'quote-$itemId',
  itemId: itemId,
  deviceName: 'Apple iPhone 12 128GB',
  status: 'estimated',
  estimatedPrice: 820,
  finalPrice: null,
  referencePrice: 1000,
  grade: 'B',
  factor: 0.82,
  ruleVersion: 2,
  appraisedAt: appraisedAt,
  adminNote: null,
);

MarketplaceOrder _order({String status = 'completed'}) => MarketplaceOrder(
  orderId: 'eeeeeeee-0000-0000-0000-000000000000',
  totalAmount: 1199,
  status: status,
  createdAt: DateTime(2026, 10, 10, 9, 30),
  deliveryAddress: '18 Jalan Maju, Segamat',
  shippedAt: DateTime(2026, 10, 11, 10),
  completedAt: status == 'completed' ? DateTime(2026, 10, 12, 15) : null,
  items: const [
    MarketplaceOrderItem(
      productId: 'p1',
      productName: 'Certified iPhone 13',
      quantity: 1,
      price: 1199,
      subtotal: 1199,
      grade: 'A',
      capacity: '128GB',
      warrantyMonths: 6,
    ),
  ],
  payment: MarketplacePayment(
    paymentId: 'ffffffff-0000-0000-0000-000000000000',
    orderId: 'eeeeeeee-0000-0000-0000-000000000000',
    paymentMethod: 'stripe_checkout',
    amount: 1199,
    paymentStatus: 'paid',
    paidAt: DateTime(2026, 10, 10, 9, 31),
    transactionRef: 'pi_123',
  ),
);

/// Builds lazily listed widgets by scrolling to them first.
Future<void> _reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _reveal(tester, finder);
  await tapAfterNotice(tester, finder);
  await tester.pumpAndSettle();
}

Widget _app(Widget child) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(body: child),
);

class _RestoreAuth extends FakeAuthService {
  final failures = <Object>[];
  int reads = 0;
  @override
  Future<UserProfile?> currentProfile() async {
    reads++;
    if (failures.isNotEmpty) throw failures.removeAt(0);
    return makeProfile();
  }
}

void main() {
  test(
    'order timelines show the same Malaysia calendar day across time zones',
    () {
      for (final instant in [
        '2026-11-24T16:34:00Z',
        '2026-11-25T00:34:00+08:00',
      ]) {
        expect(
          formatMalaysiaDayTime(DateTime.parse(instant)),
          '25 Nov 2026, 00:34 MYT',
        );
      }
    },
  );
  test('device titles include the catalog brand once', () {
    expect(
      deviceDisplayName('Honor', 'Honor 400 Pro', '256GB'),
      'Honor 400 Pro 256GB',
    );
    expect(
      deviceDisplayName('Apple', 'iPhone 13', '128GB'),
      'Apple iPhone 13 128GB',
    );
    expect(
      savedDeviceTitle('Honor HONOR 400 Pro 256GB'),
      'Honor 400 Pro 256GB',
    );
  });

  testWidgets(
    'temporary restore failure gets one automatic retry and keeps the login',
    (t) async {
      final auth = _RestoreAuth()..failures.add(AuthRetryableFetchException());
      await t.pumpWidget(EcoCycleApp(authService: auth));
      await t.pumpAndSettle();
      expect(find.text('Choose your service'), findsOneWidget);
      expect(auth.reads, 2);
      expect(auth.signOutCount, 0);
    },
  );
  testWidgets('a persistent connection problem offers manual retry', (t) async {
    final auth = _RestoreAuth()
      ..failures.addAll([
        TimeoutException('first'),
        TimeoutException('second'),
      ]);
    await t.pumpWidget(EcoCycleApp(authService: auth));
    await t.pumpAndSettle();
    expect(auth.reads, 2);
    expect(find.textContaining('Check your internet'), findsOneWidget);
    await _tap(t, find.text('Try again'));
    expect(find.text('Choose your service'), findsOneWidget);
    expect(auth.reads, 3);
  });
  for (final (error, title) in [
    (
      const AuthException('expired', code: 'session_expired'),
      'Session expired',
    ),
    (
      const AuthFlowException(
        'This account is inactive.',
        code: 'account_inactive',
      ),
      'Account access',
    ),
  ]) {
    testWidgets('$title gets a specific message without automatic retry', (
      t,
    ) async {
      final auth = _RestoreAuth()..failures.add(error);
      await t.pumpWidget(EcoCycleApp(authService: auth));
      await t.pumpAndSettle();
      expect(auth.reads, 1);
      expect(find.text(title), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
    });
  }
  group('service flow helpers', () {
    test('references match the server notification text', () {
      const id = '1a2b3c4d-5e6f-0000-0000-000000000000';
      expect(bookingRef(id), 'BK-1A2B3C4D');
      for (final suffix in [301, 302, 303]) {
        expect(
          bookingRef('ec0c0000-0000-4000-8000-000000000$suffix'),
          'BK-DEMO-$suffix',
        );
      }
      expect(orderRef(id), 'ORD-1A2B3C4D');
      expect(receiptRef(id), 'RC-1A2B3C4D');
    });

    test('money, dates and masked accounts read naturally', () {
      expect(formatRm(1234567.5), 'RM 1,234,567.50');
      expect(formatRm(800), 'RM 800.00');
      expect(formatDay(DateTime(2026, 10, 21)), '21 Oct 2026');
      expect(formatDay(DateTime(2026, 1, 3), withYear: false), '3 Jan');
      expect(maskAccount('012-345 6789'), '•••• 6789');
      expect(maskAccount('123'), '123');
    });

    test('a quote stays bookable for exactly 7 days', () {
      final quoted = DateTime(2026, 10, 1, 12);
      expect(quoteExpired(quoted, now: DateTime(2026, 10, 8, 11, 59)), isFalse);
      expect(quoteExpired(quoted, now: DateTime(2026, 10, 8, 12)), isTrue);
      expect(quoteValidUntil(quoted), DateTime(2026, 10, 8, 12));
    });

    test('a journey may start on or after the pickup date in Malaysia', () {
      final job = CollectionJob.fromMap({
        'booking_id': 'b',
        'customer_id': 'c',
        'item_id': 'i',
        'pickup_address': '18 Jalan Maju, Segamat',
        'pickup_date': '2026-10-21',
        'pickup_time': '09:00-11:00',
        'booking_status': 'assigned',
        'created_at': '2026-10-18T02:00:00Z',
      });
      // 15:59 UTC on 20 Oct is 23:59 in Malaysia: still the day before.
      expect(job.startsLaterThan(DateTime.utc(2026, 10, 20, 15, 59)), isTrue);
      // 16:00 UTC on 20 Oct is midnight on 21 Oct in Malaysia.
      expect(job.startsLaterThan(DateTime.utc(2026, 10, 20, 16)), isFalse);
      // Overdue pickups can still start.
      expect(job.startsLaterThan(DateTime.utc(2026, 10, 25)), isFalse);
    });

    test('payout and handover records parse from the server', () {
      final payout = BuybackPayout.fromMap({
        'payout_method': 'bank_transfer',
        'payout_status': 'paid',
        'amount': 700,
        'account_name': 'Alice Tan',
        'account_ref': '1234567890',
        'bank_name': 'Maybank',
        'payout_ref': 'DN-1',
        'paid_at': '2026-10-21T03:00:00Z',
      })!;
      expect(payout.paid, isTrue);
      expect(payout.destination, 'Maybank · •••• 7890');
      expect(BuybackPayout.fromMap({'payout_method': 'cheque'}), isNull);
      final handover = HandoverStatus.fromMap({
        'handover_code': null,
        'attempts_left': 0,
      });
      expect(handover.locked, isTrue);
    });
  });

  testWidgets('bell counts unread notifications and the center marks them', (
    tester,
  ) async {
    final store = _FakeNotificationStore([
      _notice('n1', 'collector_assigned', 'collection'),
      _notice('n2', 'order_paid', 'market'),
      _notice('n3', 'announcement', 'announcement', unread: false),
    ]);
    await tester.pumpWidget(
      _app(Center(child: NotificationBell(store: store))),
    );
    await tester.pumpAndSettle();
    expect(store.syncCalls, 1);
    expect(find.text('2'), findsOneWidget);

    await tapAfterNotice(tester, find.byType(NotificationBell));
    await tester.pumpAndSettle();
    expect(find.text('Notification Center'), findsOneWidget);
    expect(find.text('2 new'), findsOneWidget);
    expect(find.text('collector_assigned title'), findsOneWidget);

    await tapAfterNotice(tester, find.text('Market'));
    await tester.pumpAndSettle();
    expect(find.text('collector_assigned title'), findsNothing);
    expect(find.text('order_paid title'), findsOneWidget);

    await tapAfterNotice(tester, find.text('order_paid title'));
    await tester.pumpAndSettle();
    expect(store.read, ['n2']);
    expect(find.text('1 new'), findsOneWidget);

    await tapAfterNotice(tester, find.text('Mark all read'));
    await tester.pumpAndSettle();
    expect(store.markAllCalls, 1);
    expect(find.text('All read'), findsOneWidget);
  });

  testWidgets('admin composes, sends and deletes a notice', (tester) async {
    tester.view.physicalSize = const Size(1280, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final store = _FakeNotificationStore([])
      ..announcements = [
        Announcement(
          id: 'a1',
          subsystem: 'home_collection',
          audience: 'customers',
          title: 'Flood delays',
          body: 'Pickups may be late today.',
          recipientCount: 12,
          createdAt: DateTime(2026, 10, 20, 9),
        ),
      ];
    await tester.pumpWidget(_app(AdminNotificationsPage(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('Flood delays'), findsOneWidget);

    await enterAfterNotice(tester, find.byKey(const Key('notice-title')), 'Hi');
    await tapAfterNotice(tester, find.byKey(const Key('send-notice')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a title of 3 to 80 characters.'), findsOneWidget);
    expect(store.sent, isEmpty);

    await enterAfterNotice(
      tester,
      find.byKey(const Key('notice-title')),
      'Holiday pickups',
    );
    await enterAfterNotice(
      tester,
      find.byKey(const Key('notice-body')),
      'No pickups on 31 Oct.',
    );
    expect(find.text('Holiday pickups'), findsWidgets);
    await tapAfterNotice(tester, find.byKey(const Key('send-notice')));
    await tester.pumpAndSettle();
    expect(find.textContaining('12 people'), findsOneWidget);
    await tapAfterNotice(
      tester,
      find.widgetWithText(FilledButton, 'Confirm send').last,
    );
    await tester.pumpAndSettle();
    expect(store.sent, [
      'home_collection|customers|Holiday pickups|No pickups on 31 Oct.',
    ]);

    await tapAfterNotice(tester, find.byTooltip('Delete notice'));
    await tester.pumpAndSettle();
    await tapAfterNotice(
      tester,
      find.widgetWithText(FilledButton, 'Confirm delete'),
    );
    await tester.pumpAndSettle();
    expect(store.deleted, ['a1']);

    await tester.ensureVisible(find.text('Pickup confirmed'));
    await tapAfterNotice(tester, find.text('Pickup confirmed'));
    await tester.pumpAndSettle();
    expect(store.toggled, ['booking_confirmed:false']);
  });

  testWidgets('a new privacy notice must be accepted after sign-in', (
    tester,
  ) async {
    final auth = FakeAuthService()..privacyConsentPending = true;
    auth.profile = auth.makeProfile();
    await tester.pumpWidget(EcoCycleApp(authService: auth));
    await tester.pumpAndSettle();
    expect(find.text('Your privacy'), findsOneWidget);
    final agree = find.byKey(const Key('privacy-continue'));
    await _reveal(tester, agree);
    expect(tester.widget<FilledButton>(agree).onPressed, isNull);

    await _tap(tester, find.byKey(const Key('privacy-agree')));
    await _tap(tester, agree);
    expect(auth.privacyAcceptCount, 1);
    expect(find.text('Choose your service'), findsOneWidget);
  });

  testWidgets('reconnect screen keeps the session until logout is confirmed', (
    tester,
  ) async {
    final auth = FakeAuthService()..profileError = StateError('Offline');
    await tester.pumpWidget(EcoCycleApp(authService: auth));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Back to login'));
    await _tap(tester, find.text('Cancel'));
    expect(auth.signOutCount, 0);
    expect(find.text('Reconnect to EcoCycle'), findsOneWidget);
    await _tap(tester, find.text('Back to login'));
    await _tap(tester, find.text('Confirm logout'));
    expect(auth.signOutCount, 1);
  });

  testWidgets('declining the privacy notice signs out', (tester) async {
    final auth = FakeAuthService()..privacyConsentPending = true;
    auth.profile = auth.makeProfile();
    await tester.pumpWidget(EcoCycleApp(authService: auth));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Decline and sign out'));
    expect(auth.signOutCount, 0);
    await _tap(tester, find.text('Cancel'));
    expect(auth.signOutCount, 0);
    expect(find.text('Decline and sign out'), findsOneWidget);
    await _tap(tester, find.text('Decline and sign out'));
    await _tap(tester, find.text('Confirm logout'));
    expect(auth.signOutCount, 1);
    expect(auth.privacyAcceptCount, 0);
  });

  testWidgets('Activity shows the handover code and can replace it', (
    tester,
  ) async {
    final store = _BookingStore([
      _booking(
        'arrived',
        handover: const HandoverStatus(code: '482913', attemptsLeft: 5),
        collector: {'collector_name': 'Jason', 'vehicle_no': 'J-202'},
        payout: {'payout_method': 'cash', 'payout_status': 'awaiting_offer'},
        wipe: {
          'consented_at': '2026-10-18T02:00:00Z',
          'certificate_requested': true,
        },
      ),
    ]);
    await tester.pumpWidget(
      _app(
        ActivityPage(
          active: true,
          onBook: (_) {},
          bookingStore: store,
          appraisalStore: _QuoteStore(const []),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('BK-1A2B3C4D'), findsOneWidget);
    expect(find.text('482 913'), findsOneWidget);
    expect(find.text('J-202'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Jason')).dy,
      lessThan(tester.getTopLeft(find.text('482 913')).dy),
    );
    expect(
      find.textContaining('before showing your handover code'),
      findsOneWidget,
    );
    expect(
      find.text('Cash on collection · After the final offer is accepted'),
      findsOneWidget,
    );
    expect(
      find.text('Certificate requested · waiting for device'),
      findsOneWidget,
    );
    await _tap(tester, find.text('New code'));
    expect(store.refreshed, ['1a2b3c4d-0000-0000-0000-000000000000']);
  });

  testWidgets('Activity shows payout and the issued wipe certificate', (
    tester,
  ) async {
    final documents = MemoryDocuments();
    final store = _BookingStore([
      _booking(
        'completed',
        handover: HandoverStatus(
          verifiedAt: DateTime(2026, 10, 22, 9, 20),
          method: 'code',
          deviceSerial: 'SN12345',
        ),
        payout: {
          'payout_method': 'duitnow',
          'payout_status': 'paid',
          'amount': 700,
          'account_ref': '0123456789',
          'payout_ref': 'DN-1',
          'paid_at': '2026-10-22T03:00:00Z',
        },
        wipe: {
          'consented_at': '2026-10-18T02:00:00Z',
          'certificate_requested': true,
          'certified_at': '2026-10-24T02:00:00Z',
          'wipe_started_at': '2026-10-24T01:00:00Z',
          'wipe_completed_at': '2026-10-24T01:59:00Z',
          'wipe_note': 'Device reset verified at facility',
        },
      ),
    ]);
    await tester.pumpWidget(
      _app(
        ActivityPage(
          active: true,
          onBook: (_) {},
          documentStore: documents,
          bookingStore: store,
          appraisalStore: _QuoteStore(const []),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Payment recorded RM 700.00 · DuitNow transfer · •••• 6789 · DN-1',
      ),
      findsOneWidget,
    );
    expect(find.text('Handover verified · Serial SN12345'), findsOneWidget);
    expect(find.text('482 913'), findsNothing);
    await _tap(tester, find.text('View wipe certificate'));
    expect(find.text('Data wipe certificate'), findsOneWidget);
    expect(find.text('SN12345'), findsOneWidget);
    expect(find.text('Wipe started'), findsOneWidget);
    expect(find.text('Wipe completed'), findsOneWidget);
    expect(find.text('Certificate issued'), findsOneWidget);
    expect(find.text('Device reset verified at facility'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.ensureVisible(find.text('Download certificate PDF'));
      await tester.tap(find.text('Download certificate PDF'));
      for (var i = 0; i < 100 && documents.bytes == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    });
    await tester.pumpAndSettle();
    expect(documents.mimeType, 'application/pdf');
    expect(documents.fileName, contains('1a2b3c4d-'));
    expect(ascii.decode(documents.bytes!.take(5).toList()), '%PDF-');
  });

  for (final started in [false, true]) {
    testWidgets(
      'Activity only shows a certificate after issue (started=$started)',
      (tester) async {
        final store = _BookingStore([
          _booking(
            'completed',
            wipe: {
              'consented_at': '2026-10-18T02:00:00Z',
              'certificate_requested': true,
              if (started) 'wipe_started_at': '2026-10-24T01:00:00Z',
            },
          ),
        ]);
        await tester.pumpWidget(
          _app(
            ActivityPage(
              active: true,
              onBook: (_) {},
              bookingStore: store,
              appraisalStore: _QuoteStore(const []),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            started
                ? 'Data wipe in progress at facility'
                : 'Certificate requested · waiting for facility to start data wipe',
          ),
          findsOneWidget,
        );
        expect(find.text('View wipe certificate'), findsNothing);
        expect(find.text('Data wipe certificate issued'), findsNothing);
      },
    );
  }

  testWidgets('expired quotes cannot be booked from Activity', (tester) async {
    await tester.pumpWidget(
      _app(
        ActivityPage(
          active: true,
          onBook: (_) {},
          bookingStore: _BookingStore(const []),
          appraisalStore: _QuoteStore([
            _quote(DateTime.now().subtract(const Duration(days: 8)), 'old'),
            _quote(DateTime.now(), 'new'),
          ]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('Quotes'));
    await tester.pumpAndSettle();
    expect(find.textContaining('get a new estimate to book'), findsOneWidget);
    expect(find.textContaining('Valid until'), findsOneWidget);
    expect(find.text('Book this device'), findsOneWidget);
  });

  testWidgets('order detail leads to a receipt that can be copied', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: OrderDetailPage(order: _order()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Order Detail'), findsOneWidget);
    expect(find.text('Delivered'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('Grade A · 128GB · 6-month warranty'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Grade A · 128GB · 6-month warranty'), findsOneWidget);
    expect(find.text('Warranty until 12 Apr 2027'), findsOneWidget);

    await _tap(tester, find.byKey(const Key('view-receipt')));
    expect(find.text('Payment Receipt'), findsOneWidget);
    expect(find.text('Receipt RC-FFFFFFFF'), findsOneWidget);
    expect(find.text('Linked · 6 months'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('copy-receipt')));
    expect(copied, contains('Receipt: RC-FFFFFFFF'));
    expect(copied, contains('Amount paid: RM 1,199.00'));
  });

  test('notification store sends the guarded RPC parameters', () async {
    final requests = <http.Request>[];
    String token() {
      String part(Object value) =>
          base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
      return '${part({'alg': 'HS256'})}.${part({'sub': 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
    }

    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        requests.add(request);
        final path = request.url.path;
        Object? body;
        if (path.endsWith('/token')) {
          body = {
            'access_token': token(),
            'refresh_token': 'refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
              'email': 'admin@example.com',
              'aud': 'authenticated',
              'app_metadata': <String, dynamic>{},
              'user_metadata': <String, dynamic>{},
              'created_at': '2026-10-01T00:00:00Z',
            },
          };
        } else if (path.endsWith('/admin_send_announcement')) {
          body = {'announcement_id': 'a1', 'recipient_count': 3};
        } else if (path.endsWith('/admin_announcement_audience_count')) {
          body = 3;
        } else {
          body = null;
        }
        return http.Response(
          jsonEncode(body),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    addTearDown(client.dispose);
    final store = SupabaseNotificationStore(client);
    await expectLater(
      store.markAllRead(),
      throwsA(isA<NotificationException>()),
    );
    await client.auth.signInWithPassword(
      email: 'admin@example.com',
      password: 'GoodPass9',
    );
    await store.markRead(['n1', 'n2']);
    expect(requests.last.url.path, endsWith('/mark_notifications_read'));
    expect(jsonDecode(requests.last.body), {
      'p_notification_ids': ['n1', 'n2'],
    });
    await store.markAllRead();
    expect(requests.last.url.path, endsWith('/mark_notifications_read'));
    expect(await store.audienceCount('collectors'), 3);
    expect(jsonDecode(requests.last.body), {'p_audience': 'collectors'});
    final sent = await store.sendAnnouncement(
      subsystem: 'general',
      audience: 'everyone',
      title: ' Holiday ',
      body: ' Closed on 31 Oct. ',
    );
    expect(sent, 3);
    expect(jsonDecode(requests.last.body), {
      'p_subsystem': 'general',
      'p_audience': 'everyone',
      'p_title': 'Holiday',
      'p_body': 'Closed on 31 Oct.',
    });
    await store.setSetting('task_assigned', false);
    expect(jsonDecode(requests.last.body), {
      'p_event_key': 'task_assigned',
      'p_enabled': false,
    });
  });
}
