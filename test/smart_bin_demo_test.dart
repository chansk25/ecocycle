import 'dart:async';
import 'package:ecocycle/src/models/smart_bin_demo_data.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_demo_page.dart';
import 'package:ecocycle/src/services/smart_bin_demo_controller.dart';
import 'package:ecocycle/src/services/smart_bin_demo_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/qr_code_view.dart';
import 'package:ecocycle/src/widgets/disposal_presentation.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/smart_bin_demo_fixtures.dart';
import 'support/smart_bin_fixtures.dart' show sessionId;

void main() {
  Future<MemorySmartBinDemoStore> open(
    WidgetTester tester, {
    Map<String, dynamic>? response,
    bool narrow = false,
  }) async {
    final store = MemorySmartBinDemoStore();
    if (response != null) store.response = response;
    await tester.binding.setSurfaceSize(
      narrow ? const Size(390, 844) : const Size(1100, 950),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await store.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: narrow ? AppTheme.dark : AppTheme.light,
        home: SmartBinDemoPage(store: store),
      ),
    );
    await tester.pumpAndSettle();
    return store;
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.scrollUntilVisible(
      find.text(label),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  Future<void> notice(WidgetTester tester) async {
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
  }

  for (final narrow in [false, true]) {
    testWidgets(
      'demo runs QR to item-type rewards without weight ${narrow ? 'mobile dark' : 'desktop'}',
      (tester) async {
        final store = await open(tester, narrow: narrow);
        expect(find.text('Demo mode'), findsOneWidget);
        expect(find.byType(DisposalPageHeader), findsOneWidget);
        expect(find.byType(DisposalProgress), findsOneWidget);
        expect(
          tester.getCenter(find.text('SB-JHR-001 · Community Hall')).dy,
          closeTo(
            tester.getCenter(find.byType(DropdownButtonFormField<String>)).dy,
            1,
          ),
        );
        final summary = find.byKey(const ValueKey('demo-bin-summary'));
        final badge = find.descendant(
          of: summary,
          matching: find.byType(StatusBadge),
        );
        final fill = find.descendant(of: summary, matching: find.text('40%'));
        expect(
          tester.getRect(badge).right,
          closeTo(tester.getRect(fill).right, 1),
        );
        await tap(tester, 'Generate demo QR');
        expect(find.text('Demo QR generated successfully!'), findsOneWidget);
        await notice(tester);
        expect(find.byType(QrCodeView), findsOneWidget);
        await tap(tester, 'Demo: Scan QR');
        expect(find.text('Demo QR scanned successfully!'), findsOneWidget);
        await notice(tester);
        expect(find.byType(QrCodeView), findsNothing);
        await tap(tester, 'Demo: Deposit item');
        expect(store.calls.last['action'], 'scan');
        await tester.tap(find.text('Confirm deposit'));
        await tester.pumpAndSettle();
        expect(
          find.text('Demo deposit recorded successfully!'),
          findsOneWidget,
        );
        await notice(tester);
        await tap(tester, 'Demo: Accept item');
        expect(store.calls.last['action'], 'deposit');
        await tester.tap(find.text('Confirm acceptance'));
        await tester.pumpAndSettle();
        expect(find.text('Demo item accepted successfully!'), findsOneWidget);
        await notice(tester);
        await tester.scrollUntilVisible(
          find.text('10 points'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('10 points'), findsOneWidget);
        expect(
          store.calls.last['p_rule_id'],
          'ffffffff-ffff-ffff-ffff-ffffffffffff',
        );
        expect(store.calls.map((x) => x['action']), [
          'create',
          'scan',
          'deposit',
          'result',
        ]);
        expect(store.calls.last['p_result'], 'accepted');
        expect(store.calls.last.containsKey('p_weight_kg'), isFalse);
        expect(find.text('Test weight (kg)'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('disabled or unapproved demo hides all mutation controls', (
    tester,
  ) async {
    await open(tester, response: demoResponse(enabled: false));
    expect(find.textContaining('Demo shortcuts are off.'), findsOneWidget);
    expect(find.text('Generate demo QR'), findsNothing);
  });
  testWidgets('unapproved customer is told how to request demo access', (
    tester,
  ) async {
    await open(tester, response: demoResponse(allowed: false));
    expect(find.textContaining('approve your customer email'), findsOneWidget);
    expect(find.text('Demo: Deposit item'), findsNothing);
  });
  testWidgets('old isolated backend cannot masquerade as the connected demo', (
    tester,
  ) async {
    await open(tester, response: demoResponse(connected: false, phase: 1));
    expect(
      find.textContaining('connected demo update is not installed'),
      findsOneWidget,
    );
    expect(find.text('Generate demo QR'), findsNothing);
    expect(find.text('View rewards'), findsNothing);
  });
  testWidgets(
    'previous weight-based backend blocks demo until item-type migration is installed',
    (tester) async {
      final response = demoResponse(phase: 3)..remove('reward_basis');
      await open(tester, response: response);
      expect(
        find.textContaining('item-type reward update is not installed'),
        findsOneWidget,
      );
      expect(find.text('Demo: Accept item'), findsNothing);
    },
  );
  testWidgets(
    'acceptance requires an active reward rule while rejection remains available',
    (tester) async {
      final response = demoResponse(phase: 3)
        ..['rules'] = <Map<String, dynamic>>[];
      final store = await open(tester, response: response);
      await tester.scrollUntilVisible(
        find.text('Demo: Accept item'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Demo: Accept item'),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Demo: Reject item'),
            )
            .onPressed,
        isNotNull,
      );
      expect(
        find.textContaining('No active rule for this item'),
        findsOneWidget,
      );
      expect(store.calls, isEmpty);
    },
  );
  testWidgets('cancelling a result confirmation sends no request', (
    tester,
  ) async {
    final store = await open(tester, response: demoResponse(phase: 3));
    await tap(tester, 'Demo: Reject item');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.calls, isEmpty);
  });
  testWidgets('demo rejection saves its final result', (tester) async {
    final store = await open(tester, response: demoResponse(phase: 3));
    await tap(tester, 'Demo: Reject item');
    await tester.tap(find.text('Confirm rejection'));
    await tester.pumpAndSettle();
    await notice(tester);
    expect(store.calls.last['p_result'], 'rejected');
  });
  testWidgets('ending a pending demo keeps its saved rejected record', (
    tester,
  ) async {
    final store = await open(tester, response: demoResponse(phase: 3));
    await tap(tester, 'End demo attempt');
    await tester.tap(find.text('Confirm end'));
    await tester.pumpAndSettle();
    await notice(tester);
    expect(store.calls.last['action'], 'reset');
  });
  testWidgets('account changes invalidate an open demo confirmation', (
    tester,
  ) async {
    final store = await open(tester, response: demoResponse(phase: 3));
    await tap(tester, 'Demo: Accept item');
    store.signOut();
    await tester.pumpAndSettle();
    expect(find.textContaining('no longer available'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirm acceptance'),
          )
          .onPressed,
      isNull,
    );
    expect(store.calls, isEmpty);
  });
  testWidgets(
    'admin manages demo access without a second disposal record list',
    (tester) async {
      final store = await open(tester, response: demoResponse(admin: true));
      expect(find.text('Demo: Scan QR'), findsNothing);
      await tester.enterText(find.byType(TextField), 'test@example.com');
      await tap(tester, 'Approve test account');
      await tester.tap(find.text('Confirm approval'));
      await tester.pumpAndSettle();
      await notice(tester);
      expect(store.calls.single, {
        'email': 'test@example.com',
        'enabled': true,
      });
      expect(find.text('Disposal history'), findsNothing);
      expect(find.text('Reward wallet'), findsNothing);
    },
  );
  test('controller ignores late demo responses after account loss', () async {
    final store = MemorySmartBinDemoStore();
    final controller = SmartBinDemoController(store);
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    store.pendingStep = Completer<SmartBinDemoData>();
    final future = controller.step('create', {});
    store.signOut();
    store.pendingStep!.complete(
      SmartBinDemoData.fromMap(demoResponse(phase: 1)),
    );
    expect(await future, isFalse);
    expect(controller.payload, isNull);
    expect(controller.data, isNull);
    controller.dispose();
    await store.close();
  });
  for (final admin in [false]) {
    testWidgets(
      'demo QR activity and details are visible to ${admin ? 'admin' : 'customer'} and hide on sign-out',
      (tester) async {
        final store = await open(
          tester,
          response: demoResponse(admin: admin, phase: 2),
          narrow: !admin,
        );
        await tap(tester, 'QR activity');
        expect(
          find.text(
            'Latest demo QR. Full history is saved in the normal admin QR activity list.',
          ),
          findsOneWidget,
        );
        expect(find.text('Scanned · waiting for deposit'), findsOneWidget);
        final card = find.byKey(const ValueKey('demo-qr-activity-card'));
        await tester.ensureVisible(card);
        await tester.pumpAndSettle();
        await tester.tap(card);
        await tester.pumpAndSettle();
        expect(find.text('Demo QR activity details'), findsOneWidget);
        expect(find.text(sessionId), findsOneWidget);
        expect(find.text('Created at'), findsOneWidget);
        expect(find.text('Scanned at'), findsOneWidget);
        expect(find.text('Expires at'), findsOneWidget);
        store.signOut();
        await tester.pumpAndSettle();
        expect(find.text(sessionId), findsNothing);
        expect(find.textContaining('your access changed'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('empty demo QR activity shows an honest empty state', (
    tester,
  ) async {
    await open(tester, response: demoResponse());
    await tap(tester, 'QR activity');
    expect(find.text('No demo QR activity yet.'), findsOneWidget);
    expect(find.byKey(const ValueKey('demo-qr-activity-card')), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('demo history details are hidden after account loss', (
    tester,
  ) async {
    final store = await open(tester, response: demoResponse(phase: 4));
    await tap(tester, 'USB cable');
    expect(find.text('Demo disposal details'), findsOneWidget);
    expect(find.text('Demo QR activity ID'), findsOneWidget);
    store.signOut();
    await tester.pumpAndSettle();
    expect(find.text('Demo QR activity ID'), findsNothing);
    expect(find.textContaining('Your demo access changed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  test('controller clears data when switch/access is disabled', () async {
    final store = MemorySmartBinDemoStore()..response = demoResponse(phase: 1);
    final controller = SmartBinDemoController(store);
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(controller.payload, isNotNull);
    store.response = demoResponse(enabled: false);
    await controller.refresh();
    expect(controller.payload, isNull);
    expect(controller.data!.canUse, isFalse);
    store.error = const SmartBinDemoException('Demo revoked');
    await controller.refresh();
    expect(controller.data, isNull);
    controller.dispose();
    await store.close();
  });
}
