import 'support/notice_helpers.dart';
import 'dart:typed_data';

import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/models/booking_data.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/screens/customer/activity_page.dart';
import 'package:ecocycle/src/screens/customer/booking_page.dart';
import 'package:ecocycle/src/services/account_store.dart';
import 'package:ecocycle/src/services/appraisal_store.dart';
import 'package:ecocycle/src/services/booking_store.dart';
import 'package:ecocycle/src/services/pickup_tracking_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

AppraisalRecord makeQuote({DateTime? appraisedAt, String id = 'quote-1'}) =>
    AppraisalRecord(
      appraisalId: id,
      itemId: 'item-1',
      deviceName: 'Apple iPhone 12 128GB',
      status: 'estimated',
      estimatedPrice: 820,
      finalPrice: null,
      referencePrice: 1000,
      grade: 'B',
      factor: 0.82,
      ruleVersion: 2,
      appraisedAt: appraisedAt ?? DateTime.now(),
      adminNote: null,
    );

final quote = makeQuote();

class _MemoryAccountStore implements AccountStore {
  final details = AccountDetails(
    user: UserAccountData(
      userId: 'user-1',
      fullName: 'Alice',
      email: 'alice@example.com',
      phoneNo: null,
      address: null,
      userType: 'customer',
      status: 'active',
      createdAt: DateTime.utc(2026, 10, 1),
      rewardPoints: 0,
    ),
    customer: CustomerAccountData(
      customerId: 'customer-1',
      userId: 'user-1',
      defaultAddress: '18 Jalan Maju, Segamat, Johor',
      preferredContact: 'email',
      customerStatus: 'active',
      createdAt: DateTime.utc(2026, 10, 1),
      pickupLat: 2.5149,
      pickupLng: 102.8158,
    ),
  );

  @override
  Future<AccountDetails> load() async => details;
  @override
  Future<AccountDetails> removeAvatar() async => details;

  @override
  Future<bool> deleteAccount() async => true;
  @override
  Future<AccountDetails> saveAvatar(Uint8List pngBytes) async => details;
  @override
  Future<AccountDetails> savePersonalInfo({
    required String fullName,
    String? phoneNo,
  }) async => details;
  @override
  Future<AccountDetails> savePickupAddress({
    required String address,
    required LatLng point,
    required String preferredContact,
  }) async => details;
}

class _MemoryAppraisalStore implements AppraisalStore {
  _MemoryAppraisalStore({List<AppraisalRecord>? quotes})
    : quotes = quotes ?? [quote];

  final List<AppraisalRecord> quotes;

  @override
  Future<List<String>> brands(String category) async => ['Apple'];
  @override
  Future<List<String>> models({
    required String category,
    required String brand,
    required String query,
  }) async => ['iPhone 12'];
  @override
  Future<List<AppraisalCatalogItem>> variants({
    required String category,
    required String brand,
    required String model,
  }) async => [];
  @override
  Future<AppraisalRecord> savedAppraisal(String id) async =>
      quotes.firstWhere((r) => r.appraisalId == id);
  @override
  Future<List<AppraisalRecord>> recent({int limit = 5, int offset = 0}) async =>
      quotes.skip(offset).take(limit).toList();
  @override
  Future<AppraisalRecord> preview(AppraisalSubmission submission) async =>
      quote;
  @override
  Future<AppraisalRecord> submit(AppraisalSubmission submission) async => quote;
}

class _MemoryBookingStore implements BookingStore {
  _MemoryBookingStore({this.bookings = const [], List<SlotAvailability>? slots})
    : slots =
          slots ??
          [
            for (final slot in pickupSlots)
              SlotAvailability(
                slot: slot,
                capacity: 1,
                booked: 0,
                available: 1,
              ),
          ];

