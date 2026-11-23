import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/models/booking_data.dart';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/screens/admin/home_collection_admin_page.dart';
import 'package:ecocycle/src/screens/collector/home_collection_collector_page.dart';
import 'package:ecocycle/src/screens/customer/activity_page.dart';
import 'package:ecocycle/src/screens/customer/booking_confirmation_page.dart';
import 'package:ecocycle/src/screens/customer/live_tracking_page.dart';
import 'package:ecocycle/src/services/appraisal_store.dart';
import 'package:ecocycle/src/services/booking_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_collection_test.dart' as collection;

const detailAddress =
    '33 Jalan S/J 12, Taman Setia Jaya, 83000 Batu Pahat, Johor, Malaysia. '
    'Please meet at the guardhouse beside the visitor parking.';
const detailNote =
    'The customer has backed up their files. Keep the device at the facility '
    'until the requested data wipe and certificate are complete.';

CollectionJob detailJob(String status) => collection.serviceJob(
  status,
  extra: {
    'pickup_address': detailAddress,
    'customer_phone': '0123456789',
    'payout_method': 'bank_transfer',
    'payout_account_name': 'Nur Aisyah Binti Abdullah',
    'payout_account_ref': '123456789012',
    'payout_bank_name': 'Hong Leong Bank',
    'payout_amount': 788,
    'payout_status': 'awaiting_offer',
    'wipe_consented_at': '2026-10-18T02:00:00Z',
    'wipe_certificate_requested': true,
    'wipe_note': detailNote,
  },
);

class DetailBookingStore implements BookingStore {
  DetailBookingStore([this.status = 'pending']);
  final String status;

