import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/notification_fixtures.dart';

/// Tab label in the Notification Center and the category it filters by.
const _tabs = {
  'Smart Bin': 'smart_bin',
  'Collection': 'collection',
  'Market': 'market',
  'Reward': 'reward',
  'Notices': 'announcement',
};

/// One real event per tab for each role, as listed in
/// `public.notification_setting`. A tab that is missing for a role has no
/// event for that role in the database.
const _events = {
  LoginRole.customer: {
    'smart_bin': 'sb_disposal_accepted',
    'collection': 'booking_confirmed',
    'market': 'order_shipped',
    'reward': 'rw_points_earned',
    'announcement': 'announcement',
  },
  LoginRole.collector: {
    'smart_bin': 'sb_clearance_changed',
    'collection': 'task_assigned',
    'announcement': 'announcement',
  },
  LoginRole.admin: {
    'smart_bin': 'sb_bin_full',
    'collection': 'admin_new_booking',
    'market': 'admin_new_order',
    'reward': 'rw_voucher_stock',
  },
};

AppNotification _notice(String category, String event) => AppNotification(
  id: event,
  category: category,
  eventKey: event,
  title: 'Notice $event',
  body: 'Body of $event.',
  createdAt: DateTime(2026, 12, 5),
  subsystem: category == 'smart_bin' ? 'smart_bin' : 'home_collection',
);

void main() {
  late NotificationFixture store;
  setUp(() => store = NotificationFixture());
  tearDown(() => store.close());

  for (final role in LoginRole.values) {
    final events = _events[role];
    if (events == null) continue;
    testWidgets('${role.name}: every tab shows only its own notices', (
      t,
    ) async {
      // The project owner's phone: 360dp wide with a larger system font.
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      store.rows = [
        for (final entry in events.entries) _notice(entry.key, entry.value),
      ];
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.15)),
            child: child!,
          ),
          home: NotificationCenterPage(store: store, role: role),
        ),
      );
      await t.pumpAndSettle();

      // All: every notice of this role is listed.
      for (final event in events.values) {
        await t.scrollUntilVisible(
          find.text('Notice $event'),
          120,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.text('Notice $event'), findsOneWidget);
      }

      for (final tab in _tabs.entries) {
        final chip = find.widgetWithText(ChoiceChip, tab.key);
        await t.ensureVisible(chip);
        await t.pumpAndSettle();
        await t.tap(chip);
        await t.pumpAndSettle();
        final own = events[tab.value];
        if (own == null) {
          expect(
            find.text('Nothing here yet'),
            findsOneWidget,
            reason: '${role.name} has no ${tab.key} events',
          );
        } else {
          expect(
            find.text('Notice $own'),
            findsOneWidget,
            reason: '${tab.key} tab for ${role.name}',
          );
        }
        for (final other in events.entries) {
          if (other.key == tab.value) continue;
          expect(
            find.text('Notice ${other.value}'),
            findsNothing,
            reason: '${other.value} must not appear under ${tab.key}',
          );
        }
      }
      expect(t.takeException(), isNull);
    });
  }
}
