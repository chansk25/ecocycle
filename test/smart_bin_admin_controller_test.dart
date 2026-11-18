import 'dart:async';
import 'package:ecocycle/src/services/smart_bin_admin_store.dart';
import 'package:ecocycle/src/services/smart_bin_admin_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/smart_bin_admin_fixtures.dart';

Future<void> settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late MemorySmartBinAdminStore store;
  late SmartBinAdminController data;
  setUp(() {
    store = MemorySmartBinAdminStore();
    data = SmartBinAdminController(store, SmartBinAdminSection.bins);
  });
  tearDown(() async {
    data.dispose();
    await store.close();
  });
  test(
    'disposal date and sort survive refresh and reset when changing tabs',
    () async {
      data.filter(section: SmartBinAdminSection.disposals);
      await data.refresh();
      expect(store.sortCalls.last, 'recorded_desc');
      data.filter(
        search: 'Alex',
        status: 'accepted',
        period: '7days',
        sort: 'points_desc',
      );
      await data.refresh();
      await data.refresh(silent: true);
      expect(store.periodCalls.last, '7days');
      expect(store.sortCalls.last, 'points_desc');
      expect(store.calls.last.$2, 'Alex');
      expect(store.calls.last.$3, 'accepted');
      data.filter(section: SmartBinAdminSection.sessions);
      await data.refresh();
      expect(data.period, 'all');
      expect(data.sort, 'code_asc');
      data.filter(section: SmartBinAdminSection.disposals);
      await data.refresh();
      expect(data.sort, 'recorded_desc');
      expect(data.period, 'all');
      data.filter(period: '30days');
      store.signOut();
      await settle();
      expect(data.period, 'all');
    },
  );
  test(
    'silent refresh retains existing rows without loading indicators',
    () async {
      await settle();
      final previous = data.rows;
      store.pending = Completer<SmartBinAdminResult>();
      final pending = data.refresh(silent: true);
      expect(data.rows, same(previous));
      expect(data.loaded, isTrue);
      expect(data.showLoading, isFalse);
      store.pending!.complete(
        const SmartBinAdminResult(rows: [], hasMore: false),
      );
      await pending;
      expect(data.rows, isEmpty);
    },
  );
  test('old in-flight query cannot overwrite a newer filter', () async {
    await settle();
    store.pending = Completer<SmartBinAdminResult>();
    final old = data.refresh();
    final blocked = store.pending!;
    data.filter(search: 'NEW');
    store.pending = null;
    store.empty = true;
    await data.refresh();
    blocked.complete(
      const SmartBinAdminResult(rows: ['obsolete'], hasMore: true),
    );
    await old;
    expect(data.search, 'NEW');
    expect(data.rows, isEmpty);
    expect(data.hasMore, isFalse);
  });
  test('failed background request keeps rows and page for retry', () async {
    await settle();
    final previous = data.rows;
    data.offset = 25;
    data.search = 'SB';
    store.error = Exception('network');
    await data.refresh(silent: true);
    expect(data.rows, same(previous));
    expect(data.offset, 25);
    expect(data.search, 'SB');
    expect(data.error, isNotNull);
  });
  test(
    'changing sort resets pagination and persists through search, status and background refresh',
    () async {
      await settle();
      data.offset = 25;
      data.filter(sort: 'fill_desc');
      expect(data.offset, 0);
      await data.refresh();
      expect(store.sortCalls.last, 'fill_desc');
      data.filter(search: 'Hall', status: 'archived');
      await data.refresh();
      expect(data.sort, 'fill_desc');
      expect(store.calls.last.$2, 'Hall');
      expect(store.calls.last.$3, 'archived');
      await data.refresh(silent: true);
      expect(store.sortCalls.last, 'fill_desc');
      expect(data.showLoading, isFalse);
      store.signOut();
      await settle();
      expect(data.sort, 'name_asc');
    },
  );
  test(
    'an older sorted response cannot replace a newly selected ordering',
    () async {
      await settle();
      store.pending = Completer<SmartBinAdminResult>();
      final pending = store.pending!;
      final old = data.refresh();
      data.filter(sort: 'updated_desc');
      store.pending = null;
      store.empty = true;
      await data.refresh();
      pending.complete(
        const SmartBinAdminResult(rows: ['old order'], hasMore: true),
      );
      await old;
      expect(data.sort, 'updated_desc');
      expect(data.rows, isEmpty);
    },
  );
  test('permission denial clears cached data', () async {
    await settle();
    store.error = const SmartBinAdminException('Denied', accessDenied: true);
    await data.refresh(silent: true);
    expect(data.rows, isEmpty);
    expect(data.accessDenied, isTrue);
  });
  testWidgets('connection expires without a reload and preserves loaded rows', (
    tester,
  ) async {
    data.dispose();
    var now = DateTime.utc(2026, 11, 11, 12);
    store.connections = SmartBinConnectionSnapshot(
      serverTime: now,
      deadlines: {
        'SB-JHR-001': now.add(const Duration(seconds: 90)),
        'NO-DEVICE': null,
      },
    );
    data = SmartBinAdminController(
      store,
      SmartBinAdminSection.bins,
      clock: () => now,
    );
    await tester.pump();
    expect(data.connected('SB-JHR-001'), isTrue);
    expect(data.connected('NO-DEVICE'), isFalse);
    final previous = data.rows;
    final reads = store.calls.length;
    now = now.add(const Duration(seconds: 90));
    await tester.pump(const Duration(seconds: 1));
    expect(data.connected('SB-JHR-001'), isFalse);
    expect(data.rows, same(previous));
    expect(store.calls.length, reads);
    expect(data.showLoading, isFalse);
    data.dispose();
  });
  test('slow responses cannot extend a connection deadline', () async {
    await settle();
    final now = DateTime.now();
    store.connections = SmartBinConnectionSnapshot(
      serverTime: now,
      deadlines: {'SB-JHR-001': now.add(const Duration(seconds: 90))},
      responseDelay: const Duration(seconds: 91),
    );
    await data.refresh();
    expect(data.connected('SB-JHR-001'), isFalse);
  });
  test(
    'failed connection read clears previous labels while retaining bins',
    () async {
      await settle();
      store.connectionsUnavailable = true;
      await data.refresh(silent: true);
      expect(data.rows, isNotEmpty);
      expect(data.connected('SB-JHR-001'), isNull);
      expect(data.connectionsUnavailable, isTrue);
      store.signOut();
      expect(data.connected('SB-JHR-001'), isNull);
    },
  );
  test('server permission errors clear cached rows', () async {
    await settle();
    store.error = const PostgrestException(
      message: 'permission denied',
      code: '42501',
    );
    await data.refresh(silent: true);
    expect(data.rows, isEmpty);
    expect(data.accessDenied, isTrue);
  });
  test('access loss on the realtime subscription clears cached rows', () async {
    await settle();
    store.events.addError(
      const SmartBinAdminException('Denied', accessDenied: true),
    );
    expect(data.rows, isEmpty);
    expect(data.accessDenied, isTrue);
  });
  test('sign-out clears rows and search and ignores late responses', () async {
    await settle();
    data.search = 'private-customer';
    store.pending = Completer<SmartBinAdminResult>();
    final request = data.refresh();
    store.signOut();
    expect(data.rows, isEmpty);
    expect(data.search, '');
    expect(data.offset, 0);
    store.pending!.complete(
      const SmartBinAdminResult(rows: ['old account'], hasMore: true),
    );
    await request;
    await settle();
    expect(data.rows, isEmpty);
    expect(data.accessDenied, isTrue);
  });
}
