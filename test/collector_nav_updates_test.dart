import 'dart:async';

import 'package:ecocycle/src/app_routes.dart';
import 'package:ecocycle/src/models/collector_schedule.dart';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/collector/collector_shell.dart';
import 'package:ecocycle/src/screens/auth/login_screen.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/bin_clearance_store.dart';
import 'package:ecocycle/src/services/collector_nav_updates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home_collection_test.dart' show FakeCollectionStore, jobWithStatus;
import 'support/fake_auth_service.dart';
import 'support/notification_fixtures.dart';
import 'support/schedule_fixture.dart';

class LiveJobs extends FakeCollectionStore {
  LiveJobs() : super(jobWithStatus('assigned'));
  final changes = StreamController<List<CollectionJob>>.broadcast();
  List<CollectionJob> current = [];
  @override
  Stream<List<CollectionJob>> watchJobs() async* {
    yield current;
    yield* changes.stream;
  }

  void publish(List<CollectionJob> rows) {
    current = rows;
    changes.add(rows);
  }
}

class _SlowSignOut extends FakeAuthService {
  _SlowSignOut(this.notices);
  final NotificationFixture notices;
  final revocation = Completer<void>();

  @override
  Future<void> signOut() async {
    await super.signOut();
    notices.change(null, []);
    await revocation.future;
  }
}

class _SessionJobs extends FakeCollectionStore {
  _SessionJobs(this.notices) : super(jobWithStatus('assigned'));
  final NotificationFixture notices;
  int signedOutReads = 0;

  @override
  Stream<List<CollectionJob>> watchJobs() {
    if (notices.notificationUserId == null) {
      signedOutReads++;
      throw StateError('Task subscription after logout');
    }
    return super.watchJobs();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'collector logout clears the task workspace before revocation finishes',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final notices = NotificationFixture();
      final auth = _SlowSignOut(notices);
      final jobs = _SessionJobs(notices);
      final navigator = GlobalKey<NavigatorState>();
      await t.pumpWidget(
        AuthScope(
          service: auth,
          child: MaterialApp(
            navigatorKey: navigator,
            initialRoute: AppRoutes.collector,
            routes: {
              AppRoutes.login: (_) => const LoginScreen(),
              AppRoutes.collector: (_) => CollectorShell(
                collectionStore: jobs,
                notificationStore: notices,
                scheduleStore: MemoryScheduleStore()..onlySelf = true,
              ),
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Me'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Log out'));
      await t.pumpAndSettle();
      await t.tap(find.text('Log out'));
      await t.pumpAndSettle();
      await t.tap(find.text('Confirm logout'));
      await t.pumpAndSettle();
      expect(auth.signOutCount, 1);
      expect(jobs.signedOutReads, 0);
      expect(find.text('Tasks'), findsNothing);
      expect(t.takeException(), isNull);

      auth.revocation.complete();
      await t.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(navigator.currentState!.canPop(), isFalse);
      expect(find.byType(CollectorShell, skipOffstage: false), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.runAsync(notices.close);
    },
  );

  test(
    'removed future shifts and revised bin tasks can be acknowledged independently',
    () async {
      final today = scheduleDate(kualaLumpurToday());
      CollectorTimetable table(bool working) => CollectorTimetable.fromMap({
        'today': today,
        'collectors': [],
        'entries': [
          if (working)
            {
              'work_date': today,
              'time_slot': '09:00-11:00',
              'schedule_status': 'working',
              'schedule_id': 's',
              'collector_id': 'c',
            },
        ],
      });
      BinClearance bin(int revision) => BinClearance({
        'task_id': 'b',
        'revision': revision,
        'status': 'assigned',
      });
      final dots = CollectorNavUpdates();
      await dots.bind('first');
      dots.visit(3);
      dots.timetable(table(true));
      dots.timetable(table(false));
      dots.clearances([bin(1)]);
      expect(dots.value, {0, 1});
      dots.visit(0);
      dots.visit(3);
      dots.clearances([bin(1)]);
      expect(dots.value, {1});
      dots.clearances([bin(2)]);
      expect(dots.value, {0, 1});
      dots.visit(1);
      dots.visit(3);
      expect(dots.value, {0});
      dots.dispose();
      final reopened = CollectorNavUpdates();
      await reopened.bind('first');
      reopened.visit(3);
      reopened.timetable(table(false));
      reopened.clearances([bin(2)]);
      expect(reopened.value, {0});
      await reopened.bind('second');
      reopened.clearances([bin(1)]);
      expect(reopened.value, {0});
      reopened.dispose();
    },
  );

  testWidgets(
    'mobile collector tabs acknowledge only the opened feed and show later work',
    (t) async {
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final jobs = LiveJobs();
      final notices = NotificationFixture();
      Finder dot(String tab) => find.byKey(ValueKey('nav-dot-$tab'));
      await t.pumpWidget(
        MaterialApp(
          home: CollectorShell(
            collectionStore: jobs,
            notificationStore: notices,
            scheduleStore: MemoryScheduleStore()..onlySelf = true,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Me'));
      await t.pumpAndSettle();
      jobs.publish([jobWithStatus('assigned'), jobWithStatus('completed')]);
      notices.rows = [
        AppNotification(
          id: 'shift',
          category: 'collection',
          eventKey: 'collector_schedule',
          title: 'Shift changed',
          body: '',
          createdAt: DateTime.now(),
        ),
      ];
      notices.streams.last.add(notices.rows);
      await t.pumpAndSettle();
      expect(dot('Tasks'), findsOneWidget);
      expect(dot('History'), findsOneWidget);
      expect(dot('Schedule'), findsOneWidget);
      await t.tap(find.text('Schedule'));
      await t.pumpAndSettle();
      expect(dot('Schedule'), findsNothing);
      expect(dot('Tasks'), findsOneWidget);
      await t.tap(find.text('Tasks'));
      await t.pumpAndSettle();
      expect(dot('Tasks'), findsNothing);
      expect(dot('History'), findsOneWidget);
      await t.tap(find.text('History'));
      await t.pumpAndSettle();
      expect(dot('Tasks'), findsNothing);
      expect(dot('History'), findsNothing);
      jobs.publish([jobWithStatus('en_route'), jobWithStatus('completed')]);
      await t.pumpAndSettle();
      expect(dot('Tasks'), findsOneWidget);
      expect(notices.read, isEmpty);
      await t.pumpWidget(const SizedBox());
      await jobs.changes.close();
      await t.runAsync(notices.close);
    },
  );
}
