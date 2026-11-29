import 'dart:async';

import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/services/smart_bin_disposal_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/smart_bin_fixtures.dart';

void main() {
  late MemoryDisposalStore store;
  late SmartBinDisposalController controller;
  late DateTime clock;

  setUp(() {
    clock = DateTime.utc(2026, 11, 5);
    store = MemoryDisposalStore(clock);
    controller = SmartBinDisposalController(store, clock: () => clock);
  });
  tearDown(() async {
    await store.close();
  });

  Future<void> ready(WidgetTester tester) async {
    await tester.pumpWidget(_ControllerHost(controller));
    controller.start();
    await tester.pump();
    controller.selectBin(binCode);
  }

  testWidgets(
    'old bin updates do not change saved status or reset an active QR',
    (tester) async {
      await ready(tester);
      controller.bins = [
        DisposalBin.fromMap({
          ...binRow(clock),
          'last_updated': clock
              .subtract(const Duration(minutes: 4))
              .toIso8601String(),
        }),
      ];
      await controller.create();
      final originalSession = controller.session;
      final originalPayload = controller.qrPayload;
      var notifications = 0;
      controller.addListener(() => notifications++);
      clock = clock.add(const Duration(seconds: 61));
      await tester.pump(const Duration(seconds: 1));
      expect(controller.bins.single.status, 'normal');
      expect(controller.selectedBinId, binCode);
      expect(identical(controller.session, originalSession), isTrue);
      expect(controller.qrPayload, originalPayload);
      expect(controller.remainingSeconds, greaterThan(0));
      expect(notifications, 0);
      await tester.pump(const Duration(seconds: 1));
      expect(notifications, 0);
    },
  );
  testWidgets(
    'a rate-limited QR refresh keeps the old code until its deadline',
    (tester) async {
      await ready(tester);
      await controller.create();
      final originalDeadline = controller.currentSession!.expiredAt;
      store.createError = const PostgrestException(
        code: 'P0001',
        message: 'QR creation rate limit reached. Try again later.',
      );
      await controller.create();
      await tester.pump();
      expect(controller.qrPayload, qrPayload);
      expect(controller.currentSession?.expiredAt, originalDeadline);
      expect(controller.actionError, contains('Refresh limit reached'));
      expect(controller.refreshingQr, isFalse);
      expect(store.cancelCount, 0);

      clock = originalDeadline;
      await tester.pump(const Duration(seconds: 1));
      expect(controller.qrPayload, isNull);
    },
  );
  for (final status in ['active', 'used']) {
    testWidgets(
      'a valid restored $status session remains the current workflow',
      (tester) async {
        store.session = DisposalQrSession.fromMap(
          sessionRow(clock, status: status),
        );
        await tester.pumpWidget(_ControllerHost(controller));
        controller.start();
        await tester.pump();
        expect(controller.currentSession!.qrSessionId, sessionId);
        expect(controller.qrPayload, isNull);
        expect(controller.selectedBinId, binCode);
        expect(controller.operationOpen, status == 'used');
        expect(store.createCount, 0);
        expect(store.cancelCount, 0);
      },
    );
  }
  for (final status in ['accepted', 'rejected', 'reviewed']) {
    testWidgets(
      'a restored $status disposal stays in history instead of the QR card',
      (tester) async {
        store.session = DisposalQrSession.fromMap({
          ...sessionRow(clock, status: 'used'),
          'closed_at': clock.toIso8601String(),
        });
        store.records = [
          SmartBinDisposal.fromMap({
            ...disposalRow(clock),
            'disposal_status': status,
          }),
        ];
        await tester.pumpWidget(_ControllerHost(controller));
        controller.start();
        await tester.pump();
        expect(controller.session, isNotNull);
        expect(controller.currentSession, isNull);
        expect(controller.currentDisposal, isNull);
        expect(controller.records.single.disposalStatus, status);
        expect(controller.canCancel, false);
        expect(store.createCount, 0);
        controller.selectBin(binCode);
        expect(controller.canCreate, true);
      },
    );
  }
  testWidgets(
    'a completed result is shown during its visit and resets after leaving',
    (tester) async {
      await ready(tester);
      await controller.create();
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(clock, status: 'used'),
        'closed_at': clock.toIso8601String(),
      });
      store.records = [
        SmartBinDisposal.fromMap({
          ...disposalRow(clock),
          'disposal_status': 'accepted',
        }),
      ];
      await controller.refresh();
      expect(controller.currentDisposal!.disposalStatus, 'accepted');
      controller.setActive(false);
      controller.setActive(true);
      await tester.pump();
      expect(controller.currentSession, isNull);
      expect(controller.selectedBinId, isNull);
      expect(controller.records.single.disposalStatus, 'accepted');
      expect(store.createCount, 1);
    },
  );
  testWidgets(
    'a disposal completed while away is not restored as a new workflow',
    (tester) async {
      await ready(tester);
      await controller.create();
      controller.setActive(false);
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(clock, status: 'used'),
        'closed_at': clock.toIso8601String(),
      });
      store.records = [
        SmartBinDisposal.fromMap({
          ...disposalRow(clock),
          'disposal_status': 'accepted',
        }),
      ];
      controller.setActive(true);
      await tester.pump();
      expect(controller.currentSession, isNull);
      expect(controller.records.single.disposalStatus, 'accepted');
      expect(store.createCount, 1);
    },
  );
  testWidgets('a pending deposit with a closed QR is still resumed', (
    tester,
  ) async {
    store.session = DisposalQrSession.fromMap({
      ...sessionRow(clock, status: 'used'),
      'closed_at': clock.toIso8601String(),
    });
    store.records = [SmartBinDisposal.fromMap(disposalRow(clock))];
    await tester.pumpWidget(_ControllerHost(controller));
    controller.start();
    await tester.pump();
    expect(controller.currentSession, isNotNull);
    expect(controller.currentDisposal!.disposalStatus, 'pending');
    expect(store.createCount, 0);
  });

  testWidgets('loading one available bin waits for the customer to choose it', (
    tester,
  ) async {
    store.loading = Completer<DisposalSnapshot>();
    await tester.pumpWidget(_ControllerHost(controller));
    controller.start();
    await tester.pump();
    expect(controller.selectedBinId, isNull);
    store.loading!.complete(
      const DisposalSnapshot(
        customerId: customerId,
        session: null,
        records: [],
        hasMore: false,
      ),
    );
    await tester.pump();
    expect(controller.selectedBinId, isNull);
    expect(controller.canCreate, isFalse);
    controller.selectBin(binCode);
    expect(controller.canCreate, isTrue);
    expect(store.createCount, 0);
    expect(store.records, isEmpty);
  });

  testWidgets(
    'ended attempt waits for fresh telemetry and recovery is scoped to its bin',
    (tester) async {
      await ready(tester);
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(clock.subtract(const Duration(hours: 1)), status: 'used'),
        'closed_at': clock.toIso8601String(),
        'failure_reason': 'tray_not_received_ended',
      });
      await controller.refresh();
      for (final stamp in [
        clock.subtract(const Duration(minutes: 6)),
        clock.add(const Duration(seconds: 6)),
      ]) {
        controller.bins = [DisposalBin.fromMap(binRow(stamp))];
        expect(controller.waitingForBinAfterEnd, isTrue);
        expect(controller.canCreate, isFalse);
      }
      controller.bins = [
        DisposalBin.fromMap(binRow(clock)),
        DisposalBin.fromMap({...binRow(clock), 'bin_code': 'another-bin'}),
      ];
      expect(controller.canCreate, isTrue);
      controller.recoveries = [
        TrayRecovery.fromMap({
          'qr_session_id': sessionId,
          'bin_code': binCode,
          'declared_category': 'computer_mouse',
          'created_at': clock.toIso8601String(),
          'stage': 'tray_result_missing',
        }),
      ];
      expect(controller.canCreate, isFalse);
      controller.selectBin('another-bin');
      expect(controller.canCreate, isTrue);
    },
  );

  testWidgets(
    'an active QR keeps its bin when switching is attempted',
    (tester) async {
      await ready(tester);
      await controller.create();
      final sessionId = controller.session!.qrSessionId;
      controller.selectBin('other-bin');
      expect(controller.selectedBinId, binCode);
      expect(controller.session!.qrSessionId, sessionId);
      expect(controller.qrPayload, qrPayload);
      expect(store.createCount, 1);
      expect(store.cancelCount, 0);
    },
  );

  testWidgets('server time drives expiry despite wrong phone clock', (
    tester,
  ) async {
    await ready(tester);
    clock = DateTime.utc(2030);
    await controller.create();
    expect(controller.qrPayload, qrPayload);
    expect(controller.remainingSeconds, inInclusiveRange(119, 120));
    clock = clock.add(const Duration(seconds: 121));
    expect(controller.qrPayload, isNull);
    expect(controller.remainingSeconds, 0);
    expect(controller.session!.labelAt(controller.now), 'QR expired');
    expect(controller.records, isEmpty);
  });

  testWidgets('scan hides QR and only a device record enters pending history', (
    tester,
  ) async {
    await ready(tester);
    await controller.create();
    store.session = DisposalQrSession.fromMap(
      sessionRow(clock, status: 'used'),
    );
    store.events.add(null);
    await tester.pump();
    expect(controller.qrPayload, isNull);
    expect(controller.operationOpen, isTrue);
    expect(controller.canCreate, isFalse);
    expect(controller.records, isEmpty);
    store.records = [SmartBinDisposal.fromMap(disposalRow(clock))];
    store.events.add(null);
    await tester.pump();
    expect(controller.currentDisposal!.statusLabel, 'Pending verification');
    expect(controller.currentDisposal!.verifiedAt, isNull);
  });

  testWidgets(
    'lost response hides previous token and reload recovers metadata only',
    (tester) async {
      await ready(tester);
      await controller.create();
      store.createError = TimeoutException('network');
      await controller.create();
      expect(controller.qrPayload, isNull);
      expect(controller.error, contains('may still have reached the server'));
      await controller.refresh();
      expect(controller.session, isNotNull);
      expect(controller.qrPayload, isNull);
    },
  );

  testWidgets(
    'cancel is confirmed from backend and failed cancellation is not success',
    (tester) async {
      await ready(tester);
      await controller.create();
      store.cancelError = TimeoutException('network');
      await controller.cancel();
      expect(controller.session!.sessionStatus, 'active');
      expect(controller.qrPayload, isNull);
      expect(controller.error, isNotNull);
      store.cancelError = null;
      await controller.cancel();
      expect(controller.session!.labelAt(controller.now), 'QR cancelled');
      expect(controller.busy, isFalse);
      expect(store.cancelCount, 2);
    },
  );

  testWidgets('resume revalidates before showing token and offline clears it', (
    tester,
  ) async {
    await ready(tester);
    await controller.create();
    controller.setActive(false);
    expect(controller.qrPayload, isNull);
    store.loadError = TimeoutException('unavailable');
    controller.setActive(true);
    expect(controller.qrPayload, isNull);
    await tester.pump();
    expect(controller.qrPayload, isNull);
    expect(controller.error, isNotNull);
    store.loadError = null;
    await controller.refresh();
    expect(controller.qrPayload, isNull);
  });

  testWidgets(
    'account change clears history and ignores late create response',
    (tester) async {
      await ready(tester);
      store.records = [SmartBinDisposal.fromMap(disposalRow(clock))];
      await controller.refresh();
      store.creation = Completer<IssuedDisposalQr>();
      final request = controller.create();
      store.signOut();
      expect(controller.records, isEmpty);
      expect(controller.session, isNull);
      store.creation!.complete(
        IssuedDisposalQr(
          session: DisposalQrSession.fromMap(sessionRow(clock)),
          payload: qrPayload,
          serverTime: clock,
        ),
      );
      await request;
      expect(controller.qrPayload, isNull);
      expect(controller.session, isNull);
      expect(controller.canCreate, isFalse);
    },
  );

  testWidgets(
    'double taps serialize creation; periodic reads recover missed events',
    (tester) async {
      await ready(tester);
      store.creation = Completer<IssuedDisposalQr>();
      final request = controller.create();
      await controller.create();
      expect(store.createCount, 1);
      store.session = DisposalQrSession.fromMap(sessionRow(clock));
      store.creation!.complete(
        IssuedDisposalQr(
          session: store.session!,
          payload: qrPayload,
          serverTime: clock,
        ),
      );
      await request;
      store.session = DisposalQrSession.fromMap(
        sessionRow(clock, status: 'used'),
      );
      await tester.pump(const Duration(seconds: 10));
      expect(controller.session!.sessionStatus, 'used');
      expect(controller.qrPayload, isNull);
    },
  );

  testWidgets(
    'undeployed tables report unavailable without inventing empty success',
    (tester) async {
      store.loadError = const PostgrestException(
        message: 'missing',
        code: '42P01',
      );
      await ready(tester);
      expect(controller.bins.single.binCode, 'SB-JHR-001');
      expect(controller.error, contains('not available yet'));
      expect(controller.records, isEmpty);
      expect(controller.session, isNull);
    },
  );

  testWidgets('older disposal paging increases authenticated query window', (
    tester,
  ) async {
    store.hasMore = true;
    await ready(tester);
    await controller.loadMore();
    expect(store.lastLimit, 60);
  });

  testWidgets(
    'QR rejection remains visible after successful background reads',
    (tester) async {
      await ready(tester);
      store.createError = const PostgrestException(
        message: 'Bin unavailable or monitoring is stale.',
      );
      await controller.create();
      expect(controller.actionError, contains('unavailable'));
      expect(controller.session, isNull);
      await tester.pump(const Duration(seconds: 10));
      expect(controller.actionError, contains('unavailable'));
      expect(controller.readError, isNull);
      expect(controller.records, isEmpty);
      store.createError = null;
      await controller.create();
      expect(controller.actionError, isNull);
      expect(controller.qrPayload, qrPayload);
    },
  );

  testWidgets('idle polling is silent while pending and after unchanged data', (
    tester,
  ) async {
    await ready(tester);
    var notifications = 0;
    controller.addListener(() => notifications++);
    store.loading = Completer<DisposalSnapshot>();
    final loads = store.loads;
    await tester.pump(const Duration(seconds: 10));
    expect(store.loads, loads + 1);
    expect(controller.loading, isFalse);
    expect(controller.selectedBinId, binCode);
    expect(notifications, 0);
    store.loading!.complete(
      const DisposalSnapshot(
        customerId: customerId,
        session: null,
        records: [],
        hasMore: false,
      ),
    );
    await tester.pump();
    expect(notifications, 0);
    expect(controller.selectedBinId, binCode);
  });

  testWidgets(
    'countdown ticks and unchanged polls preserve QR without page notifications',
    (tester) async {
      await ready(tester);
      await controller.create();
      var notifications = 0;
      controller.addListener(() => notifications++);
      final initialSeconds = controller.countdown.value;
      clock = clock.add(const Duration(seconds: 10));
      // Simulate freshly decoded metadata, not identical model objects.
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, category: null),
      );
      await tester.pump(const Duration(seconds: 10));
      expect(controller.countdown.value, lessThan(initialSeconds));
      expect(controller.qrPayload, qrPayload);
      expect(controller.selectedBinId, binCode);
      expect(notifications, 0);
      clock = clock.add(const Duration(seconds: 111));
      await tester.pump(const Duration(seconds: 1));
      expect(controller.qrPayload, isNull);
      expect(controller.countdown.value, 0);
      expect(notifications, 1);
    },
  );

  testWidgets('QR creation supersedes an in-flight background status read', (
    tester,
  ) async {
    await ready(tester);
    final old = Completer<DisposalSnapshot>();
    store.loading = old;
    final read = controller.refresh(background: true);
    await tester.pump();
    expect(controller.canCreate, isTrue);
    await controller.create();
    old.complete(
      DisposalSnapshot(
        customerId: customerId,
        session: DisposalQrSession.fromMap(sessionRow(clock, status: 'used')),
        records: [],
        hasMore: false,
      ),
    );
    await read;
    expect(controller.session!.sessionStatus, 'active');
    expect(controller.qrPayload, qrPayload);
    expect(controller.selectedBinId, binCode);
  });

  testWidgets('a read begun before suspension cannot restore a consumed QR', (
    tester,
  ) async {
    await ready(tester);
    await controller.create();
    final old = Completer<DisposalSnapshot>();
    store.loading = old;
    final staleRead = controller.refresh();
    await tester.pump();
    controller.setActive(false);
    store.loading = null;
    store.session = DisposalQrSession.fromMap(
      sessionRow(clock, status: 'used'),
    );
    controller.setActive(true);
    await tester.pump();
    old.complete(
      DisposalSnapshot(
        customerId: customerId,
        session: DisposalQrSession.fromMap(sessionRow(clock)),
        records: [],
        hasMore: false,
      ),
    );
    await staleRead;
    expect(controller.session!.sessionStatus, 'used');
    expect(controller.qrPayload, isNull);
    expect(controller.loading, isFalse);
  });

  testWidgets('Realtime during a background read queues a fresh status read', (
    tester,
  ) async {
    await ready(tester);
    await controller.create();
    final previous = store.session;
    final delayed = Completer<DisposalSnapshot>();
    store.loading = delayed;
    final read = controller.refresh(background: true);
    await tester.pump();
    store.session = DisposalQrSession.fromMap(
      sessionRow(clock, status: 'used'),
    );
    store.records = [SmartBinDisposal.fromMap(disposalRow(clock))];
    store.events.add(null);
    store.loading = null;
    delayed.complete(
      DisposalSnapshot(
        customerId: customerId,
        session: previous,
        records: [],
        hasMore: false,
      ),
    );
    await read;
    await tester.pump();
    expect(controller.session!.sessionStatus, 'used');
    expect(controller.currentDisposal!.statusLabel, 'Pending verification');
    expect(controller.qrPayload, isNull);
    expect(controller.selectedBinId, binCode);
  });

  testWidgets(
    'timed-out creation releases controls and ignores its late response',
    (tester) async {
      await ready(tester);
      store.creation = Completer<IssuedDisposalQr>();
      final request = controller.create();
      await tester.pump(const Duration(seconds: 16));
      await request;
      expect(controller.busy, isFalse);
      expect(controller.error, contains('may still have reached the server'));
      store.creation!.complete(
        IssuedDisposalQr(
          session: DisposalQrSession.fromMap(sessionRow(clock)),
          payload: qrPayload,
          serverTime: clock,
        ),
      );
      await tester.pump();
      expect(controller.qrPayload, isNull);
      expect(controller.session, isNull);
    },
  );
}

class _ControllerHost extends StatefulWidget {
  const _ControllerHost(this.controller);
  final SmartBinDisposalController controller;
  @override
  State<_ControllerHost> createState() => _ControllerHostState();
}

class _ControllerHostState extends State<_ControllerHost> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