  @override
  Stream<List<BookingAppointment>> watch({String? bookingId}) {
    final job = detailJob(status);
    return Stream.value([
      BookingAppointment(
        bookingId: job.bookingId,
        customerId: job.customerId,
        itemId: job.itemId,
        pickupAddress: job.pickupAddress,
        pickupDate: job.pickupDate,
        pickupTime: job.pickupTime,
        bookingStatus: job.bookingStatus,
        createdAt: job.createdAt,
        deviceName: job.deviceName,
        estimatedPrice: job.estimatedPrice,
        payout: job.payout,
        wipeConsent: job.wipeConsent,
      ),
    ]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class DetailAppraisalStore implements AppraisalStore {
  @override
  Future<List<AppraisalRecord>> recent({int limit = 5, int offset = 0}) async =>
      [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class DetailTrackingStore extends collection.FakeTrackingStore {
  @override
  Stream<PickupTrackingDetails?> watchDetails(String bookingId) => Stream.value(
    PickupTrackingDetails(
      bookingId: bookingId,
      bookingStatus: 'assigned',
      pickupAddress: detailAddress,
      pickupDate: DateTime(2026, 11, 7),
      pickupTime: '09:00-11:00',
      collectorName: 'Collector B',
      vehicleNo: 'EC-22',
    ),
  );
}

Widget detailPage(
  String page, {
  collection.FakeCollectionStore? store,
  String? status,
}) => switch (page) {
  'admin' => Scaffold(
    body: HomeCollectionAdminPage(
      store: store ?? collection.FakeCollectionStore(detailJob('pending')),
    ),
  ),
  'collector' || 'handover' => Scaffold(
    body: HomeCollectionCollectorPage(
      view: page == 'handover' ? 2 : 0,
      store:
          store ??
          collection.FakeCollectionStore(detailJob(status ?? 'assigned')),
      trackingStore: collection.FakeTrackingStore(),
    ),
  ),
  'confirmation' => BookingConfirmationPage(
    bookingId: collection.bookingId,
    deviceName: 'Apple iPhone 16 128GB',
    pickupAddress: detailAddress,
    pickupDate: DateTime(2026, 11, 7),
    pickupTime: '09:00-11:00',
    payout: const PayoutDetails.bank(
      accountName: 'Nur Aisyah Binti Abdullah',
      accountRef: '123456789012',
      bankName: 'Hong Leong Bank',
    ),
    certificateRequested: true,
    estimatedPrice: 788,
  ),
  'activity' => Scaffold(
    body: ActivityPage(
      active: true,
      onBook: (_) {},
      bookingStore: DetailBookingStore(status ?? 'pending'),
      appraisalStore: DetailAppraisalStore(),
    ),
  ),
  'tracking' => LiveTrackingPage(
    bookingId: collection.bookingId,
    store: DetailTrackingStore(),
  ),
  _ => throw ArgumentError.value(page),
};

Finder detailRow(String label) => find.byWidgetPredicate(
  (widget) => widget is InfoRow && widget.label == label,
);

Future<void> expectAlignedDetail(WidgetTester tester, String label) async {
  final row = detailRow(label);
  if (row.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      row,
      250,
      scrollable: find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
  }
  expect(row, findsOneWidget, reason: label);
  final widget = tester.widget<InfoRow>(row);
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  final labelFinder = find.descendant(of: row, matching: find.text(label));
  final valueFinder = find.descendant(
    of: row,
    matching: find.text(widget.value),
  );
  final labelRect = tester.getRect(labelFinder);
  final valueRect = tester.getRect(valueFinder);
  final scale = MediaQuery.textScalerOf(tester.element(row)).scale(14);
  if (tester.getSize(row).width < 400 || scale > 19.6) {
    expect(valueRect.left, closeTo(labelRect.left, .1), reason: label);
    expect(valueRect.top, greaterThan(labelRect.bottom), reason: label);
  } else {
    expect(valueRect.left, greaterThan(labelRect.right), reason: label);
    expect(valueRect.top, closeTo(labelRect.top, .1), reason: label);
  }
  final value = tester.widget<Text>(valueFinder);
  expect(value.textAlign, TextAlign.start);
  expect(value.maxLines, isNull);
  expect(value.softWrap, isTrue);
  expect(tester.takeException(), isNull);
}

void main() {
  for (final dark in [false, true]) {
    for (final (page, status, label) in [
      ('activity', 'exception_review', 'Visit under review'),
      ('activity', 'awaiting_customer', 'Review offer'),
      ('collector', 'exception_review', 'Visit exception'),
      ('collector', 'awaiting_customer', 'Awaiting customer'),
      ('handover', 'awaiting_customer', 'Awaiting customer'),
    ]) {
      testWidgets('long status $page $status dark=$dark', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 740);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.dark : AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.8)),
              child: child!,
            ),
            home: detailPage(page, status: status),
          ),
        );
        await tester.pumpAndSettle();
        final badge = find.byWidgetPredicate(
          (widget) => widget is StatusBadge && widget.label == label,
        );
        await tester.scrollUntilVisible(
          badge,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(badge, findsOneWidget);
        final card = find
            .ancestor(of: badge, matching: find.byType(SurfaceCard))
            .first;
        final badgeRect = tester.getRect(badge);
        final cardRect = tester.getRect(card);
        expect(badgeRect.left, greaterThanOrEqualTo(cardRect.left));
        expect(badgeRect.right, lessThanOrEqualTo(cardRect.right));
        final title = find.descendant(
          of: card,
          matching: find.text(
            page == 'handover' ? 'Current handover' : 'Apple iPhone 16 128GB',
          ),
        );
        final titleRect = tester.getRect(title);
        expect(titleRect.width, greaterThan(100));
        expect(titleRect.overlaps(badgeRect), isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
    for (final (width, scale) in [(430.0, 1.0), (320.0, 1.8), (1200.0, 1.0)]) {
      for (final page in [
        'admin',
        'collector',
        'confirmation',
        'activity',
        'tracking',
      ]) {
        testWidgets('$page details: dark=$dark width=$width scale=$scale', (
          tester,
        ) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 740);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            MaterialApp(
              theme: dark ? AppTheme.dark : AppTheme.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: detailPage(page),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          for (final label in [
            'Address',
            if (page != 'tracking') 'Payout',
            if (page != 'tracking' && page != 'collector') 'Data wipe',
            if (page == 'admin') 'Wipe note',
          ]) {
            await expectAlignedDetail(tester, label);
          }
          if (page == 'admin' && width == 1200) {
            // Short details retain their aligned value column.
            final customer = detailRow('Customer');
            final phone = detailRow('Phone');
            final customerValue = find.descendant(
              of: customer,
              matching: find.text('Customer A'),
            );
            final phoneValue = find.descendant(
              of: phone,
              matching: find.text('0123456789'),
            );
            expect(
              tester.getTopLeft(customerValue).dx,
              tester.getTopLeft(phoneValue).dx,
            );
            expect(
              tester.getTopLeft(customerValue).dx,
              greaterThan(tester.getTopLeft(customer).dx),
            );
            final address = tester.widget<InfoRow>(detailRow('Address'));
            expect(
              tester.getTopLeft(find.text(address.value)).dx,
              tester.getTopLeft(customerValue).dx,
            );
          }
          if (page == 'collector') {
            final action = find.text('Start journey');
            await tester.ensureVisible(action);
            await tester.pumpAndSettle();
            expect(action.hitTestable(), findsOneWidget);
            expect(
              tester.getRect(action).bottom,
              lessThan(tester.getRect(find.text('Customer photo & check')).top),
            );
          }
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }
  }
}
