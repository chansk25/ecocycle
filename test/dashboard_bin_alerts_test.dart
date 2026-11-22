import 'dart:async';

import 'package:ecocycle/src/screens/admin/dashboard_bin_alerts_card.dart';
import 'package:ecocycle/src/services/bin_clearance_store.dart';
import 'package:ecocycle/src/services/dashboard_bin_alerts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

DashboardBinAlert alertFixture(
  String code,
  String name,
  String reason, {
  String connection = 'connected',
  double fill = 80,
  int revision = 4,
}) => DashboardBinAlert.fromMap({
  'bin_code': code,
  'location_name': name,
  'address': 'Jalan Satu, Segamat',
  'fill_level': fill,
  'last_updated': '2026-11-18T08:00:00Z',
  'last_contact_at': connection == 'never' ? null : '2026-11-18T08:00:00Z',
  'reason': reason,
  'connection': connection,
  if (reason == 'dispatch') ...{
    'task_id': 'task-A',
    'clearance_status': 'queued',
    'revision': revision,
  },
});

class AlertShiftStore extends Fake implements ClearanceStore {
  String? assigned;
  int writes = 0;
  int anytimeReads = 0, datedReads = 0;
  @override
  Future<List<BinClearance>> list(String? bin) async => [
    BinClearance({
      'task_id': 'task-A',
      'revision': 4,
      'status': 'queued',
      'location_name': 'Campus',
      'bin_code': bin,
      'clearance_anytime': bin == 'SB-ABC-003',
    }),
  ];
  @override
  Future<List<ClearanceRow>> anytimeOptions(String id) async {
    anytimeReads++;
    return [
      {
        'schedule_id': 'shift-A',
        'time_slot': '14:00–16:00',
        'collector_name': 'Aina',
        'work_date': '2026-11-23',
        'area_name': 'Segamat',
      },
    ];
  }

  @override
  Future<List<ClearanceRow>> options(String id, DateTime date) async {
    datedReads++;
    expect(id, 'task-A');
    return [
      {
        'schedule_id': 'shift-A',
        'time_slot': '14:00–16:00',
        'collector_name': 'Aina',
        'area_name': 'Segamat',
      },
    ];
  }

  @override
  Future<void> assign(BinClearance task, String? schedule) async {
    expect(task.id, 'task-A');
    expect(task.revision, 4);
    assigned = schedule;
    writes++;
  }
}

void main() {
  testWidgets(
    'dashboard demo assignment uses the current anytime policy and picks a collector without a date',
    (t) async {
      final store = AlertShiftStore();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DashboardBinAlertsCard(
                revision: 0,
                clearances: store,
                load: () async => [
                  alertFixture('SB-ABC-003', 'Campus', 'dispatch'),
                ],
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Assign collector'));
      await t.pumpAndSettle();
      expect(store.anytimeReads, 1);
      expect(store.datedReads, 0);
      expect(find.byIcon(Icons.calendar_today), findsNothing);
      expect(find.text('SB-ABC-003 · Anytime demo clearance'), findsOneWidget);
      await t.tap(find.text('Aina'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Confirm assignment'));
      await t.tap(find.text('Confirm assignment'));
      await t.pumpAndSettle();
      expect(store.assigned, 'shift-A');
      expect(store.writes, 1);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'foreground polling removes a recovered connection and cancelling shift selection preserves the queue',
    (t) async {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final store = AlertShiftStore();
      var disconnected = true;
      Future<List<DashboardBinAlert>> load() async => [
        alertFixture('BIN-A', 'Waiting for pickup', 'dispatch'),
        if (disconnected)
          alertFixture(
            'BIN-B',
            'Disconnected bin',
            'offline',
            connection: 'lost',
          ),
      ];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DashboardBinAlertsCard(
                revision: 0,
                load: load,
                clearances: store,
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('2 to review'), findsOneWidget);
      disconnected = false;
      await t.pump(const Duration(seconds: 30));
      await t.pumpAndSettle();
      expect(find.text('1 to review'), findsOneWidget);
      expect(find.text('Disconnected bin'), findsNothing);
      await t.tap(find.text('Assign collector'));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(store.writes, 0);
      expect(find.text('Needs dispatch'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'preview shows three distinct operational bins, with setup in its own list; direct dispatch refreshes both lists',
    (t) async {
      t.view.physicalSize = const Size(540, 1250);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final store = AlertShiftStore();
      Future<List<DashboardBinAlert>> load() async => [
        alertFixture(
          'BKT-01',
          'Bukit Siput',
          store.assigned == null ? 'dispatch' : 'offline',
          connection: 'lost',
          fill: 95,
        ),
        alertFixture('SEG-02', 'Taman Segamat', 'offline', connection: 'lost'),
        alertFixture('SEG-03', 'Kampung Ali', 'almost_full'),
        alertFixture('SEG-04', 'Campus', 'almost_full'),
        alertFixture(
          'SEG-05',
          'New location',
          'setup',
          connection: 'never',
          fill: 0,
        ),
      ];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DashboardBinAlertsCard(
                revision: 0,
                load: load,
                clearances: store,
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label).first;
        await t.ensureVisible(f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      expect(find.text('4 to review'), findsOneWidget);
      expect(find.text('Bukit Siput'), findsOneWidget);
      expect(find.text('Campus'), findsNothing);
      await tap('1 bin awaiting setup');
      await tap('View bin');
      expect(find.text('No contact recorded'), findsOneWidget);
      expect(find.text('Jalan Satu, Segamat'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap('View all alerts');
      expect(find.text('Campus'), findsOneWidget);
      await tap('Assign collector');
      await tap('14:00–16:00  ·  Aina');
      await tap('Confirm assignment');
      expect(store.assigned, 'shift-A');
      expect(store.writes, 1);
      expect(find.text('Collector assigned to Bukit Siput.'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Assign collector'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Bukit Siput'), findsOneWidget);
      expect(find.text('Needs dispatch'), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'failed load, retry, empty state and newer dashboard refresh take precedence',
    (t) async {
      var calls = 0;
      final stale = Completer<List<DashboardBinAlert>>();
      Future<List<DashboardBinAlert>> load() async {
        calls++;
        if (calls == 1) throw StateError('network');
        if (calls == 3) return stale.future;
        return [];
      }

      Future<void> mount(int rev) async {
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DashboardBinAlertsCard(revision: rev, load: load),
            ),
          ),
        );
        await t.pump();
      }

      await mount(0);
      expect(find.text('Unable to load Smart Bin alerts.'), findsOneWidget);
      expect(find.text('No bins need attention.'), findsNothing);
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(find.text('No bins need attention.'), findsOneWidget);
      await mount(1);
      await mount(2);
      stale.complete([alertFixture('stale', 'Old alert', 'offline')]);
      await t.pumpAndSettle();
      expect(find.text('Old alert'), findsNothing);
      expect(calls, 4);
      await t.pumpWidget(const SizedBox());
    },
  );
}
