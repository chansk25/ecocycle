import 'dart:async';

import 'package:ecocycle/src/screens/collector/collector_shell.dart';
import 'package:ecocycle/src/services/bin_clearance_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_collection_test.dart' show FakeCollectionStore, jobWithStatus;
import 'support/notification_fixtures.dart';

class CollectorClearanceFixture extends Fake implements ClearanceStore {
  List<String> states = [];
  bool offline = false;
  bool startAnytime = false;
  final actions = <String>[];
  @override
  Future<void> advance(
    BinClearance task,
    String action, {
    String? photo,
  }) async {
    actions.add(action);
    final index = int.parse(task.id.split('-').last);
    states[index] = action == 'start' ? 'en_route' : 'arrived';
  }

  Completer<List<BinClearance>>? delayed;
  @override
  Future<List<BinClearance>> list(String? bin) async {
    final waiting = delayed;
    if (waiting != null) {
      delayed = null;
      return waiting.future;
    }
    if (offline) throw StateError('Offline');
    return [
      for (final (i, status) in states.indexed)
        BinClearance({
          'task_id': 'task-$i',
          'bin_code': 'SB-0${i + 1}',
          'status': status,
          'revision': 1,
          'clearance_anytime': startAnytime,
          'address': 'Segamat, Johor',
          'location_name': 'Bin ${i + 1}',
          'fill_level': 94,
        }),
    ];
  }
}

void main() {
  testWidgets('ongoing work comes first across home and bin stops', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 1600);
    addTearDown(t.view.reset);
    for (final (home, bin, homeFirst) in [
      ('en_route', 'assigned', true),
      ('assigned', 'en_route', false),
      ('assigned', 'awaiting_reading', true),
    ]) {
      final job = jobWithStatus(home);
      final notifications = NotificationFixture();
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CollectorShell(
            collectionStore: FakeCollectionStore(job),
            clearanceStore: CollectorClearanceFixture()..states = [bin],
            notificationStore: notifications,
          ),
        ),
      );
      await t.pumpAndSettle();
      final homeTop = t.getTopLeft(find.text(job.deviceName)).dy;
      final binTop = t.getTopLeft(find.text('Smart Bin clearances')).dy;
      expect(homeTop < binTop, homeFirst, reason: '$home pickup and $bin bin');
      await t.pumpWidget(const SizedBox());
      await t.runAsync(notifications.close);
    }
  });
  for (final dark in [false, true]) {
    testWidgets(
      'clearance dot follows unfinished work in ${dark ? 'dark' : 'light'} mode',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(360, 800);
        addTearDown(t.view.reset);
        final clearances = CollectorClearanceFixture()
          ..states = ['assigned', 'en_route'];
        final notifications = NotificationFixture();
        final dot = find.byKey(const Key('pending-clearance-dot'));
        await t.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.dark : AppTheme.light,
            home: CollectorShell(
              collectionStore: FakeCollectionStore(jobWithStatus('completed')),
              notificationStore: notifications,
              clearanceStore: clearances,
            ),
          ),
        );
        await t.pumpAndSettle();
        final title = t.getRect(find.text('My tasks'));
        final refresh = t.getRect(find.byTooltip('Refresh').first);
        expect(refresh.left, greaterThan(title.right));
        expect(
          refresh.bottom,
          lessThan(
            t.getTopLeft(find.text('Home pickups and Smart Bin clearances')).dy,
          ),
        );
        expect(dot, findsOneWidget);
        expect(find.text('2 unfinished'), findsOneWidget);
        expect(find.text('Bin 2'), findsOneWidget);
        expect(find.text('Mark arrival'), findsOneWidget);

        Future<void> openAndReturn() async {
          await t.tap(find.text('Smart Bin clearances'));
          await t.pumpAndSettle();
          expect(find.text('My bin stops'), findsOneWidget);
          await t.pageBack();
          await t.pumpAndSettle();
        }

        await openAndReturn();
        expect(dot, findsOneWidget);
        clearances.states = ['completed', 'arrived'];
        await openAndReturn();
        expect(dot, findsOneWidget);
        clearances.states = ['completed', 'awaiting_reading'];
        await t.tap(find.byTooltip('Refresh').first);
        await t.pumpAndSettle();
        expect(dot, findsOneWidget);
        clearances.offline = true;
        await t.tap(find.byTooltip('Refresh').first);
        await t.pumpAndSettle();
        expect(dot, findsOneWidget);
        clearances.offline = false;
        final stale = Completer<List<BinClearance>>();
        clearances.delayed = stale;
        await t.tap(find.byTooltip('Refresh').first);
        await t.pump();
        clearances.states = ['completed', 'cancelled'];
        await openAndReturn();
        expect(dot, findsNothing);
        stale.complete([
          BinClearance({'status': 'assigned'}),
        ]);
        await t.pump();
        expect(dot, findsNothing);
        clearances.states = ['assigned'];
        await t.pump(const Duration(seconds: 31));
        await t.pumpAndSettle();
        expect(dot, findsOneWidget);
        // A released or reassigned job is absent from the collector-scoped RPC.
        clearances.states = [];
        await t.tap(find.text('View route'));
        await t.pumpAndSettle();
        expect(dot, findsNothing);
        clearances.startAnytime = true;
        clearances.states = ['assigned'];
        await t.tap(find.byTooltip('Refresh').first);
        await t.pumpAndSettle();
        await t.tap(find.widgetWithText(FilledButton, 'Start clearance'));
        await t.pumpAndSettle();
        expect(clearances.actions, ['start']);
        expect(find.text('On the way'), findsOneWidget);
        await t.pageBack();
        await t.pumpAndSettle();
        expect(find.text('Mark arrival'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.runAsync(notifications.close);
      },
    );
  }
}
