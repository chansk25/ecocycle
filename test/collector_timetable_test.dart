import 'package:ecocycle/src/models/collector_schedule.dart';
import 'support/planning_fixture.dart';
import 'package:ecocycle/src/screens/shared/collector_timetable_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/schedule_fixture.dart';

Future<void> showSchedule(
  WidgetTester tester,
  MemoryScheduleStore store, {
  bool admin = true,
  DateTime? date,
  String? collector,
  VoidCallback? open,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = admin
      ? const Size(1360, 1000)
      : const Size(390, 844);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: CollectorTimetablePage(
          admin: admin,
          store: store,
          planningStore: MemoryPlanningStore(),
          initialDate: date ?? scheduleDay,
          initialCollectorId: collector,
          onOpenTasks: open,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('a working slot ends at its Malaysia end time', () {
    final date = DateTime(2026, 11, 25);
    expect(
      shiftHasEnded(date, '09:00-11:00', DateTime.utc(2026, 11, 25, 2, 59)),
      isFalse,
    );
    expect(
      shiftHasEnded(date, '09:00-11:00', DateTime.utc(2026, 11, 25, 3)),
      isTrue,
    );
  });

  testWidgets(
    'inactive staff are not shown as assignable and stale filters clear',
    (tester) async {
      final store = MemoryScheduleStore();
      store.people.first['account_status'] = 'inactive';
      await showSchedule(tester, store, collector: scheduleCollectorId);
      expect(find.text('Account inactive'), findsWidgets);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'Edit schedule'),
            )
            .onPressed,
        isNull,
      );
      store.people.removeAt(0);
      await tester.tap(find.byTooltip('Refresh timetable'));
      await tester.pumpAndSettle();
      expect(find.text('All collectors'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('admin opens reviewed daily planner and copy-week mode', (
    tester,
  ) async {
    final store = MemoryScheduleStore();
    await showSchedule(tester, store, collector: scheduleCollectorId);
    await tester.tap(find.text('Edit schedule').first);
    await tester.pumpAndSettle();
    expect(find.text('Preview changes'), findsOneWidget);
    expect(store.calls.where((c) => c.startsWith('save:')), isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy previous week'));
    await tester.pumpAndSettle();
    expect(find.text('Preview changes'), findsOneWidget);
    expect(store.calls.where((c) => c.startsWith('copy:')), isEmpty);
  });
  testWidgets('collector sees own schedule read only and can open a task', (
    tester,
  ) async {
    final store = MemoryScheduleStore()..onlySelf = true;
    var opened = false;
    await showSchedule(tester, store, admin: false, open: () => opened = true);
    expect(find.text('Edit schedule'), findsNothing);
    expect(find.text('Copy previous week'), findsNothing);
    await tester.tap(find.text('Day'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('BK-A18E2401'));
    await tester.tap(find.text('BK-A18E2401'));
    await tester.pumpAndSettle();
    expect(find.text('18 Jalan Maju, Batu Pahat'), findsOneWidget);
    await tester.tap(find.text('Open my tasks'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'phone week opens the selected date and shows the correct work area',
    (tester) async {
      final store = MemoryScheduleStore()..onlySelf = true;
      for (final row in store.rows) {
        row['area_name'] = 'Segamat town & surroundings';
        if (row['work_date'] == '2026-11-04' &&
            row['time_slot'] == '11:00-13:00') {
          row['area_name'] = 'Labis';
          row['bin_code'] = 'SB-ABC-003';
        }
      }
      await showSchedule(tester, store, admin: false);
      expect(find.text('Tue, 3 Nov 2026'), findsOneWidget);
      expect(find.text('Segamat town & surroundings'), findsOneWidget);
      final reads = store.calls.length;
      await tester.tap(find.text('Wed'));
      await tester.pumpAndSettle();
      expect(find.text('Wed, 4 Nov 2026'), findsOneWidget);
      expect(find.text('BK-A18E2401'), findsNothing);
      expect(find.text('Labis'), findsOneWidget);
      expect(find.text('Bin clearance · SB-ABC-003'), findsOneWidget);
      expect(store.calls.length, reads);
      await tester.tap(find.text('Day'));
      await tester.pumpAndSettle();
      expect(find.text('Wed, 4 Nov 2026'), findsOneWidget);
      expect(store.calls.last, 'load:2026-11-04:2026-11-04');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('date navigation stops at 30 days and picker remains valid', (
    tester,
  ) async {
    await showSchedule(
      tester,
      MemoryScheduleStore(),
      date: scheduleToday.add(const Duration(days: 30)),
    );
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (w) => w is IconButton && w.tooltip == 'Next',
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('2026-12-02'));
    await tester.pumpAndSettle();
    expect(find.byType(DatePickerDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
