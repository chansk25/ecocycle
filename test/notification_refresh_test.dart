import 'dart:async';

import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/services/notification_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Store implements NotificationStore {
  final watches = <StreamController<List<AppNotification>>>[];
  int cancelled = 0;

  @override
  Stream<List<AppNotification>> watch() {
    final controller = StreamController<List<AppNotification>>(
      onCancel: () {
        cancelled++;
      },
    );
    watches.add(controller);
    return controller.stream;
  }

  @override
  Future<void> markRead(List<String> ids) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppNotification _notice(String id, {String category = 'collection'}) =>
    AppNotification(
      id: id,
      category: category,
      eventKey: 'booking_received',
      title: id,
      body: 'A pickup update',
      createdAt: DateTime(2026, 11, 2),
    );

Future<_Store> _start(WidgetTester tester) async {
  final store = _Store();
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: NotificationCenterPage(store: store),
    ),
  );
  await tester.pump();
  addTearDown(() async {
    for (final controller in store.watches) {
      await controller.close();
    }
  });
  return store;
}

void main() {
  testWidgets(
    'Long notification lists are lazy and pull refresh keeps the header fixed',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _start(tester);
      final rows = List.generate(400, (i) => _notice('notice-$i'));
      store.watches.single.add(rows);
      await tester.pumpAndSettle();
      final titlePosition = tester.getTopLeft(find.text('Notification Center'));
      final builtTitles = tester
          .widgetList<Text>(find.byType(Text))
          .where((t) => t.data?.startsWith('notice-') == true)
          .length;
      expect(builtTitles, lessThan(20));
      final list = find.byKey(const PageStorageKey('notification-list'));
      await tester.drag(list, const Offset(0, 360));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(
        tester.getTopLeft(find.text('Notification Center')),
        titlePosition,
      );
      expect(store.watches, hasLength(2));
      store.watches.last.add(rows);
      await tester.pumpAndSettle();
      final scrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.pixels, 0);
      await tester.fling(list, const Offset(0, -900), 1200);
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      final offset = position.pixels;
      await tester.tap(find.byTooltip('Refresh notifications'));
      await tester.pump();
      store.watches.last.add(rows);
      await tester.pumpAndSettle();
      expect(position.pixels, offset);
      expect(
        tester.getTopLeft(find.text('Notification Center')),
        titlePosition,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Refresh waits for fresh data, preserves filter/read state, then stays live',
    (tester) async {
      final store = await _start(tester);
      expect(find.byKey(const Key('notifications-loading')), findsOneWidget);
      expect(find.text('All read'), findsNothing);
      store.watches.single.add([
        _notice('old'),
        _notice('market', category: 'market'),
      ]);
      await tester.pumpAndSettle();
      await tester.tap(find.text('old'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Collection'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notifications-loading')), findsNothing);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Refresh notifications',
              ),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is IconButton && w.tooltip == 'Refresh notifications',
        ),
      );
      await tester.pump();
      expect(store.cancelled, 1);
      await tester.pump();
      expect(store.watches, hasLength(2));
      expect(find.text('old'), findsOneWidget);
      expect(find.byKey(const Key('notifications-loading')), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == 'Refresh notifications',
              ),
            )
            .onPressed,
        isNull,
      );
      store.watches.last.add([
        _notice('new'),
        _notice('old'),
        _notice('market', category: 'market'),
      ]);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notifications-loading')), findsNothing);
      expect(find.text('new'), findsOneWidget);
      expect(find.text('market'), findsNothing);
      // old stays read even if the refresh snapshot races the mark-read RPC.
      expect(find.text('2 new'), findsOneWidget);
      store.watches.last.add([_notice('realtime')]);
      await tester.pumpAndSettle();
      expect(find.text('realtime'), findsOneWidget);
      expect(find.text('new'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(store.cancelled, 2);
    },
  );

  testWidgets(
    'Pull refresh works on an empty list and retries stream failure',
    (tester) async {
      final store = await _start(tester);
      store.watches.single.add([]);
      await tester.pumpAndSettle();
      expect(find.text('No notifications yet'), findsOneWidget);
      await tester.fling(
        find.byType(ListView).first,
        const Offset(0, 350),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(store.watches, hasLength(2));
      store.watches.last.addError(
        const NotificationException('Connection lost'),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Notifications unavailable'),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Notifications unavailable'), findsOneWidget);
      expect(find.text('All read'), findsNothing);
      await tester.ensureVisible(find.text('Retry'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(store.watches, hasLength(3));
      store.watches.last.add([_notice('recovered')]);
      await tester.pumpAndSettle();
      expect(find.text('recovered'), findsOneWidget);
      expect(find.text('Notifications unavailable'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Leaving during refresh cancels the subscription cleanly', (
    tester,
  ) async {
    final store = await _start(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(store.cancelled, 1);
    expect(tester.takeException(), isNull);
  });
}
