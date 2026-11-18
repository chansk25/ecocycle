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
          'address': 'Segamat, Johor',
          'location_name': 'Bin ${i + 1}',
          'fill_level': 94,
        }),
    ];
  }
}

void main() {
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
        final title = t.getRect(find.text('Assigned pickups'));
        final refresh = t.getRect(find.byTooltip('Refresh').first);
        expect(refresh.left, greaterThan(title.right));
        expect(
          refresh.bottom,
          lessThan(
            t
                .getTopLeft(
                  find.text('Soonest first, with collection progress'),
                )
                .dy,
          ),
        );
        expect(dot, findsOneWidget);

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
        await t.tap(find.text('Route'));
        await t.pumpAndSettle();
        expect(dot, findsNothing);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.runAsync(notifications.close);
      },
    );
  }
}
