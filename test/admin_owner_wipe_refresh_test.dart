import 'dart:async';

import 'package:ecocycle/src/models/admin_data.dart';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/screens/admin/admin_shell.dart';
import 'package:ecocycle/src/screens/admin/admin_users_page.dart';
import 'package:ecocycle/src/screens/admin/home_collection_admin_page.dart';
import 'package:ecocycle/src/services/collection_jobs_controller.dart';
import 'package:ecocycle/src/services/home_collection_store.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'admin_operations_test.dart' as admin;
import 'home_collection_test.dart' as hc;

class _DelayedStore extends hc.FakeCollectionStore {
  _DelayedStore() : super(hc.jobWithStatus('pending'));
  final updates = StreamController<List<CollectionJob>>.broadcast();
  Completer<List<CollectionJob>>? response;
  Completer<void>? decision;
  int watches = 0;
  int loads = 0;

  @override
  Stream<List<CollectionJob>> watchJobs() {
    watches++;
    return updates.stream;
  }

  @override
  Future<List<CollectionJob>> loadJobs() {
    loads++;
    return response?.future ?? Future.value([job, ...otherJobs]);
  }

  @override
  Future<void> decideBooking(String bookingId, String action) async {
    calls.add('decide:$action');
    await decision?.future;
    job = hc.jobWithStatus('confirmed');
  }
}

AdminUser _owner() => AdminUser.fromMap({
  'id': 'owner',
  'display_name': 'Protected owner',
  'role': 'admin',
  'status': 'active',
  'created_at': '2026-10-01T00:00:00Z',
  'admin': {
    'admin_id': 'staff-owner',
    'user_id': 'owner',
    'admin_role': 'owner',
    'permission_level': 'owner',
    'status': 'active',
  },
});

