import 'package:ecocycle/src/models/collector_schedule.dart';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/screens/admin/collection_planning_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/planning_fixture.dart';
import 'support/schedule_fixture.dart';
import 'home_collection_test.dart' show FakeCollectionStore, jobWithStatus;
import 'package:ecocycle/src/screens/admin/home_collection_admin_page.dart';

class RecommendedStore extends FakeCollectionStore {
  RecommendedStore() : super(jobWithStatus('confirmed'));
  @override
  Future<List<CollectorAssignmentOption>> loadAssignmentOptions(
    String bookingId,
  ) async => [
    CollectorAssignmentOption(
      collector: collector,
      eligible: true,
      recommended: true,
      dayTasks: 1,
      areaName: 'Segamat',
      previousStopKm: 2.4,
    ),
  ];
}

Future<void> mountPlanner(
  WidgetTester tester,
  MemoryPlanningStore store, {
  String mode = 'batch',
  bool dark = false,
  double width = 1100,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 1000);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark : AppTheme.light,
      home: CollectionPlanningPage(
        collectors: MemoryScheduleStore().people
            .map(CollectorAccount.fromMap)
            .toList(),
        store: store,
        initialCollectorId: scheduleCollectorId,
        initialDate: kualaLumpurToday().add(const Duration(days: 1)),
        initialMode: mode,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> showText(WidgetTester tester, String text) async {
  final scrollable = find.byType(Scrollable).first;
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(
    find.text(text),
    250,
    scrollable: scrollable,
    maxScrolls: 100,
  );
  await tester.ensureVisible(find.text(text).last);
  await tester.pumpAndSettle();
}

Future<void> tapText(WidgetTester tester, String text) async {
  await showText(tester, text);
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Dispatch shows recommendation, workload and previous-stop distance',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: HomeCollectionAdminPage(store: RecommendedStore()),
          ),
        ),
      );
      await t.pumpAndSettle();
      await tapText(t, 'Assign collector');
      expect(find.text('Collector B · Recommended'), findsOneWidget);
      expect(find.textContaining('1 pickup on this date'), findsOneWidget);
      expect(find.textContaining('2.4 km from previous stop'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('publication requires preview and changing choices clears it', (
    t,
  ) async {
    final store = MemoryPlanningStore();
    await mountPlanner(t, store);
    expect(find.text('Publish reviewed schedule'), findsNothing);
    await tapText(t, 'Preview changes');
    expect(store.calls, ['preview']);
    await tapText(t, 'Off');
    expect(find.text('Publish reviewed schedule'), findsNothing);
    await tapText(t, 'Preview changes');
    await tapText(t, 'Publish reviewed schedule');
    expect(store.calls.last, 'publish:preview-fixture');
    expect(store.requests.last['slots'], isEmpty);
    expect(store.requests.last['fill_only'], false);
    expect(t.takeException(), isNull);
  });
  testWidgets('server conflicts disable publish with an explanation', (
    t,
  ) async {
    final store = MemoryPlanningStore()..conflict = true;
    await mountPlanner(t, store, dark: true, width: 390);
    await tapText(t, 'Preview changes');
    await showText(t, 'Publish reviewed schedule');
    expect(find.textContaining('Reassign the existing pickup'), findsOneWidget);
    expect(
      t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Publish reviewed schedule'),
          )
          .onPressed,
      isNull,
    );
    expect(t.takeException(), isNull);
  });
  testWidgets('template changes must be saved before publication', (t) async {
    final store = MemoryPlanningStore();
    await mountPlanner(t, store, mode: 'template');
    await tapText(t, 'Mon–Fri · Full day');
    await showText(t, 'Preview publication');
    expect(
      t
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Preview publication'),
          )
          .onPressed,
      isNull,
    );
    await tapText(t, 'Save weekly template');
    expect(store.calls, contains('template'));
    expect(store.calls.where((s) => s.startsWith('publish')), isEmpty);
    expect(t.takeException(), isNull);
  });
  testWidgets('stale publication reports an error without success', (t) async {
    final store = MemoryPlanningStore()
      ..publishError = 'The schedule changed. Preview again before publishing.';
    await mountPlanner(t, store);
    await tapText(t, 'Preview changes');
    await tapText(t, 'Publish reviewed schedule');
    expect(find.textContaining('The schedule changed'), findsOneWidget);
    expect(store.calls.where((s) => s.startsWith('publish')), isEmpty);
  });
  testWidgets(
    'area editor validates coordinates and radius in narrow dark mode',
    (t) async {
      final store = MemoryPlanningStore();
      await mountPlanner(t, store, dark: true, width: 390);
      await tapText(t, 'Service areas');
      await tapText(t, 'Add service area');
      await tapText(t, 'Save area');
      expect(find.text('Enter an area name'), findsOneWidget);
      expect(store.calls, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
