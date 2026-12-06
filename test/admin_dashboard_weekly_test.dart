import 'package:ecocycle/src/screens/admin/dashboard_weekly_card.dart';
import 'package:ecocycle/src/services/dashboard_weekly_activity.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DashboardWeek weekFixture() => DashboardWeek.fromMap({
  'days': [
    for (var day = 12; day <= 18; day++)
      {
        'day': '2026-11-$day',
        'metrics': {
          for (final metric in WeeklyMetric.values)
            metric.name: {
              'real': day == 18 ? metric.index + 1 : 0,
              'demo': day == 12 ? 4 : 0,
              'unknown': day == 15 && metric == WeeklyMetric.orders ? 1 : 0,
            },
        },
      },
  ],
});

void main() {
  testWidgets(
    'weekly totals count test-mode orders and demo-shortcut pickups, leave out demo deposits and switch metric without extra reads',
    (t) async {
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      int reads = 0;
      Future<DashboardWeek> load() async {
        reads++;
        return weekFixture();
      }

      Future<void> draw(int version) async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DashboardWeeklyCard(revision: version, load: load),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await draw(0);
      // There is no switch for demo records.
      expect(find.byType(Switch), findsNothing);
      expect(find.textContaining('Demo'), findsNothing);
      Finder total(String metric, String n) => find.descendant(
        of: find.widgetWithText(InkWell, metric),
        matching: find.text(n),
      );
      // A pickup finished with a demo shortcut is counted: 1 real on the
      // 18th plus 4 on the 12th.
      expect(total('Completed pickups', '5'), findsOneWidget);
      await t.tap(find.text('Paid orders'));
      await t.pumpAndSettle();
      // Orders paid in Stripe test mode arrive as demo and are counted:
      // 2 real on the 18th plus 4 test-mode on the 12th.
      expect(total('Paid orders', '6'), findsOneWidget);
      // Deposits made in demo mode stay out.
      expect(total('Completed pickups', '5'), findsOneWidget);
      expect(total('Accepted deposits', '3'), findsOneWidget);
      expect(find.textContaining('unverified source'), findsOneWidget);
      expect(reads, 1);
      await draw(1);
      expect(reads, 2);
      // The chosen metric survives a refresh.
      expect(total('Paid orders', '6'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'weekly activity can retry an unavailable RPC without showing false totals',
    (t) async {
      var online = false;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DashboardWeeklyCard(
              revision: 0,
              load: () async {
                if (!online) throw StateError('offline');
                return weekFixture();
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Weekly activity could not be loaded.'), findsOneWidget);
      online = true;
      await t.tap(find.text('Retry activity'));
      await t.pumpAndSettle();
      expect(find.text('Completed pickups'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