void main() {
  test('owner is based on stored admin authority, never email', () {
    final emailOnly = AdminUser.fromMap({
      'id': 'untrusted',
      'display_name': 'Email match',
      'email': 'ecocycle081@gmail.com',
      'role': 'admin',
      'created_at': '2026-10-01T00:00:00Z',
    });
    expect(emailOnly.isOwner, isFalse);
    expect(_owner().isOwner, isTrue);
    expect(_owner().canBeManagedBy(actorId: 'admin-1', owner: true), isFalse);
    expect(emailOnly.canBeManagedBy(actorId: 'admin-1', owner: false), isFalse);
    expect(emailOnly.canBeManagedBy(actorId: 'admin-1', owner: true), isTrue);
    expect(
      emailOnly.canBeManagedBy(actorId: 'untrusted', owner: true),
      isFalse,
    );
  });

  testWidgets('normal admin cannot manage admins or promote to admin', (
    tester,
  ) async {
    final store = admin.FakeAdminStore()
      ..users.addAll([
        admin.account('admin-2', 'Other Admin', 'admin'),
        _owner(),
      ]);
    await admin.pumpPage(tester, AdminUsersPage(store: store));
    for (final id in ['admin-1', 'admin-2', 'owner']) {
      expect(
        tester
            .widget<PopupMenuButton<String>>(
              find.byKey(ValueKey('user-menu-$id')),
            )
            .enabled,
        isFalse,
      );
    }
    await tester.tap(find.byKey(const ValueKey('user-menu-cust-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change role'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('role-admin')), findsNothing);
    expect(find.byKey(const ValueKey('role-collector')), findsOneWidget);
  });

  testWidgets(
    'owner can manage another admin while owner and self stay protected',
    (tester) async {
      final store = admin.FakeAdminStore()
        ..owner = true
        ..users.addAll([
          admin.account('admin-2', 'Other Admin', 'admin'),
          _owner(),
        ]);
      await admin.pumpPage(tester, AdminUsersPage(store: store));
      expect(
        tester
            .widget<PopupMenuButton<String>>(
              find.byKey(const ValueKey('user-menu-owner')),
            )
            .enabled,
        isFalse,
      );
      expect(
        tester
            .widget<PopupMenuButton<String>>(
              find.byKey(const ValueKey('user-menu-admin-1')),
            )
            .enabled,
        isFalse,
      );
      await tester.tap(find.byKey(const ValueKey('user-menu-admin-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change role'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('role-admin')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('role-customer')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save-role')));
      await tester.pumpAndSettle();
      expect(store.calls, ['role:admin-2:customer']);
    },
  );

  testWidgets('failed owner lookup never grants edit permissions', (
    tester,
  ) async {
    final store = admin.FakeAdminStore()
      ..ownerError = const AdminLookupFailure();
    await admin.pumpPage(tester, AdminUsersPage(store: store));
    expect(find.byType(PopupMenuButton<String>), findsNothing);
    expect(store.calls, isEmpty);
  });

  test('wipe status never advances from time or collection alone', () {
    final row = <String, dynamic>{
      'consented_at': '2020-10-18T02:00:00Z',
      'certificate_requested': true,
    };
    var wipe = DataWipeConsent.fromMap(row)!;
    expect(wipe.status, 'waiting');
    expect(
      wipe.statusLabel(bookingStatus: 'assigned'),
      contains('waiting for device'),
    );
    expect(
      wipe.statusLabel(bookingStatus: 'completed'),
      contains('waiting for facility'),
    );
    expect(wipe.certificateIssued, isFalse);
    row['wipe_started_at'] = '2026-10-24T02:00:00Z';
    row['wipe_started_by'] = 'admin-1';
    wipe = DataWipeConsent.fromMap(row)!;
    expect(wipe.status, 'in_progress');
    expect(wipe.wipeStartedBy, 'admin-1');
    expect(wipe.certificateIssued, isFalse);
    row['wipe_completed_at'] = '2026-10-24T03:00:00Z';
    row['certified_at'] = '2026-10-24T03:00:00Z';
    row['wipe_note'] = 'Verified at facility';
    wipe = DataWipeConsent.fromMap(row)!;
    expect(wipe.status, 'issued');
    expect(
      wipe.wipeCompletedAt,
      DateTime.parse('2026-10-24T03:00:00Z').toLocal(),
    );
    expect(wipe.wipeNote, 'Verified at facility');
  });

  test('facility actions require completed collection and a real start', () {
    final consent = {
      'wipe_consented_at': '2026-10-18T02:00:00Z',
      'wipe_certificate_requested': true,
    };
    final pending = hc.serviceJob('pending', extra: consent);
    expect(pending.canStartDataWipe, isFalse);
    expect(pending.canIssueWipeCertificate, isFalse);
    final waiting = hc.serviceJob('completed', extra: consent);
    expect(waiting.canStartDataWipe, isTrue);
    expect(waiting.canIssueWipeCertificate, isFalse);
    final started = hc.serviceJob(
      'completed',
      extra: {...consent, 'wipe_started_at': '2026-10-24T02:00:00Z'},
    );
    expect(started.canStartDataWipe, isFalse);
    expect(started.canIssueWipeCertificate, isTrue);
    final issued = hc.serviceJob(
      'completed',
      extra: {
        ...consent,
        'wipe_started_at': '2026-10-24T02:00:00Z',
        'wipe_certified_at': '2026-10-24T03:00:00Z',
      },
    );
    expect(issued.canStartDataWipe, isFalse);
    expect(issued.canIssueWipeCertificate, isFalse);
  });

  test(
    'refresh coalesces requests, retains data on error and disposes safely',
    () async {
      final store = _DelayedStore();
      final feed = CollectionJobsController(store);
      addTearDown(store.updates.close);
      store.updates.add([store.job]);
      await Future<void>.delayed(Duration.zero);
      final firstData = feed.jobs;
      store.response = Completer();
      final refresh = feed.refresh();
      expect(identical(feed.refresh(), refresh), isTrue);
      expect(feed.loading, isTrue);
      expect(feed.jobs, same(firstData));
      expect(store.loads, 1);
      expect(store.watches, 1);
      store.response!.completeError(const CollectionException('Offline'));
      await refresh;
      expect(feed.error, isA<CollectionException>());
      expect(feed.jobs, same(firstData));
      expect(feed.loading, isFalse);
      store.response = Completer();
      final last = feed.refresh();
      feed.dispose();
      store.response!.complete([]);
      await last;
    },
  );

  testWidgets('dashboard keeps data and loading visible until fresh result', (
    tester,
  ) async {
    final store = _DelayedStore();
    addTearDown(store.updates.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AdminDashboardPage(store: store, onOpenCollection: () {}),
        ),
      ),
    );
    store.updates.add([store.job]);
    await tester.pumpAndSettle();
    expect(find.text('Loading fresh dashboard data…'), findsNothing);
    store.response = Completer();
    await tester.tap(find.byTooltip('Refresh dashboard'));
    await tester.pump();
    expect(find.text('Loading fresh dashboard data…'), findsOneWidget);
    expect(find.text('New requests'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is IconButton && widget.tooltip == 'Refresh dashboard',
            ),
          )
          .onPressed,
      isNull,
    );
    expect(store.loads, 1);
    store.response!.completeError(
      const CollectionException('Refresh unavailable'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Loading fresh dashboard data…'), findsNothing);
    expect(find.text('Refresh unavailable'), findsOneWidget);
    expect(find.text('New requests'), findsOneWidget);
    expect(store.watches, 1);
    store.response = Completer();
    await tester.tap(find.byTooltip('Refresh dashboard'));
    await tester.pump();
    store.response!.complete([hc.jobWithStatus('confirmed')]);
    await tester.pumpAndSettle();
    expect(find.text('Refresh unavailable'), findsNothing);
    final stats = tester.widget<StatsRow>(find.byType(StatsRow)).stats;
    expect(stats.singleWhere((s) => s.label == 'To dispatch').value, '1');
    expect(store.loads, 2);
  });

  testWidgets(
    'confirm shows row feedback, blocks repeats and waits for refreshed data',
    (tester) async {
      final store = _DelayedStore()
        ..decision = Completer()
        ..response = Completer();
      addTearDown(store.updates.close);
      tester.view.physicalSize = const Size(750, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: HomeCollectionAdminPage(store: store)),
        ),
      );
      store.updates.add([store.job]);
      await tester.pumpAndSettle();
      final button = find.byKey(const ValueKey('confirm-${hc.bookingId}'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      expect(find.text('Confirming…'), findsWidgets);
      expect(
        find.descendant(
          of: button,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(store.calls, ['decide:confirm']);
      store.decision!.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('Booking confirmed.'), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      store.response!.complete([hc.jobWithStatus('confirmed')]);
      await tester.pumpAndSettle();
      expect(find.text('Confirming…'), findsNothing);
      expect(find.text('Booking confirmed.'), findsOneWidget);
      expect(find.text('Assign collector'), findsOneWidget);
      expect(store.loads, 1);
      expect(store.watches, 1);

      // The line confirms that one action; it goes when the booking moves on.
      store.updates.add([hc.jobWithStatus('assigned')]);
      await tester.pumpAndSettle();
      expect(find.text('Booking confirmed.'), findsNothing);
    },
  );

  testWidgets('failed confirmation stays on its row and permits retry', (
    tester,
  ) async {
    final store = _DelayedStore()..decision = Completer();
    addTearDown(store.updates.close);
    tester.view.physicalSize = const Size(750, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HomeCollectionAdminPage(store: store)),
      ),
    );
    store.updates.add([store.job]);
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('confirm-${hc.bookingId}'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    store.decision!.completeError(
      const CollectionException('Please try again'),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('job-error-${hc.bookingId}')),
      findsOneWidget,
    );
    expect(find.text('Please try again'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    expect(find.text('Booking confirmed.'), findsNothing);
    expect(store.loads, 0);
    store.decision = null;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Please try again'), findsNothing);
    expect(find.text('Booking confirmed.'), findsOneWidget);
    expect(store.calls, ['decide:confirm', 'decide:confirm']);
  });
}

class AdminLookupFailure implements Exception {
  const AdminLookupFailure();
}
