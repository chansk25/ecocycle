import 'dart:async';
import 'package:ecocycle/src/widgets/smart_bin_accepted_items.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/smart_bin_fixtures.dart';

void main() {
  late MemoryDisposalStore store;
  setUp(() => store = MemoryDisposalStore(DateTime.now()));
  tearDown(() => store.close());
  Future<void> open(
    WidgetTester tester, {
    ThemeData? theme,
    double scale = 1,
    bool pending = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSmartBinAcceptedItems(context, store: store),
              child: const Text('Show accepted items'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Show accepted items'));
    if (pending) {
      await tester.pump();
    } else {
      await tester.pumpAndSettle();
    }
  }

  Future<void> close(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  testWidgets('only server-provided active item types appear', (tester) async {
    store.acceptedItemTypes = ['phone_charger'];
    await open(tester);
    expect(find.text('Phone chargers'), findsOneWidget);
    expect(find.text('USB cables'), findsNothing);
    expect(find.text('Computer mice'), findsNothing);
    expect(store.acceptedItemLoads, 1);
    expect(store.createCount, 0);
    expect(store.records, isEmpty);
    await close(tester);
  });
  testWidgets(
    'an open list refreshes deactivation and manual refresh sees reactivation',
    (tester) async {
      await open(tester);
      store.acceptedItemTypes = ['computer_mouse'];
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('Phone chargers'), findsNothing);
      expect(find.text('Computer mice'), findsOneWidget);
      store.acceptedItemTypes = ['computer_mouse', 'phone_charger'];
      await tester.tap(find.byTooltip('Refresh accepted items'));
      await tester.pumpAndSettle();
      expect(find.text('Phone chargers'), findsOneWidget);
      await close(tester);
    },
  );
  testWidgets('an empty active list does not fall back to a fixed catalogue', (
    tester,
  ) async {
    store.acceptedItemTypes = [];
    await open(tester);
    expect(
      find.text('No items are currently available for disposal.'),
      findsOneWidget,
    );
    expect(find.byType(Chip), findsNothing);
    await close(tester);
  });
  testWidgets('read failures clear stale items and a retry recovers', (
    tester,
  ) async {
    await open(tester);
    store.acceptedItemError = StateError('Unavailable');
    await tester.tap(find.byTooltip('Refresh accepted items'));
    await tester.pumpAndSettle();
    expect(
      find.text('Accepted items could not be loaded. Please try again.'),
      findsOneWidget,
    );
    expect(find.byType(Chip), findsNothing);
    store.acceptedItemError = null;
    store.acceptedItemTypes = ['usb_cable'];
    await tester.tap(find.byTooltip('Refresh accepted items'));
    await tester.pumpAndSettle();
    expect(find.text('USB cables'), findsOneWidget);
    await close(tester);
  });
  testWidgets('a timed-out read cannot overwrite a later successful retry', (
    tester,
  ) async {
    final pending = Completer<List<String>>();
    store.acceptedItemLoading = pending;
    await open(tester, pending: true);
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(
      find.text('Accepted items could not be loaded. Please try again.'),
      findsOneWidget,
    );
    store.acceptedItemLoading = null;
    store.acceptedItemTypes = ['phone_charger'];
    await tester.tap(find.byTooltip('Refresh accepted items'));
    await tester.pumpAndSettle();
    pending.complete(['usb_cable']);
    await tester.pumpAndSettle();
    expect(find.text('Phone chargers'), findsOneWidget);
    expect(find.text('USB cables'), findsNothing);
    await close(tester);
  });
  testWidgets(
    'changing accounts closes the popup and ignores an old response',
    (tester) async {
      final pending = Completer<List<String>>();
      store.acceptedItemLoading = pending;
      await open(tester, pending: true);
      store.signOut();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      pending.complete(['usb_cable']);
      await tester.pumpAndSettle();
      expect(find.byType(Chip), findsNothing);
      expect(tester.takeException(), isNull);
      await close(tester);
    },
  );
  testWidgets(
    'guidance fits narrow light and dark screens with enlarged text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final theme in [AppTheme.light, AppTheme.dark]) {
        await open(tester, theme: theme, scale: 1.4);
        expect(find.text('Phone chargers'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await close(tester);
      }
    },
  );
}