  final List<BookingAppointment> bookings;
  final List<SlotAvailability> slots;
  Object? availabilityError;
  LatLng? availabilityPoint;
  String? itemId;
  String? address;
  LatLng? point;
  DateTime? date;
  String? time;
  bool? dataRemoved;
  bool? resetAllowed;
  bool? certificate;
  PayoutDetails? payout;
  final refreshedCodes = <String>[];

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
  }) async {
    this.itemId = itemId;
    address = pickupAddress;
    point = pickupPoint;
    date = pickupDate;
    time = pickupTime;
    dataRemoved = dataRemovalConfirmed;
    resetAllowed = factoryResetAllowed;
    certificate = wipeCertificateRequested;
    this.payout = payout;
    return 'booking-1';
  }

  @override
  Future<List<SlotAvailability>> slotAvailability(
    DateTime date, {
    LatLng? pickupPoint,
  }) async {
    availabilityPoint = pickupPoint;
    if (availabilityError != null) throw availabilityError!;
    return slots;
  }

  @override
  Future<void> refreshHandoverCode(String bookingId) async =>
      refreshedCodes.add(bookingId);

  int rescheduleCalls = 0;

  @override
  Future<void> cancel(String bookingId) async {}
  @override
  Future<void> reschedule({
    required String bookingId,
    required DateTime pickupDate,
    required String pickupTime,
  }) async {
    rescheduleCalls++;
  }

  @override
  Stream<List<BookingAppointment>> watch({String? bookingId}) =>
      Stream.value(bookings);
}

class _MemoryTrackingStore implements PickupTrackingStore {
  @override
  Stream<PickupTrackingDetails?> watchDetails(String bookingId) => Stream.value(
    PickupTrackingDetails(
      bookingId: bookingId,
      bookingStatus: 'assigned',
      pickupAddress: '18 Jalan Maju, Segamat',
      pickupDate: DateTime(2026, 10, 20),
      pickupTime: '09:00-11:00',
      pickupTaskId: 'task-1',
      collectorName: 'Collector B',
    ),
  );
  @override
  Stream<PickupTrackingLocation?> watchLocation(String bookingId) =>
      Stream.value(null);
  @override
  Future<void> record(
    String pickupTaskId,
    List<PositionSample> samples,
  ) async {}
  @override
  Future<void> pause(String pickupTaskId) async {}
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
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
  await tapAfterNotice(tester, finder);
  await tester.pumpAndSettle();
}

