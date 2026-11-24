import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/booking_data.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/screens/admin/home_collection_admin_page.dart';
import 'package:ecocycle/src/screens/admin/admin_shell.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/screens/admin/marketplace_admin_page.dart';
import 'package:ecocycle/src/screens/collector/collector_shell.dart';
import 'package:ecocycle/src/screens/customer/activity_page.dart';
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/screens/shared/notification_destinations.dart';
import 'package:ecocycle/src/services/booking_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/notification_fixtures.dart';
import 'home_collection_test.dart' as hc;
import 'marketplace_admin_test.dart' as admin;
import 'order_returns_test.dart' as market;

AppNotification notice(
  String event, {
  String? id,
  String? type,
  String? code,
  String? dedupe,
  String body = '',
}) => AppNotification(
  id: event,
  eventKey: event,
  category: 'collection',
  title: event,
  body: body,
  createdAt: DateTime(2026, 11, 18),
  relatedId: id,
  relatedType: type,
  relatedCode: code,
  dedupeKey: dedupe,
);

class BookingFixture implements BookingStore {
  BookingFixture(this.status);
  final String status;
  @override
  Stream<List<BookingAppointment>> watch({String? bookingId}) {
    expect(bookingId, hc.bookingId);
    final date = DateTime(2026, 11, 18);
    return Stream.value([
      BookingAppointment(
        bookingId: hc.bookingId,
        customerId: 'c',
        itemId: 'i',
        deviceName: 'Test device',
        pickupAddress: 'Home',
        pickupDate: date,
        pickupTime: '09:00-11:00',
        bookingStatus: status,
        createdAt: date,
        handover: const HandoverStatus(code: '123456'),
        wipeConsent: DataWipeConsent(
          consentedAt: date,
          certificateRequested: true,
          certifiedAt: date,
          wipeStartedAt: date,
          wipeCompletedAt: date,
        ),
      ),
    ]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const customer = LoginRole.customer,
      collector = LoginRole.collector,
      administrator = LoginRole.admin;
  test('actions are selected by role, event and stored record reference', () {
    for (final (role, event, type, label) in [
      (customer, 'offer_ready', 'booking', 'Review offer'),
      (customer, 'collector_en_route', 'booking', 'Track collector'),
      (customer, 'collector_arrived', 'booking', 'View handover code'),
      (customer, 'wipe_certificate', 'booking', 'View certificate'),
      (customer, 'return_update', 'order', 'View order'),
      (collector, 'offer_accepted', 'booking', 'View task'),
      (administrator, 'admin_exception', 'booking', 'Review visit report'),
      (administrator, 'admin_price_review', 'booking', 'Review price'),
      (administrator, 'admin_payout_due', 'booking', 'View payout'),
      (administrator, 'admin_return_requested', 'order', 'Review return'),
    ]) {
      final row = notice(event, type: type, id: 'known-id');
      expect(notificationActionLabel(row, role: role), label);
      for (final other in LoginRole.values.where((r) => r != role)) {
        expect(notificationActionLabel(row, role: other), isNull);
      }
      expect(
        notificationActionLabel(notice(event, type: type), role: role),
        isNull,
      );
    }
    for (final event in ['announcement', 'task_reassigned', 'task_cancelled']) {
      expect(
        notificationActionLabel(
          notice(event, id: 'old', type: 'booking'),
          role: collector,
        ),
        isNull,
      );
    }
  });

  test('dated, legacy daily, undated batch and tomorrow schedule alerts', () {
    final expected = DateTime(2026, 11, 22);
    expect(
      notificationScheduleDate(
        notice('collector_schedule', code: '2026-11-22'),
      ),
      expected,
    );
    expect(
      notificationScheduleDate(
        notice('collector_schedule', body: 'For 22 Nov 2026.'),
      ),
      expected,
    );
    expect(
      notificationScheduleDate(
        notice('collector_reminder', dedupe: 'collector_reminder:u:2026-11-22'),
      ),
      expected,
    );
    expect(
      notificationScheduleDate(
        notice('collector_schedule', body: '3 days updated.'),
      ),
      isNull,
    );
    expect(
      notificationScheduleDate(
        notice('collector_schedule', code: '2026-02-31'),
      ),
      isNull,
    );
  });

  Future<void> mount(WidgetTester t, Widget page) async {
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: page),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets(
    'customer arrival opens the live code and a completed pickup hides the old code',
    (t) async {
      for (final status in ['arrived', 'completed']) {
        await mount(
          t,
          ActivityPage.booking(
            key: ValueKey(status),
            bookingId: hc.bookingId,
            detailView: BookingDetailView.handover,
            bookingStore: BookingFixture(status),
          ),
        );
        expect(
          find.text('123 456'),
          status == 'arrived' ? findsOneWidget : findsNothing,
        );
        expect(find.text('Test device'), findsOneWidget);
      }
    },
  );
  testWidgets(
    'certificate opens the recorded start and completion times directly',
    (t) async {
      await mount(
        t,
        ActivityPage.booking(
          bookingId: hc.bookingId,
          detailView: BookingDetailView.certificate,
          bookingStore: BookingFixture('completed'),
        ),
      );
      expect(find.text('Wipe started'), findsOneWidget);
      expect(find.text('Wipe completed'), findsOneWidget);
      expect(find.text('Download certificate PDF'), findsOneWidget);
      expect(find.text('Certificate issued'), findsOneWidget);
    },
  );
  testWidgets('mobile and desktop admin bells open with admin permissions', (
    t,
  ) async {
    final notifications = NotificationFixture();
    addTearDown(notifications.close);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    for (final width in [390.0, 1400.0]) {
      t.view.physicalSize = Size(width, 900);
      await mount(
        t,
        AdminShell(
          collectionStore: hc.FakeCollectionStore(hc.jobWithStatus('pending')),
          notificationStore: notifications,
        ),
      );
      expect(
        t.widget<NotificationBell>(find.byType(NotificationBell)).role,
        LoginRole.admin,
      );
      await t.tap(find.byTooltip('Notifications'));
      await t.pumpAndSettle();
      expect(
        t
            .widget<NotificationCenterPage>(find.byType(NotificationCenterPage))
            .role,
        LoginRole.admin,
      );
      await t.pageBack();
      await t.pumpAndSettle();
    }
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('assigned collector opens the current task from History', (
    t,
  ) async {
    final notices = NotificationFixture()
      ..rows = [notice('task_assigned', id: hc.bookingId, type: 'booking')];
    addTearDown(notices.close);
    await mount(
      t,
      CollectorShell(
        collectionStore: hc.FakeCollectionStore(hc.jobWithStatus('assigned')),
        notificationStore: notices,
      ),
    );
    await t.tap(find.text('History'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Notifications, 1 unread'));
    await t.pumpAndSettle();
    await t.tap(find.text('task_assigned'));
    await t.pumpAndSettle();
    expect(find.text('All assigned tasks'), findsOneWidget);
    expect(find.text('Customer A'), findsOneWidget);
    expect(notices.read, ['task_assigned']);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'old collector assignment cannot open another pickup and returns to active tasks',
    (t) async {
      final notices = NotificationFixture()
        ..rows = [notice('task_assigned', id: 'reassigned', type: 'booking')];
      addTearDown(notices.close);
      await mount(
        t,
        CollectorShell(
          collectionStore: hc.FakeCollectionStore(hc.jobWithStatus('assigned')),
          notificationStore: notices,
        ),
      );
      await t.tap(find.byTooltip('Notifications, 1 unread'));
      await t.pumpAndSettle();
      await t.tap(find.text('View task'));
      await t.pumpAndSettle();
      expect(
        find.text('This task is no longer available to you.'),
        findsOneWidget,
      );
      expect(find.text('Customer A'), findsNothing);
      await t.tap(find.text('All assigned tasks'));
      await t.pumpAndSettle();
      expect(find.text('Customer A'), findsOneWidget);
      expect(notices.read, ['task_assigned']);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('admin booking targets only the requested pickup', (t) async {
    final store = hc.FakeCollectionStore(hc.jobWithStatus('pending'));
    await mount(t, HomeCollectionAdminPage(bookingId: 'absent', store: store));
    expect(find.text('This booking is no longer available.'), findsOneWidget);
    expect(find.text('Confirm'), findsNothing);
    await mount(
      t,
      HomeCollectionAdminPage(
        key: const ValueKey('valid'),
        bookingId: hc.bookingId,
        store: store,
      ),
    );
    expect(find.text('Confirm'), findsOneWidget);
  });
  testWidgets(
    'customer order resolves exact ID and shows the latest refund state',
    (t) async {
      final store = market.ReturnStore(
        market.order(status: 'refunded', paymentStatus: 'refunded'),
      );
      await mount(
        t,
        CustomerOrderByIdPage(orderId: market.orderId, store: store),
      );
      expect(find.text('Order Detail'), findsOneWidget);
      expect(find.textContaining('Refunded', findRichText: true), findsWidgets);
      await mount(
        t,
        CustomerOrderByIdPage(
          key: const ValueKey('missing'),
          orderId: 'missing',
          store: store,
        ),
      );
      expect(
        find.text('This order is no longer available to you.'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'a notification for an older cancellation cannot approve the newer return on the same order',
    (t) async {
      const id = '12345678-0000-0000-0000-000000000000';
      final store = admin.FakeAdminMarketStore()
        ..request = ReturnRequest(
          returnId: 'new-return',
          orderId: id,
          requestType: 'return',
          reasonCode: 'defective',
          details: 'Later return',
          status: 'requested',
          requestedAt: DateTime.now(),
        );
      final old = notice(
        'admin_return_requested',
        id: id,
        type: 'order',
        dedupe: 'admin_return_requested:old-cancel',
      );
      expect(notificationReturnId(old), 'old-cancel');
      await mount(
        t,
        AdminMarketplaceOrdersPage(
          orderId: id,
          returnId: notificationReturnId(old),
          store: store,
        ),
      );
      expect(
        find.text(
          'This return or cancellation request is no longer available.',
        ),
        findsOneWidget,
      );
      expect(find.text('Approve'), findsNothing);
      store.request = ReturnRequest(
        returnId: 'old-cancel',
        orderId: id,
        requestType: 'cancel',
        reasonCode: 'changed_mind',
        details: 'Original cancellation',
        status: 'rejected',
        requestedAt: DateTime.now(),
      );
      await mount(
        t,
        AdminMarketplaceOrdersPage(
          key: const ValueKey('historical'),
          orderId: id,
          returnId: notificationReturnId(old),
          store: store,
        ),
      );
      expect(find.textContaining('Original cancellation'), findsOneWidget);
      expect(find.text('Approve'), findsNothing);
      expect(find.text('Ship order'), findsNothing);
    },
  );
  testWidgets(
    'admin return link to a refunded order does not offer a second refund',
    (t) async {
      final store = admin.FakeAdminMarketStore()
        ..orderStatus = 'refunded'
        ..paymentStatus = 'refunded';
      await mount(
        t,
        AdminMarketplaceOrdersPage(
          orderId: '12345678-0000-0000-0000-000000000000',
          store: store,
        ),
      );
      expect(find.textContaining('iPhone 13'), findsOneWidget);
      expect(find.text('Cancel and refund'), findsNothing);
      expect(find.text('Ship order'), findsNothing);
      expect(store.calls, isEmpty);
    },
  );
}
