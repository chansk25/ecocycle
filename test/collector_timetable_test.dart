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
  testWidgets('admin edits slots and reloads resulting state', (tester) async {
    final store = MemoryScheduleStore();
    await showSchedule(tester, store);
    expect(find.text('09:00-11:00: 1/2 booked'), findsOneWidget);
    await tester.tap(find.text('Edit schedule').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, '14:00-16:00'));
    await tester.tap(find.text('Save schedule'));
    await tester.pumpAndSettle();
    expect(store.calls.where((c) => c.startsWith('save:')), hasLength(1));
    expect(find.text('Off duty'), findsNothing);
    expect(find.text('Schedule saved. Collector notified.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('server conflict stays in editor without false success', (
    tester,
  ) async {
    final store = MemoryScheduleStore()
      ..saveError =
          'Reassign the existing pickup before setting this slot off duty.';
    await showSchedule(tester, store);
    await tester.tap(find.text('Edit schedule').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, '09:00-11:00'));
    await tester.tap(find.text('Save schedule'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Reassign the existing pickup'), findsOneWidget);
    expect(find.text('Edit collector schedule'), findsOneWidget);
    expect(find.text('Schedule saved. Collector notified.'), findsNothing);
  });
  testWidgets('copy week requires confirmation and a single collector', (
    tester,
  ) async {
    final store = MemoryScheduleStore();
    await showSchedule(tester, store, collector: scheduleCollectorId);
    await tester.tap(find.text('Copy previous week'));
    await tester.pumpAndSettle();
    expect(store.calls.where((c) => c.startsWith('copy:')), isEmpty);
    await tester.tap(find.text('Copy week'));
    await tester.pumpAndSettle();
    expect(store.calls, contains('copy:$scheduleCollectorId:2026-11-02'));
    expect(find.text('7 days updated.'), findsOneWidget);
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