void main() {
  test('Booking record retains every Project 1 field', () {
    final record = BookingAppointment.fromMap({
      'booking_id': 'b1',
      'customer_id': 'c1',
      'item_id': 'i1',
      'pickup_address': '18 Jalan Maju',
      'pickup_date': '2026-10-15',
      'pickup_time': '09:00-11:00',
      'booking_status': 'pending',
      'created_at': '2026-10-13T02:00:00Z',
    });
    expect(record.bookingId, 'b1');
    expect(record.customerId, 'c1');
    expect(record.itemId, 'i1');
    expect(record.pickupAddress, '18 Jalan Maju');
    expect(record.pickupDate.day, 15);
    expect(record.pickupTime, '09:00-11:00');
    expect(record.bookingStatus, 'pending');
    expect(record.createdAt, isA<DateTime>());
    expect(record.canChange, true);
  });

  testWidgets(
    'Home collection nav places Market left and Activity right of Book',
    (tester) async {
      final selected = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: EcoPrimaryBottomNav(
              items: const [
                EcoNavItem(
                  label: 'Home',
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home,
                ),
                EcoNavItem(
                  label: 'Market',
                  icon: Icons.storefront_outlined,
                  activeIcon: Icons.storefront,
                ),
                EcoNavItem(
                  label: 'Book',
                  icon: Icons.calendar_month_outlined,
                  activeIcon: Icons.calendar_month,
                ),
                EcoNavItem(
                  label: 'Activity',
                  icon: Icons.history_outlined,
                  activeIcon: Icons.history,
                ),
                EcoNavItem(
                  label: 'Me',
                  icon: Icons.person_outline,
                  activeIcon: Icons.person,
                ),
              ],
              selectedIndex: 0,
              onSelected: selected.add,
            ),
          ),
        ),
      );
      await tapAfterNotice(tester, find.byKey(const Key('primary-book-nav')));
      expect(selected, [2]);
      expect(find.text('Market'), findsOneWidget);
      expect(find.text('Activity'), findsOneWidget);
    },
  );

  testWidgets(
    'Area lookup failure disables slots and retry uses the saved map point',
    (t) async {
      t.view.physicalSize = const Size(360, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final store = _MemoryBookingStore()
        ..availabilityError = Exception('Offline');
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: BookingPage(
              active: true,
              requestedQuote: makeQuote(),
              accountStore: _MemoryAccountStore(),
              appraisalStore: _MemoryAppraisalStore(),
              bookingStore: store,
              onBooked: (_) {},
              onOpenProfile: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await tapVisible(t, find.byKey(const Key('booking-date')));
      await tapAfterNotice(t, find.text('OK'));
      await t.pumpAndSettle();
      await tapVisible(t, find.text('Preferred time slot'));
      expect(store.availabilityPoint, const LatLng(2.5149, 102.8158));
      expect(
        t
            .widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, '09:00 - 11:00'),
            )
            .onSelected,
        isNull,
      );
      store.availabilityError = null;
      await tapVisible(t, find.text('Retry availability'));
      expect(
        t
            .widget<ChoiceChip>(
              find.widgetWithText(ChoiceChip, '09:00 - 11:00'),
            )
            .onSelected,
        isNotNull,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'pulling availability preserves a draft and clears only a newly full slot',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final store = _MemoryBookingStore();
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: BookingPage(
              active: true,
              requestedQuote: makeQuote(),
              accountStore: _MemoryAccountStore(),
              appraisalStore: _MemoryAppraisalStore(),
              bookingStore: store,
              onBooked: (_) {},
              onOpenProfile: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await tapVisible(t, find.byKey(const Key('booking-date')));
      await tapAfterNotice(t, find.text('OK'));
      await t.pumpAndSettle();
      final chip = find.widgetWithText(ChoiceChip, '09:00 - 11:00');
      await tapVisible(t, chip);
      final address = find.byKey(const Key('booking-address'));
      await t.scrollUntilVisible(
        address,
        -320,
        scrollable: find.byType(Scrollable).first,
      );
      await t.enterText(address, 'New address for this booking only');
      t.testTextInput.hide();
      Future<void> pullAvailability() async {
        final list = find.byType(Scrollable).first;
        t.state<ScrollableState>(list).position.jumpTo(0);
        await t.pumpAndSettle();
        await t.dragFrom(const Offset(130, 150), const Offset(0, 420));
        await t.pumpAndSettle();
        await t.scrollUntilVisible(chip, 300, scrollable: list);
        await t.pumpAndSettle();
      }

      await pullAvailability();
      expect(t.widget<ChoiceChip>(chip).selected, isTrue);
      store.availabilityError = Exception('offline');
      await pullAvailability();
      expect(t.widget<ChoiceChip>(chip).selected, isTrue);
      expect(t.widget<ChoiceChip>(chip).onSelected, isNull);
      store.availabilityError = null;
      await pullAvailability();
      expect(t.widget<ChoiceChip>(chip).selected, isTrue);
      expect(t.widget<ChoiceChip>(chip).onSelected, isNotNull);
      store.slots[0] = const SlotAvailability(
        slot: '09:00-11:00',
        capacity: 1,
        available: 0,
        booked: 1,
      );
      await pullAvailability();
      expect(t.widget<ChoiceChip>(chip).selected, isFalse);
      expect(t.widget<ChoiceChip>(chip).onSelected, isNull);
      await t.scrollUntilVisible(
        address,
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        t.widget<TextFormField>(address).controller!.text,
        'New address for this booking only',
      );
      expect(store.itemId, isNull);
    },
  );

  testWidgets('Saved estimate leads to a real pickup request', (tester) async {
    final bookingStore = _MemoryBookingStore();
    String? booked;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: BookingPage(
            active: true,
            requestedQuote: quote,
            accountStore: _MemoryAccountStore(),
            appraisalStore: _MemoryAppraisalStore(),
            bookingStore: bookingStore,
            onBooked: (value) => booked = value,
            onOpenProfile: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Apple iPhone 12 128GB'), findsOneWidget);
    expect(find.textContaining('Estimated buyback'), findsOneWidget);
    expect(find.text('18 Jalan Maju, Segamat, Johor'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('booking-date')));
    await tapAfterNotice(tester, find.text('OK'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.widgetWithText(ChoiceChip, '09:00 - 11:00'));
    await tapVisible(tester, find.byKey(const Key('wipe-removal')));
    await tapVisible(tester, find.byKey(const Key('wipe-reset')));
    await tapVisible(tester, find.byKey(const Key('booking-acknowledge')));
    await tapVisible(tester, find.byKey(const Key('confirm-booking')));
    expect(bookingStore.itemId, 'item-1');
    expect(bookingStore.address, '18 Jalan Maju, Segamat, Johor');
    expect(bookingStore.point, const LatLng(2.5149, 102.8158));
    expect(bookingStore.time, '09:00-11:00');
    expect(bookingStore.date, isNotNull);
    expect(bookingStore.dataRemoved, isTrue);
    expect(bookingStore.resetAllowed, isTrue);
    expect(bookingStore.certificate, isFalse);
    expect(bookingStore.payout?.method, PayoutMethod.cash);
    expect(booked, 'booking-1');
    // The confirmation shows the booking reference.
    expect(find.text('Pickup requested'), findsOneWidget);
    expect(find.text('BK-BOOKING-'), findsOneWidget);
  });

  testWidgets('DuitNow stays on one line on a narrow phone with large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(
          body: BookingPage(
            active: true,
            requestedQuote: quote,
            accountStore: _MemoryAccountStore(),
            appraisalStore: _MemoryAppraisalStore(),
            bookingStore: _MemoryBookingStore(),
            onBooked: (_) {},
            onOpenProfile: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final list = Scrollable.of(
      tester.element(find.text('Arrange pickup')),
    ).position;
    for (var i = 0; i < 24 && find.text('DuitNow').evaluate().isEmpty; i++) {
      list.jumpTo((list.pixels + 250).clamp(0.0, list.maxScrollExtent));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.text('DuitNow'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DuitNow'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.text('DuitNow')).height,
      tester.getSize(find.text('Cash')).height,
    );
    expect(find.byKey(const Key('payout-account')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Booking needs data wipe consent and valid payout details', (
    tester,
  ) async {
    final bookingStore = _MemoryBookingStore();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: BookingPage(
            active: true,
            requestedQuote: quote,
            accountStore: _MemoryAccountStore(),
            appraisalStore: _MemoryAppraisalStore(),
            bookingStore: bookingStore,
            onBooked: (_) {},
            onOpenProfile: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const Key('booking-date')));
    await tapAfterNotice(tester, find.text('OK'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.widgetWithText(ChoiceChip, '09:00 - 11:00'));
    await tapVisible(tester, find.byKey(const Key('booking-acknowledge')));
    await tapVisible(tester, find.byKey(const Key('confirm-booking')));
    expect(
      find.text('Confirm the data wipe consent to book a pickup.'),
      findsOneWidget,
    );
    expect(bookingStore.itemId, isNull);

    await tapVisible(tester, find.byKey(const Key('wipe-removal')));
    await tapVisible(tester, find.byKey(const Key('wipe-reset')));
    await tapVisible(tester, find.byKey(const Key('wipe-certificate')));
    await tapVisible(tester, find.text('DuitNow'));
    await enterAfterNotice(
      tester,
      find.byKey(const Key('payout-account')),
      '12',
    );
    await tapVisible(tester, find.byKey(const Key('confirm-booking')));
    // Shown under the field and in the feedback dialog.
    expect(
      find.text(
        'Enter a DuitNow ID with 6-20 letters or digits; spaces and hyphens only.',
      ),
      findsWidgets,
    );
    expect(bookingStore.itemId, isNull);

    await enterAfterNotice(
      tester,
      find.byKey(const Key('payout-account')),
      '012-345 6789',
    );
    await tapVisible(tester, find.byKey(const Key('confirm-booking')));
    expect(bookingStore.payout?.method, PayoutMethod.duitnow);
    expect(bookingStore.payout?.accountName, 'Alice');
    expect(bookingStore.payout?.accountRef, '0123456789');
    expect(bookingStore.certificate, isTrue);
  });

  testWidgets(
    'Payout validates exact account limits and rejects punctuation before booking',
    (tester) async {
      final bookingStore = _MemoryBookingStore();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: BookingPage(
              active: true,
              requestedQuote: quote,
              accountStore: _MemoryAccountStore(),
              appraisalStore: _MemoryAppraisalStore(),
              bookingStore: bookingStore,
              onBooked: (_) {},
              onOpenProfile: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const Key('booking-date')));
      await tapAfterNotice(tester, find.text('OK'));
      await tester.pumpAndSettle();
      await tapVisible(
        tester,
        find.widgetWithText(ChoiceChip, '09:00 - 11:00'),
      );
      for (final key in ['booking-acknowledge', 'wipe-removal', 'wipe-reset']) {
        await tapVisible(tester, find.byKey(Key(key)));
      }
      await tapVisible(tester, find.text('Bank'));
      await tapVisible(tester, find.byKey(const Key('payout-bank')));
      await tapAfterNotice(tester, find.text('Maybank').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('payout-account')));
      final account = tester.widget<TextFormField>(
        find.byKey(const Key('payout-account')),
      );
      final groupedAccount = List.filled(20, '1').join('-');
      await enterAfterNotice(
        tester,
        find.byKey(const Key('payout-account')),
        groupedAccount,
      );
      expect(account.controller!.text, groupedAccount);
      expect(account.validator!(groupedAccount), isNull);
      for (final valid in [
        '123456',
        '0012-34 56',
        '12345678901234567890',
        '123\t456',
      ]) {
        expect(account.validator!(valid), isNull, reason: valid);
      }
      for (final invalid in [
        '',
        '12345',
        '123456789012345678901',
        '12.3456',
        '12/3456',
        '12_3456',
        '+123456',
        '12a3456',
        '１２３４５６',
      ]) {
        expect(account.validator!(invalid), isNotNull, reason: invalid);
      }
      final holder = tester.widget<TextFormField>(
        find.byKey(const Key('payout-name')),
      );
      expect(holder.validator!(' Al '), isNotNull);
      expect(holder.validator!(' Ali '), isNull);
      expect(holder.validator!('A' * 100), isNull);
      expect(holder.validator!('A' * 101), isNotNull);
      await enterAfterNotice(
        tester,
        find.byKey(const Key('payout-account')),
        '12.3456',
      );
      await tapVisible(tester, find.byKey(const Key('confirm-booking')));
      expect(bookingStore.itemId, isNull);
      expect(
        find.textContaining('Enter a bank account number with 6-20 digits'),
        findsWidgets,
      );

      await tapVisible(tester, find.text('DuitNow'));
      await tester.ensureVisible(find.byKey(const Key('payout-account')));
      final duitnow = tester.widget<TextFormField>(
        find.byKey(const Key('payout-account')),
      );
      expect(duitnow.validator!('ab-12 34'), isNull);
      expect(duitnow.validator!('A' * 20), isNull);
      for (final invalid in [
        'abc12',
        'A' * 21,
        'ab/1234',
        'ab.1234',
        '+60123456789',
      ]) {
        expect(duitnow.validator!(invalid), isNotNull, reason: invalid);
      }
      await enterAfterNotice(
        tester,
        find.byKey(const Key('payout-account')),
        'ab-12 34',
      );
      await tapVisible(tester, find.byKey(const Key('confirm-booking')));
      expect(bookingStore.payout?.accountRef, 'AB1234');
      expect(bookingStore.payout?.accountName, 'Alice');
    },
  );

  testWidgets('An expired estimate cannot be booked', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: BookingPage(
            active: true,
            requestedQuote: makeQuote(
              appraisedAt: DateTime.now().subtract(const Duration(days: 8)),
            ),
            accountStore: _MemoryAccountStore(),
            appraisalStore: _MemoryAppraisalStore(),
            bookingStore: _MemoryBookingStore(),
            onBooked: (_) {},
            onOpenProfile: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Expired'), findsOneWidget);
    expect(find.text('Get a new estimate'), findsOneWidget);
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('confirm-booking')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    final button = tester.widget<FilledButton>(
      find.byKey(const Key('confirm-booking')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('Full slots cannot be chosen', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: BookingPage(
            active: true,
            requestedQuote: quote,
            accountStore: _MemoryAccountStore(),
            appraisalStore: _MemoryAppraisalStore(),
            bookingStore: _MemoryBookingStore(
              slots: const [
                SlotAvailability(
                  slot: '09:00-11:00',
                  capacity: 1,
                  booked: 1,
                  available: 0,
                ),
                SlotAvailability(
                  slot: '11:00-13:00',
                  capacity: 1,
                  booked: 0,
                  available: 1,
                ),
              ],
            ),
            onBooked: (_) {},
            onOpenProfile: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const Key('booking-date')));
    await tapAfterNotice(tester, find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Full'), findsOneWidget);
    expect(find.text('1 left'), findsOneWidget);
    final full = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, '09:00 - 11:00'),
    );
    expect(full.onSelected, isNull);
  });

  testWidgets('assigned booking opens the customer tracking screen', (
    tester,
  ) async {
    final booking = BookingAppointment.fromMap(
      {
        'booking_id': 'booking-1',
        'customer_id': 'customer-1',
        'item_id': 'item-1',
        'pickup_address': '18 Jalan Maju, Segamat',
        'pickup_date': '2026-10-20',
        'pickup_time': '09:00-11:00',
        'booking_status': 'assigned',
        'created_at': '2026-10-18T02:00:00Z',
      },
      collector: {'collector_name': 'Collector B', 'vehicle_no': 'EC-22'},
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ActivityPage(
            active: true,
            onBook: (_) {},
            bookingStore: _MemoryBookingStore(bookings: [booking]),
            appraisalStore: _MemoryAppraisalStore(),
            trackingStore: _MemoryTrackingStore(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Assigned collector'), findsOneWidget);
    expect(find.text('EC-22'), findsOneWidget);
    await tapVisible(tester, find.text('Track collector'));
    expect(find.text('Live tracking'), findsOneWidget);
    expect(find.text('Collector B'), findsOneWidget);
  });

  testWidgets('Activity shows empty pickup state without fabricated records', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ActivityPage(
            active: true,
            bookingStore: _MemoryBookingStore(),
            appraisalStore: _MemoryAppraisalStore(),
            onBook: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No pickups yet'), findsOneWidget);
    expect(find.text('Appointment #EC-1042'), findsNothing);
  });

  testWidgets('Rescheduling to the same slot keeps the booking unchanged', (
    tester,
  ) async {
    final date = DateUtils.dateOnly(
      DateTime.now().add(const Duration(days: 5)),
    );
    final store = _MemoryBookingStore(
      bookings: [
        BookingAppointment(
          bookingId: 'booking-1',
          customerId: 'customer-1',
          itemId: 'item-1',
          pickupAddress: '33 Jalan Setia Jaya, Segamat',
          pickupDate: date,
          pickupTime: pickupSlots.first,
          bookingStatus: 'confirmed',
          createdAt: DateTime.now(),
          deviceName: 'Apple iPhone 13 128GB',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ActivityPage(
            active: true,
            bookingStore: store,
            appraisalStore: _MemoryAppraisalStore(),
            onBook: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Reschedule'));
    await tapAfterNotice(tester, find.text('Reschedule'));
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('OK'));
    await tester.pumpAndSettle();
    await tapAfterNotice(
      tester,
      find.text(pickupSlots.first.replaceAll('-', ' - ')),
    );
    await tester.pumpAndSettle();
    expect(store.rescheduleCalls, 0);
    expect(
      find.text('That is already your pickup slot. Nothing changed.'),
      findsOneWidget,
    );
  });
}
