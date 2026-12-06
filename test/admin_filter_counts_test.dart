import 'package:ecocycle/src/screens/admin/admin_users_page.dart';
import 'package:ecocycle/src/screens/admin/admin_widgets.dart';
import 'package:ecocycle/src/screens/admin/buyback_payouts_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'admin_operations_test.dart' show FakeAdminStore, pumpPage;
import 'buyback_accounts_test.dart' show MemoryPayoutStore;

/// The number shown on the chip named [label].
int? countOn(WidgetTester t, String label) => t
    .widget<FilterCountLabel>(
      find.descendant(
        of: find.widgetWithText(ChoiceChip, label),
        matching: find.byType(FilterCountLabel),
      ),
    )
    .count;

void main() {
  testWidgets('the label stands alone until the list is read', (t) async {
    Widget label(int? count) => MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: Center(child: FilterCountLabel('To ship', count, selected: true)),
      ),
    );
    await t.pumpWidget(label(null));
    expect(find.text('To ship'), findsOneWidget);
    expect(find.byType(DecoratedBox), findsNothing);
    await t.pumpWidget(label(0));
    expect(find.text('To ship'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
    await t.pumpWidget(label(1280));
    expect(find.text('1280'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('each account filter shows how many accounts it lists', (
    t,
  ) async {
    await pumpPage(t, AdminUsersPage(store: FakeAdminStore()));
    const filters = ['All', 'Customers', 'Collectors', 'Admins', 'Inactive'];
    for (final name in filters) {
      await t.tap(find.widgetWithText(ChoiceChip, name));
      await t.pumpAndSettle();
      expect(
        find.byType(PopupMenuButton<String>).evaluate().length,
        countOn(t, name),
        reason: name,
      );
    }
    expect(countOn(t, 'All'), 5);
    expect(
      filters.skip(1).fold(0, (sum, name) => sum + countOn(t, name)!),
      5,
      reason: 'every account sits in exactly one filter besides All',
    );

    // The numbers follow the search box, so they match what a click shows.
    await t.enterText(find.byKey(const Key('user-search')), 'chong');
    await t.pumpAndSettle();
    expect(countOn(t, 'All'), 1);
    expect(countOn(t, 'Collectors'), 1);
    expect(countOn(t, 'Customers'), 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('each payout filter shows how many payouts it lists', (t) async {
    await pumpPage(t, BuybackPayoutsPage(store: MemoryPayoutStore()));
    expect(countOn(t, 'To pay'), 1);
    expect(countOn(t, 'Transfers to pay'), 1);
    expect(countOn(t, 'Recorded'), 0);
    expect(countOn(t, 'All'), 1);
    await t.tap(find.widgetWithText(ChoiceChip, 'Recorded'));
    await t.pumpAndSettle();
    expect(find.text('No payouts in this view.'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'absent');
    await t.pumpAndSettle();
    expect(countOn(t, 'To pay'), 0);
    expect(countOn(t, 'All'), 0);
    expect(t.takeException(), isNull);
  });
}
