import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/screens/shared/notification_destinations.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/notification_fixtures.dart';
import 'package:ecocycle/src/screens/admin/admin_notifications_page.dart';

AppNotification smartNotice(
  String id, {
  String event = 'sb_disposal_accepted',
  String type = 'disposal',
  String category = 'smart_bin',
}) => AppNotification(
  id: id,
  category: category,
  eventKey: event,
  title: 'Notification $id',
  body: 'Demo: USB cable accepted at Bukit Siput.',
  createdAt: DateTime(2026, 11, 18),
  subsystem: 'smart_bin',
  relatedType: type,
  relatedId: '11111111-1111-4111-8111-111111111111',
  relatedCode: 'BKT-SPT-002',
);

void main() {
  test('payment notifications retain their receipt link after merging', () {
    for (final event in ['payout_paid', 'payout_issue_resolved']) {
      final row = smartNotice('payment', event: event, type: 'booking');
      expect(
        notificationActionLabel(row, role: LoginRole.customer),
        'View payment',
      );
    }
    final booking = smartNotice(
      'booking',
      event: 'booking_created',
      type: 'booking',
    );
    expect(notificationActionLabel(booking, role: LoginRole.customer), isNull);
  });
  late NotificationFixture store;
  setUp(() => store = NotificationFixture());
  tearDown(() => store.close());
  Future<void> open(
    WidgetTester t, {
    bool admin = false,
    Future<void> Function(BuildContext, AppNotification)? action,
  }) async {
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: NotificationCenterPage(
          store: store,
          role: admin ? LoginRole.admin : LoginRole.customer,
          onOpen: action,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  test(
    'all original notification attributes and the readable bin link survive parsing',
    () {
      final row = AppNotification.fromMap({
        'notification_id': 'n',
        'recipient_id': 'u',
        'subsystem': 'smart_bin',
        'category': 'smart_bin',
        'event_key': 'sb_bin_full',
        'title': 'Bin full',
        'body': 'Check bin',
        'related_type': 'smart_bin',
        'related_id': null,
        'related_code': 'SB-001',
        'announcement_id': 'notice',
        'dedupe_key': 'key',
        'created_at': '2026-11-18T00:00:00Z',
        'read_at': null,
      });
      expect(row.recipientId, 'u');
      expect(row.relatedCode, 'SB-001');
      expect(row.announcementId, 'notice');
      expect(row.dedupeKey, 'key');
      expect(
        notificationActionLabel(row, role: LoginRole.admin),
        'View Smart Bin',
      );
      expect(notificationActionLabel(row, role: LoginRole.customer), isNull);
    },
  );
  testWidgets('Smart Bin filter excludes wallet and collection alerts', (
    t,
  ) async {
    store.rows = [
      smartNotice('bin'),
      smartNotice(
        'wallet',
        event: 'rw_points_earned',
        type: 'reward_transaction',
        category: 'reward',
      ),
    ];
    await open(t);
    await t.tap(find.text('Smart Bin'));
    await t.pumpAndSettle();
    expect(find.text('Notification bin'), findsOneWidget);
    expect(find.text('Notification wallet'), findsNothing);
    expect(find.text('View disposal'), findsOneWidget);
  });
  testWidgets(
    'opening a disposal marks it read and passes its exact record to the link handler',
    (t) async {
      store.rows = [smartNotice('one')];
      AppNotification? opened;
      await open(
        t,
        action: (_, r) async {
          opened = r;
        },
      );
      await t.tap(find.text('View disposal'));
      await t.pumpAndSettle();
      expect(store.read, ['one']);
      expect(opened?.relatedId, store.rows.single.relatedId);
      expect(find.text('All read'), findsOneWidget);
    },
  );
  testWidgets(
    'admin disposal link uses the administrator route label and bin code',
    (t) async {
      store.rows = [smartNotice('one')];
      await open(t, admin: true, action: (_, r) async {});
      expect(find.text('View disposals'), findsOneWidget);
      expect(find.text('View disposal'), findsNothing);
    },
  );
  testWidgets('failed mark-read restores unread and does not navigate', (
    t,
  ) async {
    store.rows = [smartNotice('one')];
    store.readFailure = Exception('Fixture');
    var opened = false;
    await open(
      t,
      action: (_, r) async {
        opened = true;
      },
    );
    await t.tap(find.text('View disposal'));
    await t.pumpAndSettle();
    expect(opened, false);
    expect(find.text('1 new'), findsOneWidget);
  });
  testWidgets(
    'an account change clears old rows and ignores old-stream arrivals',
    (t) async {
      store.rows = [smartNotice('old')];
      await open(t);
      final old = store.streams.first;
      store.change('customer-b', [smartNotice('new')]);
      await t.pumpAndSettle();
      old.add([smartNotice('late-old')]);
      await t.pumpAndSettle();
      expect(find.text('Notification old'), findsNothing);
      expect(find.text('Notification late-old'), findsNothing);
      expect(find.text('Notification new'), findsOneWidget);
    },
  );
  testWidgets(
    'notification bell resets identity and syncs reminders only in foreground',
    (t) async {
      store.rows = [smartNotice('old')];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: NotificationBell(store: store)),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byTooltip('Notifications, 1 unread'), findsOneWidget);
      store.change(null, []);
      await t.pumpAndSettle();
      expect(find.byTooltip('Notifications'), findsOneWidget);
      final before = store.syncs;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pump(const Duration(minutes: 2));
      expect(store.syncs, before);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(store.syncs, greaterThan(before));
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'admin settings filter keeps Smart Bin controls separate from reward and collection events',
    (t) async {
      t.view.physicalSize = const Size(1200, 1500);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(body: AdminNotificationsPage(store: store)),
        ),
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.widgetWithText(ChoiceChip, 'Smart Bin'));
      await t.tap(find.widgetWithText(ChoiceChip, 'Smart Bin'));
      await t.pumpAndSettle();
      expect(find.text('Smart Bin: full'), findsOneWidget);
      expect(find.text('Rewards: points earned'), findsNothing);
      expect(find.text('Pickup confirmed'), findsNothing);
      await t.ensureVisible(find.text('Smart Bin: full'));
      await t.tap(find.text('Smart Bin: full'));
      await t.pumpAndSettle();
      expect(store.settingsChanged.single, ('sb_bin_full', false));
    },
  );
}
