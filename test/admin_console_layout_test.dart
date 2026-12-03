import 'package:ecocycle/src/screens/admin/admin_shell.dart';
import 'package:ecocycle/src/screens/admin/dashboard_bin_alerts_card.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'admin_dashboard_queues_test.dart'
    show dashboardCollections, DashboardMarket;
import 'admin_dashboard_weekly_test.dart' show weekFixture;
import 'admin_operations_test.dart' show FakeAdminStore, FakeDocuments;
import 'buyback_accounts_test.dart'
    show MemoryCollectorAccounts, MemoryPayoutStore;
import 'dashboard_bin_alerts_test.dart' show alertFixture;
import 'support/notification_fixtures.dart';
import 'support/reward_fixtures.dart';
import 'support/schedule_fixture.dart';
import 'support/smart_bin_admin_fixtures.dart';
import 'support/voucher_fixtures.dart';

const adminSections = {
  'Dashboard': ('Operations Dashboard', 'Admin'),
  'Home Collection': ('Collection Dispatch', 'Dispatch'),
  'Buyback payouts': ('Buyback payouts', 'Payments'),
  'Collectors': ('Collector Team', 'Roster'),
  'AI Pricing': ('AI Pricing', 'Pricing rules'),
  'Marketplace': ('Marketplace', 'Catalogue'),
  'Orders & Payments': ('Orders & Payments', 'Fulfilment'),
  'Smart Bins': ('Existing Smart Bins', 'Manage'),
  'Disposal records': ('Disposal records', 'Records'),
  'Rewards': ('Rewards', 'Manage'),
  'Users & Roles': ('Users & Roles', 'Permissions'),
  'Reports & Audit': ('Reports & Audit', 'Analytics'),
  'Notifications': ('Notification Composer', 'Messaging'),
  'Security': ('Security', 'Controls'),
};

Future<void> checkConsole(
  WidgetTester t,
  Size size,
  Brightness brightness, {
  Future<void> Function(String section)? capture,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  final reward = MemoryRewardStore();
  final notices = NotificationFixture();
  final bins = MemorySmartBinAdminStore();
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
      home: AdminShell(
        collectionStore: dashboardCollections(),
        marketplaceStore: DashboardMarket(),
        payoutStore: MemoryPayoutStore(),
        scheduleStore: MemoryScheduleStore(),
        collectorAccountStore: MemoryCollectorAccounts(),
        smartBinStore: bins,
        adminStore: FakeAdminStore(),
        documentStore: FakeDocuments(),
        notificationStore: notices,
        rewardStore: reward,
        voucherStore: MemoryAdminOfferStore(reward),
        loadWeek: () async => weekFixture(),
        loadBinAlerts: () async => [
          alertFixture(
            'BKT-SPT-002',
            'Bukit Siput',
            'dispatch',
            connection: 'lost',
            fill: 95,
          ),
          alertFixture(
            'SEG-003',
            'Taman Segamat',
            'offline',
            connection: 'lost',
            fill: 42,
          ),
          alertFixture('SB-ALI-004', 'Kampung Ali', 'almost_full', fill: 78),
          alertFixture(
            'SB-006',
            'Kampus Segamat',
            'setup',
            connection: 'never',
            fill: 0,
          ),
        ],
      ),
    ),
  );
  await t.pumpAndSettle();
  for (final entry in adminSections.entries) {
    if (entry.key != 'Dashboard') {
      if (size.width < 880) {
        await t.tap(find.byTooltip('Open navigation menu'));
        await t.pumpAndSettle();
      }
      final sidebar = find.byType(AdminSideNav);
      final link = find.descendant(of: sidebar, matching: find.text(entry.key));
      await t.scrollUntilVisible(
        link,
        160,
        scrollable: find
            .descendant(of: sidebar, matching: find.byType(Scrollable))
            .first,
      );
      // A link that was only partly in view has just been scrolled; lay the
      // list out again before aiming at it.
      await t.pumpAndSettle();
      await t.tap(link);
      await t.pumpAndSettle();
    }
    final header = find.byType(AdminHeader);
    final title = find.descendant(
      of: header,
      matching: find.text(entry.value.$1),
    );
    expect(title, findsOneWidget, reason: entry.key);
    expect(
      find.descendant(of: header, matching: find.text(entry.value.$2)),
      findsOneWidget,
    );
    expect(t.takeException(), isNull, reason: entry.key);
    if (entry.key == 'Disposal records') {
      expect(find.text('Demo access'), findsNothing);
    }
    await capture?.call(entry.key);
    if (entry.key == 'Dashboard') {
      final scroll = find
          .descendant(
            of: find.byType(AdminDashboardPage),
            matching: find.byType(Scrollable),
          )
          .first;
      final headingWidth =
          t.getTopRight(find.byTooltip('Refresh dashboard')).dx -
          t.getTopLeft(title).dx;
      final alerts = find.byType(DashboardBinAlertsCard);
      await t.scrollUntilVisible(alerts, 420, scrollable: scroll);
      await t.ensureVisible(alerts);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('View all alerts'));
      await t.pumpAndSettle();
      expect(find.text('Workspace'), findsNothing);
      expect(t.getSize(alerts).width, greaterThanOrEqualTo(headingWidth - 1));
      expect(find.text('3 to review'), findsOneWidget);
      await capture?.call('Smart Bin alerts');
    }
    if (entry.key == 'Collectors') {
      final tabs = find.byType(SegmentedButton<bool>).first;
      final left = t.getTopLeft(title).dx;
      expect(t.getTopLeft(tabs).dx, closeTo(left, 1));
      expect(t.getTopLeft(tabs).dy, greaterThan(t.getBottomLeft(header).dy));
      final create = find.widgetWithText(FilledButton, 'Create collector');
      if (size.width > 880) {
        expect(t.getSize(create).width, lessThan(320));
        expect(t.getCenter(tabs).dy, closeTo(t.getCenter(create).dy, 2));
      }
      await t.tap(find.text('Timetable'));
      await t.pumpAndSettle();
      expect(find.text('Collector timetable'), findsOneWidget);
      expect(
        t.getTopLeft(find.text('Collector timetable')).dx,
        closeTo(left, 1),
      );
      expect(
        t.getTopLeft(find.byType(SegmentedButton<bool>).first).dx,
        closeTo(left, 1),
      );
      expect(t.takeException(), isNull);
      await capture?.call('Collector timetable');
      await t.tap(find.text('Team'));
      await t.pumpAndSettle();
      expect(find.text('Collector Team'), findsOneWidget);
    }
    if (entry.key == 'Buyback payouts') {
      await t.tap(find.text('Recorded'));
      await t.pumpAndSettle();
      expect(find.text('No payouts in this view.'), findsOneWidget);
      await t.tap(find.text('Transfers to pay'));
      await t.pumpAndSettle();
      expect(find.text('Apple iPhone 15 256GB'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'absent');
      await t.pumpAndSettle();
      expect(find.text('No payouts in this view.'), findsOneWidget);
    }
  }
  await t.pumpWidget(const SizedBox());
  await t.runAsync(() async {
    await reward.close();
    await notices.close();
    await bins.close();
  });
}

void main() {
  for (final size in [const Size(1710, 950), const Size(390, 844)]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'all Admin destinations, labels and layout at ${size.width} in ${brightness.name}',
        (t) => checkConsole(t, size, brightness),
      );
    }
  }
}
