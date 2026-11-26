import 'collector_clearance_indicator_test.dart' show CollectorClearanceFixture;
import 'dart:async';
import 'dart:convert';
import 'package:ecocycle/src/screens/admin/admin_smart_bins_page.dart';
import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/models/smart_bin_admin_disposal.dart';
import 'package:ecocycle/src/services/smart_bin_admin_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_loading_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'support/smart_bin_admin_fixtures.dart';
import 'support/smart_bin_fixtures.dart';

void main() {
  Future<MemorySmartBinAdminStore> open(
    WidgetTester tester, {
    CollectorClearanceFixture? clearances,
    bool activity = false,
    bool narrow = false,
    bool dark = false,
    SmartBinConnectionSnapshot? connections,
    bool connectionsUnavailable = false,
    bool lifecycleAvailable = true,
    bool canDelete = true,
  }) async {
    final store = MemorySmartBinAdminStore();
    store.connections = connections;
    store.connectionsUnavailable = connectionsUnavailable;
    store.lifecycleAvailable = lifecycleAvailable;
    store.canDelete = canDelete;
    await tester.binding.setSurfaceSize(
      narrow ? const Size(390, 844) : const Size(1280, 900),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await store.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        home: Scaffold(
          body: activity
              ? AdminSmartBinDisposalsPage(store: store)
              : AdminSmartBinsPage(
                  store: store,
                  clearanceStore: clearances ?? CollectorClearanceFixture(),
                ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets(
    'desktop Add bin sits to the right of filters and dispatch precedes the directory search',
    (tester) async {
      await open(tester);
      final add = find.byKey(const ValueKey('admin-add-bin'));
      final filters = find.byKey(const ValueKey('admin-bin-filters'));
      expect(find.text('Register bin'), findsNothing);
      expect(
        tester.getRect(add).left,
        greaterThan(tester.getRect(filters).right),
      );
      expect(
        (tester.getCenter(add).dy - tester.getCenter(filters).dy).abs(),
        lessThan(2),
      );
      final clearance = find.byKey(const ValueKey('admin-bin-clearances'));
      expect(
        tester.getRect(clearance).bottom,
        lessThan(tester.getRect(find.byType(TextField).first).top),
      );
    },
  );

  testWidgets(
    'dispatch count opens the unassigned queue and working filter includes sensor waits',
    (t) async {
      final store = CollectorClearanceFixture()
        ..states = [
          'queued',
          'queued',
          'assigned',
          'awaiting_reading',
          'completed',
        ];
      await open(t, clearances: store);
      expect(find.text('2 need assignment'), findsOneWidget);
      expect(find.text('1 in progress · 1 awaiting sensor'), findsOneWidget);
      await t.tap(find.text('View unassigned (2)'));
      await t.pumpAndSettle();
      expect(find.text('Bin 1'), findsOneWidget);
      expect(find.text('Bin 3'), findsNothing);
      await t.tap(find.widgetWithText(ChoiceChip, 'In progress'));
      await t.pumpAndSettle();
      expect(find.text('Bin 3'), findsOneWidget);
      expect(find.text('Bin 4'), findsOneWidget);
      expect(find.text('Bin 1'), findsNothing);
      await t.tap(find.widgetWithText(ChoiceChip, 'History'));
      await t.pumpAndSettle();
      expect(find.text('Bin 5'), findsOneWidget);
      store.states = ['completed'];
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('No bins awaiting assignment'), findsOneWidget);
    },
  );
  for (final approve in [false, true]) {
    testWidgets(
      'admin reviews a real mouse disposal and submits ${approve ? 'approval' : 'a rejection reason'}',
      (tester) async {
        final store = await open(tester, activity: true, narrow: !approve);
        final photo = base64Encode(
          img.encodeJpg(img.Image(width: 32, height: 24)),
        );
        store.review.addAll({
          'before_photo_base64': photo,
          'after_photo_base64': photo,
          'recheck_photo_base64': photo,
        });
        store.rowsOverride = [
          SmartBinAdminDisposal.fromMap({
            ...disposalRow(store.now),
            'disposal_status': 'pending',
            'item_type': 'computer_mouse',
            'location_name': 'Test bin',
            'mouse_review': true,
            'awarded_points': 0,
            'reversed_points': 0,
          }),
        ];
        await tester.tap(find.byTooltip('Refresh Smart Bin data'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Review disposal').hitTestable(),
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Review disposal'));
        await tester.pumpAndSettle();
        expect(find.text('Before the tray opened'), findsOneWidget);
        expect(find.text('After the tray returned'), findsOneWidget);
        expect(find.text('Additional tray photo'), findsOneWidget);
        if (approve) {
          await tester.ensureVisible(find.text('Approve and award 100 points'));
          await tester.tap(find.text('Approve and award 100 points'));
          await tester.pumpAndSettle();
          expect(find.text('Accepted · 100 points awarded'), findsOneWidget);
          expect(store.decisions, [(true, null)]);
        } else {
          await tester.ensureVisible(find.text('Reject disposal'));
          await tester.tap(find.text('Reject disposal'));
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<FilledButton>(
                  find.widgetWithText(FilledButton, 'Submit rejection'),
                )
                .onPressed,
            isNull,
          );
          await tester.enterText(
            find.widgetWithText(TextField, 'Reason for rejection'),
            'Mouse was still on tray.',
          );
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Submit rejection'));
          await tester.tap(find.text('Submit rejection'));
          await tester.pumpAndSettle();
          expect(find.text('Rejected · 0 points'), findsOneWidget);
          expect(
            find.textContaining('Mouse was still on tray.'),
            findsOneWidget,
          );
          expect(store.decisions, [(false, 'Mouse was still on tray.')]);
        }
        expect(find.text('Approve and award 100 points'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'missing charger result opens the saved photo for a points-free review',
    (tester) async {
      final store = await open(tester, activity: true);
      final photo = base64Encode(
        img.encodeJpg(img.Image(width: 32, height: 24)),
      );
      store.review.addAll({
        'pending_reason': 'tray_result_missing',
        'before_photo_base64': photo,
      });
      store.rowsOverride = [
        SmartBinAdminDisposal.fromMap({
          ...disposalRow(store.now),
          'item_type': 'phone_charger',
          'mouse_review': true,
          'awarded_points': 0,
          'reversed_points': 0,
        }),
      ];
      await tester.tap(find.byTooltip('Refresh Smart Bin data'));
      await tester.pumpAndSettle();
      final button = find.text('Review disposal');
      await tester.scrollUntilVisible(
        button.hitTestable(),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('movement result is missing'), findsOneWidget);
      expect(find.text('Item before the tray command'), findsOneWidget);
      expect(find.text('No photo was received.'), findsOneWidget);
      expect(find.text('Approve disposal'), findsOneWidget);
      expect(find.text('Approve and award 100 points'), findsNothing);
    },
  );
  for (final narrow in [false, true]) {
    testWidgets(
      'monitoring and bin details fit ${narrow ? 'mobile dark' : 'desktop'}',
      (tester) async {
        await open(tester, narrow: narrow, dark: narrow);
        expect(find.text('Community Hall'), findsOneWidget);
        expect(find.text('Normal'), findsOneWidget);
        expect(find.text('Disconnected'), findsOneWidget);
        await tester.tap(find.text('Community Hall'));
        await tester.pumpAndSettle();
        expect(find.text(binCode), findsOneWidget);
        expect(find.text('Last saved status'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('connected indicator is separate from the saved fill status', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    await open(
      tester,
      connections: SmartBinConnectionSnapshot(
        serverTime: now,
        deadlines: {binCode: now.add(const Duration(seconds: 90))},
      ),
    );
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Normal'), findsOneWidget);
    expect(find.text('Not set up'), findsNothing);
    await tester.tap(find.text('Community Hall'));
    await tester.pumpAndSettle();
    expect(find.text('Bin connection'), findsOneWidget);
    expect(find.text('Connected'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'missing connection backend keeps directory usable without false labels',
    (tester) async {
      await open(tester, connectionsUnavailable: true);
      expect(find.text('Community Hall'), findsOneWidget);
      expect(
        find.text('Bin connection information is not available yet.'),
        findsOneWidget,
      );
      expect(find.text('Connected'), findsNothing);
      expect(find.text('Disconnected'), findsNothing);
    },
  );
  testWidgets('disposals and QR authorization remain separate and read-only', (
    tester,
  ) async {
    await open(tester, activity: true);
    expect(find.text('Pending verification'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Award points'), findsNothing);
    await tester.tap(find.text('QR activity'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('QR authorized · waiting for deposit'), findsOneWidget);
    await tester.tap(find.text('SB-JHR-001'));
    await tester.pumpAndSettle();
    expect(find.text(sessionId), findsOneWidget);
    expect(find.text('QR verified at'), findsOneWidget);
    expect(find.text(qrPayload), findsNothing);
  });
  testWidgets('empty backend shows a genuine empty state', (tester) async {
    final store = await open(tester, activity: true);
    store.empty = true;
    await tester.tap(find.byTooltip('Refresh Smart Bin data'));
    await tester.pumpAndSettle();
    expect(find.text('No disposal records yet.'), findsOneWidget);
  });
  testWidgets(
    'normal admin disposal and QR lists identify connected demo records',
    (tester) async {
      final store = await open(tester, activity: true);
      store.rowsOverride = [
        SmartBinAdminDisposal.fromMap({
          ...disposalRow(store.now),
          'is_demo': true,
          'customer_name': 'Test Customer',
          'location_name': 'Community Hall',
          'awarded_points': 10,
          'reversed_points': 0,
        }),
      ];
      await tester.tap(find.byTooltip('Refresh Smart Bin data'));
      await tester.pumpAndSettle();
      expect(find.text('Demo'), findsOneWidget);
      expect(find.text('10 points awarded'), findsOneWidget);
      await tester.tap(find.text('Community Hall'));
      await tester.pumpAndSettle();
      expect(find.text('Demo shortcut — hardware skipped'), findsOneWidget);
      await tester.tap(find.byTooltip('Close dialog'));
      await tester.pumpAndSettle();
      store.rowsOverride = [
        DisposalQrSession.fromMap({
          ...sessionRow(store.now, status: 'used'),
          'is_demo': true,
          'closed_at': store.now.toIso8601String(),
          'failure_reason': 'no_disposal_event',
        }),
      ];
      await tester.tap(find.text('QR activity'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Demo'), findsOneWidget);
      expect(find.text('Unsuccessful disposal attempt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'disposal search, date and sort stay selected through pagination and refresh',
    (tester) async {
      final store = await open(tester, activity: true);
      expect(store.sortCalls.last, 'recorded_desc');
      await tester.enterText(find.byType(TextField), 'Alex');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accepted').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Last 7 days').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Points: high to low').last);
      await tester.pumpAndSettle();
      store.more = true;
      await tester.tap(find.byTooltip('Refresh Smart Bin data'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Next'));
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(store.calls.last.$2, 'Alex');
      expect(store.calls.last.$3, 'accepted');
      expect(store.calls.last.$4, 25);
      expect(store.periodCalls.last, '7days');
      expect(store.sortCalls.last, 'points_desc');
      store.events.add(null);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(store.calls.last.$4, 25);
      await tester.ensureVisible(find.text('QR activity'));
      await tester.tap(find.text('QR activity'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      expect(store.periodCalls.last, 'all');
      expect(find.text('Sort by'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  for (final narrow in [false, true]) {
    testWidgets(
      'disposal details show real points and fit ${narrow ? 'mobile dark' : 'desktop'}',
      (tester) async {
        final store = await open(
          tester,
          activity: true,
          narrow: narrow,
          dark: narrow,
        );
        store.rowsOverride = [
          SmartBinAdminDisposal.fromMap({
            ...disposalRow(store.now),
            'customer_name': 'Alex Tan',
            'location_name': 'Community Hall',
            'awarded_points': 25,
            'reversed_points': 25,
          }),
        ];
        await tester.tap(find.byTooltip('Refresh Smart Bin data'));
        await tester.pumpAndSettle();
        if (narrow) {
          await tester.scrollUntilVisible(
            find.text('Community Hall'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
        }
        expect(find.text('0 points (25 reversed)'), findsOneWidget);
        await tester.ensureVisible(find.text('Community Hall'));
        await tester.tap(find.text('Community Hall'));
        await tester.pumpAndSettle();
        expect(find.text('Disposal details'), findsOneWidget);
        expect(find.text('Alex Tan'), findsOneWidget);
        expect(find.text(customerId), findsOneWidget);
        expect(find.text('Reward points'), findsOneWidget);
        expect(find.text('Originally awarded: 25 points.'), findsOneWidget);
        expect(find.text(disposalId), findsOneWidget);
        store.signOut();
        await tester.pumpAndSettle();
        expect(find.text('Alex Tan'), findsNothing);
        expect(find.text('Reward points'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('search resets pagination and realtime keeps the current query', (
    tester,
  ) async {
    final store = await open(tester);
    expect(
      find.text('Search bin code, location name or address'),
      findsOneWidget,
    );
    store.more = true;
    await tester.tap(find.byTooltip('Refresh Smart Bin data'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Next'));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(store.calls.last.$4, 25);
    await tester.enterText(find.byType(TextField), 'Segamat');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(store.calls.last.$2, 'Segamat');
    expect(store.calls.last.$4, 0);
    store.events.add(null);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(store.calls.last.$2, 'Segamat');
  });
  testWidgets('background refresh retains cards and avoids a spinner', (
    tester,
  ) async {
    final store = await open(tester);
    store.pending = Completer<SmartBinAdminResult>();
    store.events.add(null);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Community Hall'), findsOneWidget);
    expect(find.byType(AppLoadingIndicator), findsNothing);
    store.pending!.complete(
      const SmartBinAdminResult(rows: [], hasMore: false),
    );
    await tester.pumpAndSettle();
  });
  testWidgets('15-second connection refresh is also seamless', (tester) async {
    final store = await open(tester);
    final before = store.calls.length;
    store.pending = Completer<SmartBinAdminResult>();
    await tester.pump(const Duration(seconds: 15));
    expect(store.calls.length, before + 1);
    expect(find.text('Community Hall'), findsOneWidget);
    expect(find.byType(AppLoadingIndicator), findsNothing);
    store.pending!.complete(
      const SmartBinAdminResult(rows: [], hasMore: false),
    );
    await tester.pumpAndSettle();
  });
  testWidgets('sign-out masks an already open detail dialog', (tester) async {
    final store = await open(tester, activity: true);
    await tester.tap(find.text('SB-JHR-001'));
    await tester.pumpAndSettle();
    expect(find.text(customerId), findsOneWidget);
    store.signOut();
    await tester.pumpAndSettle();
    expect(find.text(customerId), findsNothing);
    expect(find.textContaining('Administrator access changed'), findsOneWidget);
  });
  testWidgets(
    'combined bin editor saves metadata and the single-status disable with snapshot',
    (tester) async {
      final store = await open(tester);
      await tester.tap(find.byTooltip('Edit bin'));
      await tester.pumpAndSettle();
      expect(
        find.text('A connected ESP32 is required to enable this bin.'),
        findsOneWidget,
      );
      expect(find.textContaining('recent update'), findsNothing);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byType(TextFormField).first,
                matching: find.byType(TextField),
              ),
            )
            .readOnly,
        isTrue,
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'Updated hall');
      await tester.ensureVisible(find.byType(SwitchListTile));
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.writes.single['code'], 'SB-JHR-001');
      expect(store.writes.single['accepting'], false);
      expect(store.writes.single['name'], 'Updated hall');
      expect(store.writes.single['expected'], isNotNull);
      expect(find.text('Updated successfully!'), findsOneWidget);
    },
  );
  testWidgets(
    'one form registers a bin and validates its location coordinates',
    (tester) async {
      final store = await open(tester, narrow: true);
      expect(find.text('Locations'), findsNothing);
      await tester.tap(find.text('Add bin'));
      await tester.pumpAndSettle();
      expect(find.text('Choose location'), findsNothing);
      final inputs = find.byType(TextFormField);
      expect(inputs, findsNWidgets(4));
      expect(find.text('Permanent bin code'), findsNothing);
      for (final entry in <int, String>{
        0: 'New hall',
        1: 'New address',
        2: '91',
        3: '102.8',
      }.entries) {
        await tester.ensureVisible(inputs.at(entry.key));
        await tester.enterText(inputs.at(entry.key), entry.value);
      }
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.writes, isEmpty);
      expect(find.textContaining('Enter a number from'), findsOneWidget);
      await tester.ensureVisible(inputs.at(2));
      await tester.enterText(inputs.at(2), '2.5');
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.writes.single['code'], 'SB-0001');
      expect(store.writes.single['latitude'], 2.5);
      expect(store.writes.single['address'], 'New address');
      expect(store.writes.single['accepting'], false);
      expect(find.text('Added successfully!'), findsOneWidget);
      expect(find.textContaining('Bin code: SB-0001'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'an uncertain create freezes its details and retries the same request',
    (tester) async {
      final store = await open(tester);
      await tester.tap(find.text('Add bin'));
      await tester.pumpAndSettle();
      final inputs = find.byType(TextFormField);
      for (final entry in <int, String>{
        0: 'New hall',
        1: 'New address',
        2: '2.6',
        3: '102.9',
      }.entries) {
        await tester.ensureVisible(inputs.at(entry.key));
        await tester.enterText(inputs.at(entry.key), entry.value);
      }
      store.error = TimeoutException('Local uncertain response');
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.writes, isEmpty);
      expect(tester.widget<TextFormField>(inputs.first).enabled, isFalse);
      expect(
        tester.widget<TextFormField>(inputs.first).controller!.text,
        'New hall',
      );
      store.error = null;
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.writes.single['code'], 'SB-0001');
      expect(store.registrations, hasLength(2));
      expect(store.registrations.toSet(), hasLength(1));
    },
  );
  testWidgets('a backend failure leaves editor open and shows an error', (
    tester,
  ) async {
    final store = await open(tester);
    await tester.tap(find.byTooltip('Edit bin'));
    await tester.pumpAndSettle();
    store.error = const SmartBinAdminException(
      'Editing backend not installed.',
    );
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(store.writes, isEmpty);
    expect(find.text('Editing backend not installed.'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
  });

  testWidgets(
    'a rejected registration unlocks location details for correction',
    (tester) async {
      final store = await open(tester);
      await tester.tap(find.text('Add bin'));
      await tester.pumpAndSettle();
      final inputs = find.byType(TextFormField);
      for (final entry in <int, String>{
        0: 'New hall',
        1: 'New address',
        2: '2.6',
        3: '102.9',
      }.entries) {
        await tester.ensureVisible(inputs.at(entry.key));
        await tester.enterText(inputs.at(entry.key), entry.value);
      }
      store.error = const PostgrestException(
        message: 'Duplicate address',
        code: '23505',
      );
      await tester.ensureVisible(find.text('Save'));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextFormField>(inputs.first).enabled, isTrue);
      expect(find.text('Permanent bin code'), findsNothing);
      expect(store.writes, isEmpty);
    },
  );
  for (final (width, height, scale) in [
    (1280.0, 600.0, 1.0),
    (390.0, 600.0, 1.0),
    (320.0, 640.0, 1.3),
  ]) {
    testWidgets(
      'save rejection is revealed automatically at width $width and text scale $scale',
      (tester) async {
        final store = await open(tester);
        await tester.tap(find.byTooltip('Edit bin'));
        await tester.pumpAndSettle();
        await tester.binding.setSurfaceSize(Size(width, height));
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        store.error = const PostgrestException(
          message: 'Connect the ESP32 before enabling this bin.',
          code: '22023',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();
        final error = find.text(
          'No ESP32 connection. Connect the ESP32, then try enabling this bin again.',
        );
        expect(error, findsOneWidget);
        final errorRect = tester.getRect(error);
        final viewport =
            RenderAbstractViewport.of(tester.renderObject(error)) as RenderBox;
        final viewportRect =
            viewport.localToGlobal(Offset.zero) & viewport.size;
        expect(errorRect.top, greaterThanOrEqualTo(viewportRect.top));
        expect(errorRect.bottom, lessThanOrEqualTo(viewportRect.bottom + .01));
        expect(error.hitTestable(), findsOneWidget);
        expect(find.text('Edit Smart Bin'), findsOneWidget);
        expect(
          tester
              .widget<TextFormField>(find.byType(TextFormField).at(1))
              .controller!
              .text,
          'Community Hall',
        );
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'archive requires confirmation and cancellation changes nothing',
    (tester) async {
      final store = await open(tester);
      await tester.tap(find.byTooltip('Bin actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archive bin'));
      await tester.pumpAndSettle();
      expect(find.text('Archive bin?'), findsOneWidget);
      expect(
        find.textContaining('You can restore it later as Unavailable.'),
        findsOneWidget,
      );
      expect(store.removals, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.removals, isEmpty);
      expect(find.text('Archive bin?'), findsNothing);
    },
  );
  for (final delete in [false, true]) {
    testWidgets(
      '${delete ? 'delete' : 'archive'} confirmation refreshes the directory on success',
      (tester) async {
        final store = await open(tester);
        final action = delete ? 'Delete bin' : 'Archive bin';
        await tester.tap(find.byTooltip('Bin actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(
            FilledButton,
            delete ? 'Confirm delete' : 'Confirm archive',
          ),
        );
        await tester.pumpAndSettle();
        expect(store.removals, ['${delete ? 'delete' : 'archive'}:$binCode']);
        expect(
          find.text(delete ? 'Smart Bin deleted.' : 'Smart Bin archived.'),
          findsOneWidget,
        );
        expect(
          find.text(
            delete ? 'Deleted successfully!' : 'Archived successfully!',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.text(
                  delete ? 'Smart Bin deleted.' : 'Smart Bin archived.',
                ),
              )
              .textAlign,
          TextAlign.center,
        );
        expect(find.text('$action?'), findsNothing);
        expect(find.text('Community Hall'), findsNothing);
      },
    );
  }
  testWidgets('used bin offers archive but no delete', (tester) async {
    await open(tester, canDelete: false);
    await tester.tap(find.byTooltip('Bin actions'));
    await tester.pumpAndSettle();
    expect(find.text('Archive bin'), findsOneWidget);
    expect(find.text('Delete bin'), findsNothing);
  });
  testWidgets(
    'missing lifecycle backend preserves edit without unsafe actions',
    (tester) async {
      await open(tester, lifecycleAvailable: false);
      expect(find.byTooltip('Edit bin'), findsOneWidget);
      expect(find.byTooltip('Bin actions'), findsNothing);
      expect(find.textContaining('after the database update'), findsOneWidget);
    },
  );
  testWidgets('archived bins remain readable and offer no edit or removal', (
    tester,
  ) async {
    final store = await open(tester);
    store.archived = true;
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archived').last);
    await tester.pumpAndSettle();
    expect(store.calls.last.$3, 'archived');
    expect(find.text('Community Hall'), findsOneWidget);
    expect(find.byTooltip('Edit bin'), findsNothing);
    await tester.tap(find.byTooltip('Bin actions'));
    await tester.pumpAndSettle();
    expect(find.text('Restore bin'), findsOneWidget);
    expect(find.text('Archive bin'), findsNothing);
    expect(find.text('Delete bin'), findsNothing);
    expect(find.textContaining('History preserved'), findsNothing);
  });
  Future<MemorySmartBinAdminStore> openArchived(WidgetTester tester) async {
    final store = await open(tester);
    store.archived = true;
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archived').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Bin actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore bin'));
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets(
    'delete confirmation stays short and explains deletion is permanent',
    (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Bin actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete bin'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Permanently delete this bin?'),
        findsOneWidget,
      );
      expect(find.textContaining('unused'), findsNothing);
      expect(find.textContaining('This cannot be undone.'), findsOneWidget);
    },
  );
  testWidgets(
    'restore confirmation explains Unavailable and leaves revoked credentials unchanged',
    (tester) async {
      final store = await openArchived(tester);
      expect(find.text('Restore bin?'), findsOneWidget);
      expect(
        find.textContaining('Old ESP32 access stays revoked.'),
        findsOneWidget,
      );
      expect(find.textContaining('as Unavailable?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.removals, isEmpty);
    },
  );
  testWidgets(
    'confirmed restore refreshes the same archived filter and shows accurate success',
    (tester) async {
      final store = await openArchived(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm restore'));
      await tester.pumpAndSettle();
      expect(store.removals, ['restore:$binCode']);
      expect(store.calls.last.$3, 'archived');
      expect(find.text('Restored successfully!'), findsOneWidget);
      expect(find.text('Unavailable'), findsOneWidget);
      final status = tester.widget<Text>(find.text('Unavailable'));
      expect(status.style!.fontWeight, FontWeight.w700);
      expect(status.style!.color, AppTheme.light.extension<AppPalette>()!.red);
      expect(find.text('Restore bin?'), findsNothing);
    },
  );
  testWidgets('restore missing backend keeps confirmation open and shows error', (
    tester,
  ) async {
    final store = await openArchived(tester);
    store.error = const SmartBinAdminException(
      'Restore is not available yet. The database update needs to be approved and installed.',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm restore'));
    await tester.pumpAndSettle();
    expect(find.text('Restore bin?'), findsOneWidget);
    expect(find.text('Could not restore'), findsOneWidget);
    expect(
      find.textContaining('Restore is not available yet.').hitTestable(),
      findsOneWidget,
    );
    expect(find.byKey(const Key('bin-restored-notice')), findsNothing);
  });
  testWidgets(
    'pending restore prevents duplicate submission and hides success after account change',
    (tester) async {
      final store = await openArchived(tester);
      store.removalPending = Completer<void>();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm restore'));
      await tester.pump();
      expect(store.removals, ['restore:$binCode']);
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('dialog-cancel')))
            .onPressed,
        isNull,
      );
      store.signOut();
      store.removalPending!.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('bin-restored-notice')), findsNothing);
      expect(find.textContaining('Your account changed.'), findsOneWidget);
    },
  );
  testWidgets(
    'a changed eligibility rejection stays visible without claiming success',
    (tester) async {
      final store = await open(tester, narrow: true);
      await tester.ensureVisible(find.byTooltip('Bin actions'));
      await tester.tap(find.byTooltip('Bin actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete bin'));
      await tester.pumpAndSettle();
      store.error = const PostgrestException(
        message:
            'This bin has linked records and cannot be deleted. Archive it instead.',
        code: '55000',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete bin?'), findsOneWidget);
      expect(find.text('Could not delete'), findsOneWidget);
      expect(
        find.textContaining('Archive it instead.').hitTestable(),
        findsOneWidget,
      );
      expect(find.text('Smart Bin deleted.'), findsNothing);
    },
  );
  testWidgets('account change blocks an open archive confirmation', (
    tester,
  ) async {
    final store = await open(tester);
    await tester.tap(find.byTooltip('Bin actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive bin'));
    await tester.pumpAndSettle();
    store.signOut();
    await tester.pumpAndSettle();
    expect(find.textContaining('Your account changed.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirm archive'),
          )
          .onPressed,
      isNull,
    );
    expect(store.removals, isEmpty);
  });
  testWidgets(
    'pending archive prevents repeated requests and suppresses success after sign-out',
    (tester) async {
      final store = await open(tester);
      store.removalPending = Completer<void>();
      await tester.tap(find.byTooltip('Bin actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archive bin'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm archive'));
      await tester.pump();
      expect(store.removals, hasLength(1));
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('dialog-cancel')))
            .onPressed,
        isNull,
      );
      store.signOut();
      store.removalPending!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Smart Bin archived.'), findsNothing);
      expect(find.textContaining('Your account changed.'), findsOneWidget);
    },
  );
  testWidgets(
    'All displays current and archived bins with the appropriate actions',
    (tester) async {
      final store = await open(tester);
      store.rowsOverride = [
        DisposalBin.fromMap(binRow(store.now)),
        DisposalBin.fromMap({
          ...binRow(store.now),
          'bin_code': 'ARCHIVED-TEST',
          'location_name': 'Archived hall',
          'status': 'unavailable',
          'archived_at': store.now.toIso8601String(),
        }),
      ];
      store.events.add(null);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(store.calls.last.$3, 'all');
      expect(find.text('Community Hall'), findsOneWidget);
      expect(find.text('Archived hall'), findsOneWidget);
      expect(find.byTooltip('Edit bin'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Bin actions').last);
      await tester.tap(find.byTooltip('Bin actions').last);
      await tester.pumpAndSettle();
      expect(find.text('Restore bin'), findsOneWidget);
      expect(find.text('Archive bin'), findsNothing);
      expect(find.text('Delete bin'), findsNothing);
    },
  );
  for (final restore in [false, true]) {
    testWidgets(
      'cancelling ${restore ? 'restore' : 'delete'} sends no request',
      (tester) async {
        final store = restore ? await openArchived(tester) : await open(tester);
        if (!restore) {
          await tester.tap(find.byTooltip('Bin actions'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Delete bin'));
          await tester.pumpAndSettle();
        }
        final action = restore ? 'Restore bin' : 'Delete bin';
        expect(store.removals, isEmpty);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('$action?'), findsNothing);
        expect(store.removals, isEmpty);
      },
    );
  }
  testWidgets(
    'sort menu offers alphabetical location order without bin code options',
    (tester) async {
      final store = await open(tester);
      expect(store.sortCalls.last, 'name_asc');
      expect(find.text('Alphabetical (A–Z)'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>).last);
      await tester.pumpAndSettle();
      expect(find.text('Bin code: A–Z'), findsNothing);
      expect(find.text('Bin code: Z–A'), findsNothing);
      expect(find.text('Location: A–Z'), findsNothing);
      await tester.tap(find.text('Alphabetical (Z–A)').last);
      await tester.pumpAndSettle();
      expect(store.sortCalls.last, 'name_desc');
      expect(find.text('Alphabetical (Z–A)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'sorting uses selected order and preserves the current search and status',
    (tester) async {
      final store = await open(tester);
      await tester.enterText(find.byType(TextField), 'Hall');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Archived').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fill level: high to low').last);
      await tester.pumpAndSettle();
      expect(store.sortCalls.last, 'fill_desc');
      expect(store.calls.last.$2, 'Hall');
      expect(store.calls.last.$3, 'archived');
      expect(store.calls.last.$4, 0);
      expect(find.text('Fill level: high to low'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('account change disables an open editor', (tester) async {
    final store = await open(tester);
    await tester.tap(find.byTooltip('Edit bin'));
    await tester.pumpAndSettle();
    store.signOut();
    await tester.pumpAndSettle();
    expect(find.byType(TextFormField), findsNothing);
    expect(find.textContaining('Your account changed'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNull,
    );
    expect(store.writes, isEmpty);
  });
}
