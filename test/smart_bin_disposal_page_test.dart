import 'dart:async';

import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/screens/customer/dispose_page.dart';
import 'package:ecocycle/src/services/handover_qr.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/qr_code_view.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:ecocycle/src/widgets/disposal_presentation.dart';
import 'package:ecocycle/src/widgets/disposal_record_card.dart';
import 'package:ecocycle/src/widgets/smart_bin_station_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/smart_bin_fixtures.dart';
import 'handover_qr_test.dart' show qrPhoto;

void main() {
  late MemoryDisposalStore store;
  setUp(() {
    store = MemoryDisposalStore(DateTime.now().toUtc());
  });
  tearDown(() async {
    await store.close();
  });

  Future<void> open(
    WidgetTester tester, {
    ThemeData? theme,
    double textScale = 1,
    ValueNotifier<bool>? active,
    VoidCallback? onViewRewards,
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: active == null
              ? DisposePage(
                  store: store,
                  onViewRewards: onViewRewards,
                )
              : ValueListenableBuilder<bool>(
                  valueListenable: active,
                  builder: (_, shown, _) => DisposePage(
                    store: store,
                    active: shown,
                    onViewRewards: onViewRewards,
                  ),
                ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 650));
    }
  }

  for (final dark in [false, true]) {
    testWidgets(
      'phone disposal history expands in place in ${dark ? "dark" : "light"} mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 800);
        addTearDown(tester.view.reset);
        store.records = List.generate(
          6,
          (i) => SmartBinDisposal.fromMap({
            ...disposalRow(store.time.subtract(Duration(minutes: i))),
            'disposal_id': 'record-$i',
            'item_type': i == 0 ? 'usb_cable' : 'phone_charger',
            'disposal_status': 'accepted',
            'awarded_points': i == 0 ? 20 : 0,
            'reversed_points': 0,
          }),
        );
        await open(
          tester,
          theme: dark ? AppTheme.dark : AppTheme.light,
          textScale: 1.3,
        );
        await tester.scrollUntilVisible(
          find.text('View all').hitTestable(),
          240,
          scrollable: find.byType(Scrollable).first,
        );
        final cards = find.byType(DisposalHistoryCard);
        expect(cards, findsNWidgets(3));
        expect(find.text('+20 points'), findsOneWidget);
        expect(find.text('No points awarded'), findsWidgets);
        expect(find.byKey(const ValueKey('record-2')), findsOneWidget);
        expect(find.byKey(const ValueKey('record-3')), findsNothing);
        for (final label in ['View all', 'Show less']) {
          final button = find.text(label);
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(cards, findsNWidgets(label == 'View all' ? 6 : 3));
        }
        expect(store.stationActions, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  Future<void> selectBin(WidgetTester tester) async {
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Community Hall'));
    await tester.pumpAndSettle();
  }

  Future<void> selectAndCreate(WidgetTester tester) async {
    await selectBin(tester);
    await tester.scrollUntilVisible(
      find.text('Generate QR').hitTestable(),
      160,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Generate QR'));
    await tester.pumpAndSettle();
  }

  Future<void> enlarge(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Enlarge QR code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enlarge QR code'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close enlarged QR code'), findsOneWidget);
  }

  Future<void> dismissResult(WidgetTester tester, String title) async {
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text(title)),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Got it')),
    );
    await tester.pumpAndSettle();
  }

  void expectFreshDraft(WidgetTester tester) {
    expect(
      tester
          .widget<Semantics>(find.byKey(const ValueKey('disposal-step-0')))
          .properties
          .selected,
      isTrue,
    );
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .initialValue,
      isNull,
    );
    expect(find.text('Dispose another item'), findsNothing);
    expect(find.text('+100 points'), findsNothing);
    expect(find.textContaining('Session bin:'), findsNothing);
    for (final chip in tester.widgetList<ChoiceChip>(find.byType(ChoiceChip))) {
      expect(chip.selected, isFalse);
    }
  }

  Future<void> openHistoryDetails(WidgetTester tester) async {
    final entry = find.byType(DisposalHistoryCard).first;
    await tester.scrollUntilVisible(entry.hitTestable(), 200);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('Disposal details'), findsOneWidget);
  }

  testWidgets(
    'enlarged QR fills the phone and returns to this session on scan',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await open(tester);
      final binTick = find.descendant(
        of: find.bySemanticsLabel('Step 1. Choose your Smart Bin'),
        matching: find.byIcon(Icons.check_circle_outline),
      );
      expect(binTick, findsNothing);
      await selectAndCreate(tester);
      expect(binTick, findsOneWidget);
      final qrBounds = tester.getRect(find.byType(QrCodeView));
      final zoomIcon = tester.getRect(find.byIcon(Icons.zoom_in_rounded));
      expect(zoomIcon.top, greaterThanOrEqualTo(qrBounds.bottom));
      expect(zoomIcon.center.dx, greaterThan(qrBounds.center.dx));
      final refresh = find.widgetWithText(FilledButton, 'Refresh QR');
      final cancel = find.widgetWithText(OutlinedButton, 'Cancel QR');
      expect(
        tester.getTopLeft(cancel).dy - tester.getBottomLeft(refresh).dy,
        greaterThanOrEqualTo(12),
      );
      await enlarge(tester);
      final enlarged = tester.widget<QrCodeView>(find.byType(QrCodeView));
      expect(enlarged.data, qrPayload);
      expect(enlarged.size, greaterThan(360));
      await tester.tap(find.byTooltip('Close enlarged QR code'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<QrCodeView>(find.byType(QrCodeView)).size,
        lessThan(enlarged.size),
      );

      await Scrollable.ensureVisible(
        tester.element(find.byType(QrCodeView)),
        alignment: .5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(QrCodeView));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close enlarged QR code'), findsOneWidget);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      store.events.add(null);
      await tester.pumpAndSettle();
      expect(find.byType(QrCodeView), findsNothing);
      expect(find.byTooltip('Close enlarged QR code'), findsNothing);
      final preview = find.byIcon(Icons.qr_code_2_rounded);
      final previewTick = find.byIcon(Icons.check_rounded);
      expect(preview, findsOneWidget);
      expect(previewTick, findsOneWidget);
      expect(tester.getCenter(previewTick), tester.getCenter(preview));
      final scan = find.bySemanticsLabel('Step 2. QR scanned successfully');
      final deposit = find.bySemanticsLabel('Step 3. Deposit your item');
      expect(scan, findsOneWidget);
      expect(deposit, findsOneWidget);
      expect(
        tester.getBottomLeft(scan).dy,
        lessThan(tester.getTopLeft(deposit).dy),
      );
      expect(
        find.descendant(
          of: scan,
          matching: find.byIcon(Icons.check_circle_outline),
        ),
        findsOneWidget,
      );
      expect(find.text('Take item photo'), findsOneWidget);
      expect(store.createCount, 1);
    },
  );

  for (final change in [
    'expired',
    'expired at the scanner',
    'replaced',
    'sign out',
    'background',
    'leave tab',
    'deadline',
    'dispose',
  ]) {
    testWidgets('enlarged QR is dismissed on $change', (tester) async {
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      await open(tester, active: active);
      await selectAndCreate(tester);
      await enlarge(tester);
      switch (change) {
        case 'expired':
        case 'expired at the scanner':
          store.session = DisposalQrSession.fromMap({
            ...sessionRow(store.time),
            if (change == 'expired at the scanner') ...{
              'session_status': 'expired',
              'closed_at': store.time.toIso8601String(),
              'failure_reason': 'expired',
            },
            'expired_at': store.time
                .subtract(const Duration(seconds: 1))
                .toIso8601String(),
          });
          store.events.add(null);
        case 'replaced':
          store.session = DisposalQrSession.fromMap({
            ...sessionRow(store.time),
            'qr_session_id': 'a-new-session',
          });
          store.events.add(null);
        case 'sign out':
          store.signOut();
        case 'background':
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
        case 'deadline':
          await tester.pump(const Duration(minutes: 2));
        case 'dispose':
          await tester.pumpWidget(const SizedBox());
        case 'leave tab':
          active.value = false;
      }
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close enlarged QR code'), findsNothing);
      expect(find.byType(QrCodeView), findsNothing);
      if (change == 'expired' || change == 'expired at the scanner') {
        expect(find.text('QR expired'), findsOneWidget);
        expect(find.text('Tap Refresh QR to get a new code.'), findsOneWidget);
        expect(find.text('Cancel QR'), findsNothing);
        if (change == 'expired at the scanner') {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pumpAndSettle();
          store.scannedRejectedQrIds.add(sessionId);
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pumpAndSettle();
          expect(find.text('Expired QR scanned'), findsOneWidget);
          expect(
            find.textContaining('The bin rejected this expired code.'),
            findsOneWidget,
          );
        }
        final refresh = find.widgetWithText(FilledButton, 'Refresh QR');
        await tester.ensureVisible(refresh);
        await tester.pumpAndSettle();
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        expect(find.byType(QrCodeView), findsOneWidget);
        expect(find.text('QR expired'), findsNothing);
        expect(find.text('Expired QR scanned'), findsNothing);
      }
      if (change == 'background') {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Close enlarged QR code'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'automatic scan recognizes an item and ties the tray to the current photo',
    (tester) async {
      tester.view.physicalSize = const Size(720, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used', category: null),
      );
      store.station = const DisposalStationState(
        StationStage.intakeOpening,
        intakeEnabled: true,
      );
      await open(tester, settle: false);
      expect(
        find.bySemanticsLabel('Step 3. Deposit your item'),
        findsOneWidget,
      );
      expect(find.text('Opening the deposit door…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        find.text('Wait until the door stops moving before reaching in.'),
        findsOneWidget,
      );
      expect(find.text('Close door & scan'), findsNothing);
      expect(store.stationActions, isEmpty);

      final photo = img.encodeJpg(img.Image(width: 36, height: 24));
      final context = tester.element(find.byType(DisposePage));
      await tester.runAsync(() => precacheImage(MemoryImage(photo), context));
      Future<void> report(
        StationStage stage, {
        String? captureId,
        DisposalItemCategory? detectedItem,
        bool trayEmpty = false,
        bool itemVisible = false,
        bool settle = true,
      }) async {
        store.station = DisposalStationState(
          stage,
          intakeEnabled: true,
          captureId: captureId,
          photo: captureId == null ? null : photo,
          detectedItem: detectedItem,
          trayEmpty: trayEmpty,
          itemVisible: itemVisible,
        );
        await tester.pump(const Duration(seconds: 2));
        if (settle) await tester.pumpAndSettle();
      }

      const adjust = 'Open door to adjust or remove item';
      store.station = const DisposalStationState(
        StationStage.intakeOpen,
        intakeEnabled: true,
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final closeAndScan = find.text('Close door & scan');
      final confirmScan = find.text('Confirm close & scan');
      await tester.tap(closeAndScan);
      await tester.pumpAndSettle();
      expect(find.text('Close the door and scan?'), findsOneWidget);
      final confirmButton = find.widgetWithText(
        FilledButton,
        'Confirm close & scan',
      );
      final cancelButton = find.byKey(const Key('dialog-cancel'));
      expect(tester.getSize(confirmButton).width, lessThan(600));
      expect(
        tester.getTopLeft(cancelButton).dy,
        greaterThan(tester.getBottomLeft(confirmButton).dy),
      );
      expect(
        find.textContaining('Take your hands out of the bin'),
        findsOneWidget,
      );
      expect(store.stationActions, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.stationActions, isEmpty);
      await tester.tap(closeAndScan);
      await tester.pumpAndSettle();
      await tester.tap(confirmScan);
      await tester.pump();
      expect(find.text('Getting ready to scan…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text(adjust), findsNothing);
      store.station = const DisposalStationState(
        StationStage.capturing,
        intakeEnabled: true,
      );
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Scanning your item…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        find.text('Please wait while the bin identifies your item.'),
        findsOneWidget,
      );
      final empty = DisposalStationState.fromMap({
        'stage': 'item_uncertain',
        'detected_item': 'empty_tray',
      });
      final addItem = find.widgetWithText(FilledButton, 'Open door & add item');
      final noItem = find.text('No item detected');
      final addItemGuidance = find.textContaining(
        'Add one supported item if the tray is empty',
      );
      await report(empty.stage, captureId: 'empty', trayEmpty: empty.trayEmpty);
      expect(noItem, findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(addItemGuidance, findsOneWidget);
      expect(addItem, findsOneWidget);
      expect(find.text('Retake photo'), findsNothing);
      expect(find.text('Deposit item'), findsNothing);
      final unverified = DisposalStationState.fromMap({
        'stage': 'item_uncertain',
        'detected_item': 'unverified_item',
      });
      await report(
        unverified.stage,
        captureId: 'unverified',
        itemVisible: unverified.itemVisible,
      );
      expect(find.text('Unsupported item detected'), findsOneWidget);
      expect(find.text('Deposit compartment'), findsNothing);
      expect(find.textContaining('Session bin:'), findsNothing);
      expect(
        find.text(
          'Open the door to reposition your item or remove it if it isn’t supported.',
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(FilledButton, adjust), findsOneWidget);
      expect(find.text('Retake photo'), findsNothing);
      expect(find.text('Deposit item'), findsNothing);
      await report(StationStage.itemUncertain, captureId: 'one');
      expect(noItem, findsOneWidget);
      expect(addItemGuidance, findsOneWidget);
      expect(addItem, findsOneWidget);
      expect(find.text('Deposit item'), findsNothing);
      expect(find.text('Retake photo'), findsNothing);
      await tester.tap(addItem);
      await tester.pump();
      expect(store.stationActions.last.kind, 'open_intake');
      await report(StationStage.intakeOpen);
      await tester.tap(closeAndScan);
      await tester.pumpAndSettle();
      await tester.tap(confirmScan);
      await tester.pump();
      await report(
        StationStage.itemMatched,
        captureId: 'two',
        detectedItem: DisposalItemCategory.mouse,
      );
      expect(find.text('Item recognized'), findsOneWidget);
      expect(find.text('Item: Computer mouse'), findsOneWidget);
      expect(find.text('Deposit item'), findsOneWidget);
      expect(find.text(adjust), findsNothing);
      final remove = find.widgetWithText(
        OutlinedButton,
        'Open door & remove item',
      );
      expect(remove, findsOneWidget);
      await tester.tap(remove);
      await tester.pump();
      expect(
        find.bySemanticsLabel('Item photographed on the bin tray'),
        findsNothing,
      );
      expect(find.text('Deposit item'), findsNothing);
      await report(StationStage.intakeOpen);
      expect(find.text('Deposit item'), findsNothing);
      await tester.tap(closeAndScan);
      await tester.pumpAndSettle();
      await tester.tap(confirmScan);
      await tester.pump();
      await report(
        StationStage.itemMatched,
        captureId: 'three',
        detectedItem: DisposalItemCategory.charger,
      );
      expect(find.text('Item: Phone charger'), findsOneWidget);
      final depositPrompt = find.byType(AlertDialog);
      final confirmDeposit = find.widgetWithText(FilledButton, 'Confirm deposit');
      await tester.tap(find.text('Deposit item'));
      await tester.pumpAndSettle();
      expect(find.text('Deposit this item?'), findsOneWidget);
      expect(
        find.descendant(of: depositPrompt, matching: find.text('Phone charger')),
        findsOneWidget,
      );
      expect(store.stationActions, hasLength(5));
      await tester.tap(
        find.descendant(
          of: depositPrompt,
          matching: find.widgetWithText(OutlinedButton, 'Cancel'),
        ),
      );
      await tester.pumpAndSettle();
      expect(confirmDeposit, findsNothing);
      expect(store.stationActions, hasLength(5));

      await tester.tap(find.text('Deposit item'));
      await tester.pumpAndSettle();
      expect(store.stationActions, hasLength(5));
      await tester.tap(confirmDeposit);
      await tester.pump();
      expect(store.stationActions.map((a) => a.kind), [
        'capture',
        'open_intake',
        'capture',
        'open_intake',
        'capture',
        'open_tray',
      ]);
      expect(store.stationActions.last.captureId, 'three');
      expect(find.text(adjust), findsNothing);
      expect(find.text('End this disposal'), findsNothing);
      expect(find.text('Starting your deposit…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await report(StationStage.trayOpening, settle: false);
      expect(find.text('Depositing your item…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text(adjust), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'warns about expiry and asks for removal before closing a timed-out attempt',
    (tester) async {
      tester.view.physicalSize = const Size(720, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final verifiedAt = DateTime.now().subtract(
        const Duration(minutes: 4, seconds: 40),
      );
      store.session = DisposalQrSession.fromMap(
        sessionRow(verifiedAt, status: 'used'),
      );
      store.station = const DisposalStationState(
        StationStage.intakeOpen,
        intakeEnabled: true,
      );
      await open(tester);
      expect(find.text('Disposal time is running out'), findsOneWidget);
      final notice = find.byKey(const Key('app-notice'));
      final icon = find.descendant(
        of: notice,
        matching: find.byIcon(Icons.schedule_outlined),
      );
      final surface = find.descendant(
        of: notice,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.type == MaterialType.card,
        ),
      );
      expect(tester.getSize(surface).width, lessThanOrEqualTo(400));
      final colors = tester.element(icon).colors;
      final dismiss = find.byKey(const Key('notice-dismiss'));
      expect(tester.widget<Icon>(icon).color, colors.amber);
      final button = tester.widget<FilledButton>(dismiss);
      final buttonTheme = Theme.of(tester.element(dismiss)).filledButtonTheme;
      expect(button.style?.backgroundColor, isNull);
      expect(buttonTheme.style?.backgroundColor?.resolve({}), colors.green);
      expect(
        tester.widget<CircleAvatar>(find.descendant(
          of: notice,
          matching: find.byType(CircleAvatar),
        )).backgroundColor,
        colors.amberSoft,
      );
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      store.session = DisposalQrSession.fromMap({
        ...sessionRow(verifiedAt, status: 'used'),
        'closed_at': DateTime.now().toIso8601String(),
        'failure_reason': 'no_disposal_event',
      });
      store.station = const DisposalStationState(
        StationStage.timeoutEnd,
        intakeEnabled: true,
      );
      store.recoveries = [
        TrayRecovery.fromMap({
          'qr_session_id': sessionId,
          'bin_code': binCode,
          'created_at': verifiedAt.toIso8601String(),
          'stage': 'timeout_end',
        }),
      ];
      store.events.add(null);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Disposal time is up'), findsOneWidget);
      tester.view.physicalSize = const Size(320, 650);
      await tester.pumpAndSettle();
      final recognized = find.descendant(
        of: notice,
        matching: find.text('If your item was recognized'),
      );
      final unrecognized = find.descendant(
        of: notice,
        matching: find.text('If your item wasn’t recognized'),
      );
      expect(recognized.hitTestable(), findsOneWidget);
      expect(unrecognized.hitTestable(), findsOneWidget);
      for (final option in [recognized, unrecognized]) {
        final box = tester
            .element(option)
            .findAncestorWidgetOfExactType<DecoratedBox>()!;
        expect((box.decoration as BoxDecoration).color, colors.field);
      }
      expect(
        tester.getTopLeft(unrecognized).dy,
        greaterThan(tester.getBottomLeft(recognized).dy),
      );
      expect(
        find.text('Tap Deposit item to finish.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Remove any item, then tap End this disposal.'),
        findsOneWidget,
      );
      expect(tester.widget<Icon>(icon).color, colors.red);
      expect(tester.widget<FilledButton>(dismiss).style?.backgroundColor, isNull);
      expect(dismiss.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await dismissResult(tester, 'Disposal time is up');
      tester.view.physicalSize = const Size(720, 2200);
      await tester.pumpAndSettle();

      store.records = [
        SmartBinDisposal.fromMap({
          ...disposalRow(store.time),
          'disposal_status': 'rejected',
          'qr_code_session': {'failure_reason': 'no_disposal_event'},
        }),
      ];
      store.events.add(null);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Disposal unsuccessful'), findsNothing);
      expect(find.text('Disposal time is up'), findsNothing);
      expect(find.text('Close door & scan'), findsNothing);
      expect(find.text('Generate QR'), findsNothing);
      expect(find.text('Unsuccessful'), findsOneWidget);
      expect(find.text('Session timed out'), findsOneWidget);
      expect(store.stationActions, isEmpty);
      await tester.tap(find.text('End this disposal'));
      await tester.pumpAndSettle();
      expect(find.textContaining('take it out first'), findsOneWidget);
      expect(store.stationActions, isEmpty);
      final close = store.pendingStationAction =
          Completer<DisposalStationState>();
      await tester.tap(find.text('Close door & end'));
      await tester.pump();
      expect(store.stationActions.single.kind, 'end_intake');
      store.station = const DisposalStationState(
        StationStage.timeoutClosing,
        intakeEnabled: true,
      );
      close.complete(store.station);
      store.pendingStationAction = null;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Closing the deposit door…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Disposal unsuccessful'), findsNothing);

      store.station = const DisposalStationState(StationStage.intakeEnded);
      store.recoveries = [];
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      final failureReason = find.descendant(
        of: notice,
        matching: find.text('Session timed out'),
      );
      expect(failureReason, findsOneWidget);
      final failurePanel = tester
          .element(failureReason)
          .findAncestorWidgetOfExactType<DecoratedBox>()!;
      expect((failurePanel.decoration as BoxDecoration).color, colors.redSoft);
      expect(
        find.text('You can start a new disposal if you’d like to try again.'),
        findsOneWidget,
      );
      final resultIcon = find.descendant(
        of: notice,
        matching: find.byIcon(Icons.error_outline),
      );
      expect(tester.widget<Icon>(resultIcon).color, colors.red);
      final dismissStyle = tester.widget<FilledButton>(dismiss).style;
      final dismissTheme = FilledButtonTheme.of(tester.element(dismiss)).style;
      final dismissColor =
          dismissStyle?.backgroundColor?.resolve({}) ??
          dismissTheme?.backgroundColor?.resolve({});
      expect(dismissColor, colors.green);
      await dismissResult(tester, 'Disposal unsuccessful');
      expectFreshDraft(tester);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the timer checks for the recovery action immediately', (
    tester,
  ) async {
    final timerRunning = ValueNotifier(true);
    addTearDown(timerRunning.dispose);
    store.station = const DisposalStationState(
      StationStage.intakeOpen,
      intakeEnabled: true,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ValueListenableBuilder<bool>(
        valueListenable: timerRunning,
        builder: (_, running, _) => SmartBinStationPanel(
          store: store,
          sessionId: sessionId,
          declaredCategory: null,
          active: true,
          windowOpen: running,
          allowCapture: running,
        ),
      )),
    ));
    await tester.pumpAndSettle();
    expect(store.stationReads, hasLength(1));
    final end = find.widgetWithText(OutlinedButton, 'End this disposal');
    final scan = find.widgetWithText(FilledButton, 'Close door & scan');
    expect(scan, findsOneWidget);
    expect(tester.getBottomLeft(scan).dy, lessThan(tester.getTopLeft(end).dy));
    expect(
      tester.widget<OutlinedButton>(end).style?.side?.resolve({})?.color,
      tester.element(end).colors.green,
    );
    store.station = const DisposalStationState(
      StationStage.timeoutEnd,
      intakeEnabled: true,
    );

    timerRunning.value = false;
    await tester.pumpAndSettle();

    expect(store.stationReads, hasLength(2));
    expect(
      find.text(
        'Remove any item left on the tray, then tap End this disposal to close the door.',
      ),
      findsOneWidget,
    );
    final endAfterTimeout = find.widgetWithText(
      FilledButton,
      'End this disposal',
    );
    expect(tester.widget<FilledButton>(endAfterTimeout).onPressed, isNotNull);
    expect(end, findsNothing);
    expect(find.text('Close door & scan'), findsNothing);
    expect(store.stationActions, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('confirmed empty timeout ends with the door closed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final verifiedAt = DateTime.now().subtract(const Duration(minutes: 4));
    Map<String, dynamic> usedSession(DateTime time) => {
      ...sessionRow(time, status: 'used', category: null),
      'evidence_deadline': time.add(const Duration(minutes: 6)).toIso8601String(),
    };
    store.session = DisposalQrSession.fromMap(usedSession(verifiedAt));
    store.station = const DisposalStationState(
      StationStage.itemUncertain,
      intakeEnabled: true,
      captureId: 'empty',
      trayEmpty: true,
    );
    await open(tester);
    expect(find.text('Open door & add item'), findsOneWidget);

    final timedOut = usedSession(
      verifiedAt.subtract(const Duration(seconds: 70)),
    );
    store.session = DisposalQrSession.fromMap(timedOut);
    store.events.add(null);
    await tester.pump();
    await tester.pump();
    expect(find.text('Ending this disposal…'), findsOneWidget);
    expect(find.byKey(const Key('app-notice')), findsNothing);
    expect(find.text('Open door to retrieve item'), findsNothing);
    expect(find.text('Open door & add item'), findsNothing);

    store.station = const DisposalStationState(StationStage.expired);
    store.session = DisposalQrSession.fromMap({
      ...timedOut,
      'closed_at': store.time.toIso8601String(),
      'failure_reason': 'no_disposal_event',
    });
    store.records = [
      SmartBinDisposal.fromMap({
        ...disposalRow(store.time),
        'disposal_status': 'rejected',
        'qr_code_session': {'failure_reason': 'no_disposal_event'},
      }),
    ];
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Open door to retrieve item'), findsNothing);
    await dismissResult(tester, 'Disposal unsuccessful');
    expect(find.text('Session timed out'), findsOneWidget);
    expect(store.stationActions, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a closed timeout resets the steps and leaves its history entry', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final used = sessionRow(store.time, status: 'used');
    store.session = DisposalQrSession.fromMap(used);
    store.station = const DisposalStationState(
      StationStage.intakeOpen,
      intakeEnabled: true,
    );
    await open(tester);
    expect(find.text('QR scanned successfully'), findsOneWidget);
    expect(find.text('Generate QR'), findsNothing);

    store.station = const DisposalStationState(StationStage.expired);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Generate QR'), findsNothing);

    store.session = DisposalQrSession.fromMap({
      ...used,
      'closed_at': store.time.toIso8601String(),
      'failure_reason': 'no_disposal_event',
    });
    store.records = [
      SmartBinDisposal.fromMap({
        ...disposalRow(store.time),
        'disposal_status': 'rejected',
        'qr_code_session': {'failure_reason': 'no_disposal_event'},
      }),
    ];
    store.events.add(null);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(
      find.text('You can start a new disposal if you’d like to try again.'),
      findsOneWidget,
    );
    await dismissResult(tester, 'Disposal unsuccessful');
    expectFreshDraft(tester);
    expect(find.text('QR scanned successfully'), findsNothing);
    expect(find.text('Generate QR'), findsOneWidget);
    expect(find.text('Session timed out'), findsOneWidget);
    expect(store.stationActions, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'take-back waits for user confirmation and a successful close before resetting the form',
    (tester) async {
      tester.view.physicalSize = const Size(720, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      store.station = const DisposalStationState(
        StationStage.intakeOpenFailed,
        intakeEnabled: true,
      );
      await open(tester);
      await tester.tap(find.text('Retry opening door'));
      await tester.pump();
      store.station = const DisposalStationState(
        StationStage.intakeOpen,
        intakeEnabled: true,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('End this disposal'));
      await tester.pumpAndSettle();
      expect(find.text('End this disposal?'), findsOneWidget);
      expect(
        find.text(
          'If you left an item inside, take it out first. Then move your hands '
          'away from the door. When you confirm, the deposit door will close.',
        ),
        findsOneWidget,
      );
      expect(store.stationActions.map((a) => a.kind), ['open_intake']);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Cancel'),
        ),
      );
      await tester.pumpAndSettle();
      expect(store.stationActions.map((a) => a.kind), ['open_intake']);
      await tester.tap(find.text('End this disposal'));
      await tester.pumpAndSettle();
      final close = store.pendingStationAction =
          Completer<DisposalStationState>();
      await tester.tap(find.text('Close door & end'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Closing the deposit door…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      store.station = const DisposalStationState(
        StationStage.intakeEnding,
        intakeEnabled: true,
      );
      close.complete(store.station);
      store.pendingStationAction = null;
      await tester.pump();
      expect(find.text('Closing the deposit door…'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(store.stationActions.map((a) => a.kind), [
        'open_intake',
        'end_intake',
      ]);
      expect(find.text('Close door & scan'), findsNothing);
      store.station = const DisposalStationState(
        StationStage.intakeEndFailed,
        intakeEnabled: true,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('End this disposal'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Deposit item'), findsNothing);
      expect(store.records, isEmpty);
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(store.time, status: 'used'),
        'closed_at': store.time.toIso8601String(),
        'failure_reason': 'intake_ended',
      });
      store.records = [
        SmartBinDisposal.fromMap({
          ...disposalRow(store.time),
          'item_type': 'unclassified',
          'disposal_status': 'rejected',
          'qr_code_session': {'failure_reason': 'intake_ended'},
        }),
      ];
      store.station = const DisposalStationState(
        StationStage.intakeEnded,
        intakeEnabled: true,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expectFreshDraft(tester);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Cancelled by you'),
        ),
        findsOneWidget,
      );
      expect(
        find.text('This attempt is saved in Disposal history.'),
        findsOneWidget,
      );
      await dismissResult(tester, 'Disposal unsuccessful');
      expect(find.text('Disposal attempt'), findsOneWidget);
      expect(find.text('Cancelled by you'), findsOneWidget);
      expect(find.text('Unsuccessful'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('unreceived tray command can reopen for retrieval only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(720, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    store.session = DisposalQrSession.fromMap(
      sessionRow(store.time, status: 'used'),
    );
    store.station = const DisposalStationState(
      StationStage.trayNotReceived,
      intakeEnabled: true,
      canRetrieve: true,
    );
    await open(tester);
    expect(find.text('End this disposal'), findsNothing);
    await tester.tap(find.text('Open door to retrieve item'));
    await tester.pump();
    store.station = const DisposalStationState(
      StationStage.intakeOpen,
      intakeEnabled: true,
      retrievalOnly: true,
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Close door & scan'), findsNothing);
    expect(find.text('Retake photo'), findsNothing);
    expect(find.text('Deposit item'), findsNothing);
    expect(find.text('End this disposal'), findsOneWidget);
    expect(store.stationActions.map((a) => a.kind), ['open_intake']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'verified physical session captures, previews, then opens the tray once',
    (tester) async {
      tester.view.physicalSize = const Size(720, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      store.session = DisposalQrSession.fromMap(sessionRow(store.time));
      await open(tester);
      expect(find.text('Take item photo'), findsNothing);
      expect(store.stationReads, isEmpty);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      store.events.add(null);
      await tester.pumpAndSettle();
      const capture = 'Take item photo';
      expect(find.text('Deposit item'), findsNothing);
      final pending = store.pendingStationAction =
          Completer<DisposalStationState>();
      await tester.tap(find.text(capture));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, capture))
            .onPressed,
        isNull,
      );
      pending.complete(
        store.station = const DisposalStationState(
          StationStage.captureRequested,
        ),
      );
      store.pendingStationAction = null;
      await tester.pump();
      final photo = img.encodeJpg(img.Image(width: 32, height: 24));
      final ctx = tester.element(find.byType(DisposePage));
      await tester.runAsync(() async => precacheImage(MemoryImage(photo), ctx));
      store.station = DisposalStationState(
        StationStage.itemMismatch,
        photo: photo,
        captureId: 'first-capture',
        detectedItem: DisposalItemCategory.charger,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.textContaining('identified phone charger'), findsOneWidget);
      expect(find.text('Item doesn’t match your selection'), findsOneWidget);
      expect(find.text('Deposit item'), findsNothing);
      await tester.tap(find.text('Retake photo'));
      await tester.pump();
      expect(
        find.bySemanticsLabel('Item photographed on the bin tray'),
        findsNothing,
      );
      store.station = DisposalStationState(
        StationStage.itemUncertain,
        photo: photo,
        captureId: 'second-capture',
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Deposit item'), findsNothing);
      expect(find.text('Retake photo'), findsOneWidget);
      // A later capture from another client can arrive while this screen is
      // polling without photo bytes. The old preview must not enable the tray.
      store.station = DisposalStationState(
        StationStage.itemMatched,
        photo: photo,
        captureId: 'third-capture',
        detectedItem: DisposalItemCategory.mouse,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Deposit item'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Item photographed on the bin tray'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 2));
      expect(store.stationReads.last.photo, isFalse);
      await tester.tap(find.text('Deposit item'));
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(FilledButton, 'Confirm deposit');
      expect(confirm, findsOneWidget);
      // A newer recognition of the same item cannot use the previous consent.
      store.station = DisposalStationState(
        StationStage.itemMatched,
        photo: photo,
        captureId: 'fourth-capture',
        detectedItem: DisposalItemCategory.mouse,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(store.stationActions, hasLength(2));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deposit item'));
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pump();
      expect(store.stationActions.map((a) => a.kind), [
        'capture',
        'capture',
        'open_tray',
      ]);
      expect(store.stationActions.map((a) => a.request).toSet(), hasLength(3));
      expect(find.text('Deposit item'), findsNothing);
      store.station = DisposalStationState(
        StationStage.trayOpened,
        photo: photo,
        captureId: 'fourth-capture',
        detectedItem: DisposalItemCategory.mouse,
      );
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(store.time, status: 'used'),
        'closed_at': store.time.toIso8601String(),
      });
      store.events.add(null);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Dispose another item'), findsOneWidget);
      expect(find.text('Deposit item'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'mouse receipt is shown on completion and survives in history after a new visit',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 1500);
      addTearDown(tester.view.reset);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      await open(tester);
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(store.time, status: 'used'),
        'closed_at': store.time.toIso8601String(),
      });
      store.records = [
        SmartBinDisposal.fromMap({
          ...disposalRow(store.time),
          'item_type': 'computer_mouse',
          'disposal_status': 'accepted',
        }),
      ];
      store.station = const DisposalStationState(
        StationStage.mouseRewarded,
        points: 100,
        disposalId: disposalId,
        creditedBasis: 'demo_cycle',
      );
      store.events.add(null);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('app-notice')),
          matching: find.text('+100 points'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('tray completed its cycle'), findsOneWidget);
      expect(find.textContaining('confirmed the tray was empty'), findsNothing);
      expect(find.text('Deposit item'), findsNothing);
      expect(store.stationReads.last.photo, isFalse);
      await dismissResult(tester, 'Disposal successful');
      expectFreshDraft(tester);
      final receiptReadCount = store.stationReads.length;
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      expect(find.text('Choose your Smart Bin'), findsOneWidget);
      expect(find.text('+100 points'), findsNothing);
      final history = find.text('Computer mouse').last;
      await tester.ensureVisible(history);
      await tester.tap(history);
      await tester.pumpAndSettle();
      expect(find.text('Disposal details'), findsOneWidget);
      expect(find.text('+100 points'), findsOneWidget);
      expect(find.textContaining('tray completed its cycle'), findsOneWidget);
      expect(
        store.stationReads.skip(receiptReadCount).every((call) => !call.photo),
        isTrue,
      );
      expect(store.stationActions, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  void finishMouse() {
    store.session = DisposalQrSession.fromMap({
      ...sessionRow(store.time, status: 'used'),
      'closed_at': store.time.toIso8601String(),
    });
    store.records = [
      SmartBinDisposal.fromMap({
        ...disposalRow(store.time),
        'item_type': 'computer_mouse',
        'disposal_status': 'accepted',
      }),
    ];
    store.station = const DisposalStationState(
      StationStage.mouseRewarded,
      points: 100,
      disposalId: disposalId,
      creditedBasis: 'demo_cycle',
    );
  }

  testWidgets(
    'a cold start opens Choose bin and the old 100 points are still in history',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 1650);
      addTearDown(tester.view.reset);
      finishMouse();
      await open(tester);
      expectFreshDraft(tester);
      expect(find.text('Disposal successful'), findsNothing);
      await selectBin(tester);
      expect(find.text('+100 points'), findsNothing);
      expect(find.textContaining('Session bin:'), findsNothing);
      await openHistoryDetails(tester);
      expect(find.text('+100 points'), findsOneWidget);
      expect(find.textContaining('tray completed its cycle'), findsOneWidget);
      expect(find.textContaining('confirmed the tray was empty'), findsNothing);
      expect(store.stationActions, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final leave in ['acknowledging', 'switching tabs', 'backgrounding']) {
    testWidgets('live reward is shown once and resets after $leave', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      final narrow = leave == 'acknowledging';
      tester.view.physicalSize = Size(narrow ? 320 : 440, 1650);
      addTearDown(tester.view.reset);
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      store.station = const DisposalStationState(StationStage.trayOpening);
      await open(
        tester,
        active: active,
        onViewRewards: () => active.value = false,
        settle: false,
        textScale: narrow ? 1.4 : 1,
      );
      finishMouse();
      store.events.add(null);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Dispose another item'), findsOneWidget);
      final notice = find.byKey(const Key('app-notice'));
      final earned = find.descendant(
        of: notice,
        matching: find.text('+100 points'),
      );
      expect(earned.hitTestable(), findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(earned).didExceedMaxLines,
        isFalse,
      );
      final category = find.descendant(
        of: notice,
        matching: find.text('Computer mouse'),
      );
      expect(category.hitTestable(), findsOneWidget);
      expect(
        tester.widget<Text>(earned).style!.fontSize,
        lessThan(Theme.of(tester.element(earned)).textTheme.titleLarge!.fontSize!),
      );
      final rewards = find.descendant(
        of: notice,
        matching: find.text('View rewards'),
      );
      expect(rewards, findsOneWidget);
      final rewardsButton = find.ancestor(
        of: rewards,
        matching: find.byType(TextButton),
      );
      final gotIt = find.descendant(
        of: notice,
        matching: find.byKey(const Key('notice-dismiss')),
      );
      expect(
        tester.getTopRight(rewardsButton).dx,
        closeTo(tester.getTopRight(gotIt).dx, 1),
      );
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.text('Generate QR'), findsNothing);
      expect(find.byType(DisposalHistoryCard), findsOneWidget);
      expect(find.text('Your item was accepted.'), findsOneWidget);
      switch (leave) {
        case 'acknowledging':
          await dismissResult(tester, 'Disposal successful');
        case 'switching tabs':
          await tester.tap(rewards);
          await tester.pumpAndSettle();
          expect(active.value, isFalse);
          active.value = true;
        case 'backgrounding':
          await dismissResult(tester, 'Disposal successful');
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          await tester.pump();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
      }
      await tester.pumpAndSettle();
      expectFreshDraft(tester);
      await selectBin(tester);
      store.events.add(null);
      await tester.pumpAndSettle();
      expect(find.text('Disposal successful'), findsNothing);
      expect(find.textContaining('Session bin:'), findsNothing);
      expect(find.text('+100 points'), findsNothing);
      expect(store.createCount, 0);
      expect(store.cancelCount, 0);
      expect(store.records.single.disposalId, disposalId);
      expect(store.stationActions, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the success popup shows the station’s category without a reward', (
    tester,
  ) async {
    store.session = DisposalQrSession.fromMap(
      sessionRow(store.time, status: 'used', category: null),
    );
    store.station = const DisposalStationState(StationStage.trayOpening);
    await open(tester, settle: false);
    store.station = const DisposalStationState(
      StationStage.trayOpened,
      detectedItem: DisposalItemCategory.charger,
      points: 0,
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    final notice = find.byKey(const Key('app-notice'));
    expect(
      find.descendant(of: notice, matching: find.text('Phone charger')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: notice, matching: find.text('View rewards')),
      findsNothing,
    );
    await dismissResult(tester, 'Disposal successful');
  });

  testWidgets(
    'an unfinished charger resumes; its completed tray cycle has no points',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 1650);
      addTearDown(tester.view.reset);
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      final used = sessionRow(
        store.time,
        status: 'used',
        category: 'phone_charger',
      );
      store.session = DisposalQrSession.fromMap(used);
      store.station = const DisposalStationState(StationStage.trayOpening);
      await open(tester, active: active, settle: false);
      active.value = false;
      await tester.pumpAndSettle();
      active.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.textContaining('operating the tray'), findsOneWidget);
      expect(find.textContaining('Item for this QR:'), findsNothing);
      store.station = const DisposalStationState(StationStage.trayOpened);
      store.session = DisposalQrSession.fromMap({
        ...used,
        'closed_at': store.time.toIso8601String(),
      });
      store.events.add(null);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Dispose another item'), findsOneWidget);
      expect(find.text('+100 points'), findsNothing);
      expect(store.records, isEmpty);
      expect(store.stationActions, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      expectFreshDraft(tester);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a previously missing charger appears in history on refresh with its original date',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 1650);
      addTearDown(tester.view.reset);
      final visit = store.time.subtract(const Duration(hours: 1));
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(visit, status: 'used', category: 'phone_charger'),
        'closed_at': visit.toIso8601String(),
      });
      store.station = const DisposalStationState(StationStage.trayOpened);
      await open(tester);
      expect(find.byType(DisposalHistoryCard), findsNothing);
      store.records = [
        SmartBinDisposal.fromMap({
          ...disposalRow(visit),
          'item_type': 'phone_charger',
          'disposal_status': 'accepted',
          'verified_at': visit.toIso8601String(),
        }),
      ];
      store.events.add(null);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      final row = find.byType(DisposalHistoryCard);
      expect(
        find.descendant(of: row, matching: find.text('Phone charger')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text('Successful')),
        findsOneWidget,
      );
      expect(tester.widget<DisposalHistoryCard>(row).record.disposedAt, visit);
      expectFreshDraft(tester);
      await openHistoryDetails(tester);
      expect(find.text('Phone charger'), findsOneWidget);
      expect(find.text('Successful'), findsOneWidget);
      expect(find.text('+100 points'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a mouse completed while on another tab returns in history only',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 1650);
      addTearDown(tester.view.reset);
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      store.station = const DisposalStationState(StationStage.trayOpening);
      await open(tester, active: active, settle: false);
      active.value = false;
      await tester.pumpAndSettle();
      finishMouse();
      store.events.add(null);
      await tester.pumpAndSettle();
      active.value = true;
      await tester.pumpAndSettle();
      expectFreshDraft(tester);
      expect(find.text('Disposal successful'), findsNothing);
      expect(find.byType(DisposalHistoryCard), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'one supplemental photo stays on the original pending receipt; declined result shows the reason',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 1500);
      addTearDown(tester.view.reset);
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(store.time, status: 'used'),
        'closed_at': store.time.toIso8601String(),
      });
      store.records = [
        SmartBinDisposal.fromMap({
          ...disposalRow(store.time),
          'item_type': 'computer_mouse',
          'disposal_status': 'pending',
        }),
      ];
      store.station = const DisposalStationState(
        StationStage.mousePending,
        disposalId: disposalId,
        points: 0,
        canRecheck: true,
      );
      await open(tester);
      await openHistoryDetails(tester);
      final button = find.text('Take one more tray photo');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(store.mouseRechecks, [disposalId]);
      expect(
        find.textContaining('taking the additional tray photo'),
        findsOneWidget,
      );
      expect(button, findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(store.stationActions, isEmpty);
      store.station = const DisposalStationState(
        StationStage.mouseRejected,
        disposalId: disposalId,
        points: 0,
        reviewNote: 'Object visible after return.',
      );
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('Review declined'), findsOneWidget);
      expect(find.text('Object visible after return.'), findsOneWidget);
      expect(find.text('+100 points'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'stuck mouse creates a pending receipt with no displayed credit',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 1500);
      addTearDown(tester.view.reset);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      store.station = const DisposalStationState(StationStage.trayOpening);
      await open(tester, settle: false);
      expect(
        find.textContaining('tray. Please wait until it returns'),
        findsOneWidget,
      );
      expect(find.textContaining('+100'), findsNothing);
      store.station = const DisposalStationState(
        StationStage.mousePending,
        disposalId: disposalId,
        points: 0,
        pendingReason: 'object_present',
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Pending confirmation'), findsOneWidget);
      expect(find.textContaining('still saw an object'), findsOneWidget);
      expect(find.textContaining('+100'), findsNothing);
      expect(find.text('Deposit item'), findsNothing);
      expect(store.stationActions, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a lost capture response is retried only on tap with the original key',
    (tester) async {
      tester.view.physicalSize = const Size(720, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      await open(tester);
      final pending = store.pendingStationAction =
          Completer<DisposalStationState>();
      await tester.tap(find.text('Take item photo'));
      await tester.pump();
      pending.completeError(StateError('Response lost'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(find.textContaining('has not confirmed'), findsOneWidget);
      expect(store.stationActions, hasLength(1));
      store.pendingStationAction = null;
      await tester.tap(find.text('Take item photo'));
      await tester.pump();
      expect(store.stationActions, hasLength(2));
      expect(
        store.stationActions.first.request,
        store.stationActions.last.request,
      );
      expect(find.textContaining('has not confirmed'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  TrayRecovery recovery(String id, String stage) => TrayRecovery.fromMap({
    'qr_session_id': id,
    'bin_code': binCode,
    'declared_category': 'computer_mouse',
    'created_at': store.time.toIso8601String(),
    'stage': stage,
  });

  for (final failure in [null, 'tray_not_received_ended']) {
    testWidgets(
      'a cold start after an elapsed visit with no recovery opens Choose bin ($failure)',
      (tester) async {
        store.session = DisposalQrSession.fromMap({
          ...sessionRow(
            store.time.subtract(const Duration(hours: 1)),
            status: 'used',
          ),
          if (failure != null) ...{
            'failure_reason': failure,
            'closed_at': store.time.toIso8601String(),
          },
        });
        await open(tester);
        expectFreshDraft(tester);
        expect(find.text('End this disposal'), findsNothing);
        expect(store.stationActions, isEmpty);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('expired unreceived command explains full bin and can be ended', (
    tester,
  ) async {
    store.session = DisposalQrSession.fromMap(
      sessionRow(store.time.subtract(const Duration(hours: 1)), status: 'used'),
    );
    store.recoveries = [recovery(sessionId, 'tray_not_received')];
    store.station = const DisposalStationState(
      StationStage.trayNotReceived,
      trayBlockReason: 'bin_full',
    );
    await open(tester);
    expect(find.textContaining('reported it was full'), findsOneWidget);
    expect(find.text('Submit for admin review'), findsNothing);
    expect(find.text('Generate QR'), findsNothing);
    final button = find.text('End this disposal');
    await tester.scrollUntilVisible(button.hitTestable(), 120);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(store.endedAttempts, [sessionId]);
    expect(store.stationActions, isEmpty);
    expectFreshDraft(tester);
    await selectBin(tester);
    final generate = find.widgetWithText(FilledButton, 'Generate QR');
    await tester.scrollUntilVisible(generate, 150);
    expect(tester.widget<FilledButton>(generate).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'claimed command has a review action after expiry and never opens the tray again',
    (tester) async {
      store.session = DisposalQrSession.fromMap(
        sessionRow(
          store.time.subtract(const Duration(hours: 1)),
          status: 'used',
        ),
      );
      store.recoveries = [recovery(sessionId, 'tray_result_missing')];
      store.station = const DisposalStationState(
        StationStage.trayResultMissing,
      );
      await open(tester);
      final button = find.text('Submit for admin review');
      await tester.scrollUntilVisible(button.hitTestable(), 120);
      await tester.pumpAndSettle();
      expect(find.text('End this disposal'), findsNothing);
      expect(find.text('Deposit item'), findsNothing);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(store.submittedReviews, [sessionId]);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('disposal-step-0')),
        -180,
      );
      expectFreshDraft(tester);
      expect(store.records.single.qrSessionId, sessionId);
      expect(find.textContaining('+100'), findsNothing);
      expect(button, findsNothing);
      expect(store.stationActions, isEmpty);
      final history = find.byType(DisposalHistoryCard);
      await tester.scrollUntilVisible(history.hitTestable(), 160);
      expect(
        find.descendant(
          of: history,
          matching: find.text('Checking your disposal'),
        ),
        findsOneWidget,
      );
      await openHistoryDetails(tester);
      expect(find.textContaining('sent to an administrator'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'reopening Dispose can recover an older QR separately from the latest',
    (tester) async {
      store.session = DisposalQrSession.fromMap(sessionRow(store.time));
      store.recoveries = [recovery('older-session', 'tray_result_missing')];
      store.station = const DisposalStationState(
        StationStage.trayResultMissing,
      );
      await open(tester);
      final tile = find.text('Tray result missing');
      await tester.scrollUntilVisible(tile.hitTestable(), 180);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      final button = find.text('Submit for admin review');
      await tester.scrollUntilVisible(button.hitTestable(), 120);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(store.submittedReviews, ['older-session']);
      expect(store.session?.qrSessionId, sessionId);
      expect(store.stationActions, isEmpty);
      expect(tile, findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a timed-out item can be retrieved in Step 3', (tester) async {
    store.session = DisposalQrSession.fromMap(sessionRow(store.time));
    store.recoveries = [recovery('older-session', 'timeout_retrieve')];
    store.station = const DisposalStationState(
      StationStage.timeoutRetrieve,
      intakeEnabled: true,
    );
    await open(tester);

    final retrieve = find.widgetWithText(
      FilledButton,
      'Open door to retrieve item',
    );
    expect(find.byType(ExpansionTile), findsNothing);
    final finish = find.bySemanticsLabel('Step 3. Deposit your item');
    final showQr = find.bySemanticsLabel(RegExp(r'^Step 2\. '));
    expect(
      tester.getTopLeft(finish).dy,
      greaterThan(tester.getBottomLeft(showQr).dy),
    );
    await tester.tap(find.byKey(const ValueKey('disposal-step-2')));
    await tester.pumpAndSettle();
    expect(retrieve.hitTestable(), findsOneWidget);
    final opening = store.pendingStationAction =
        Completer<DisposalStationState>();
    await tester.tap(retrieve);
    await tester.pump();
    expect(store.stationActions.single.session, 'older-session');
    expect(store.stationActions.single.kind, 'open_intake');
    store.station = const DisposalStationState(
      StationStage.timeoutOpening,
      intakeEnabled: true,
    );
    opening.complete(store.station);
    store.pendingStationAction = null;
    await tester.pump();
    expect(find.text('Opening the deposit door…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    store.station = const DisposalStationState(StationStage.intakeEnded);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(finish, findsOneWidget);
    expect(
      find.text('Scan your QR code at the bin to start your deposit.'),
      findsOneWidget,
    );
    expect(find.text('Attempt ended. You can start a new disposal.'), findsNothing);
    expect(retrieve, findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final recognized in [true, false]) {
    testWidgets('timeout waits for the scan and exposes its actions ($recognized)', (
      tester,
    ) async {
      final verifiedAt = DateTime.now().subtract(
        const Duration(minutes: 4, seconds: 40),
      );
      DisposalQrSession sessionVerifiedAt(DateTime time) =>
          DisposalQrSession.fromMap({
            ...sessionRow(time, status: 'used', category: null),
            'evidence_deadline': time
                .add(const Duration(minutes: 6))
                .toIso8601String(),
          });
      store.session = sessionVerifiedAt(verifiedAt);
      store.station = DisposalStationState(
        recognized ? StationStage.capturing : StationStage.captureRequested,
        intakeEnabled: true,
      );
      await open(tester, settle: false);
      final notice = find.byKey(const Key('app-notice'));
      expect(find.text('Disposal time is running out'), findsOneWidget);
      await tester.tap(find.byKey(const Key('notice-dismiss')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      store.session = sessionVerifiedAt(
        verifiedAt.subtract(const Duration(seconds: 30)),
      );
      store.events.add(null);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Disposal time is up'), findsOneWidget);
      expect(notice, findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      final photo = img.encodeJpg(img.Image(width: 36, height: 24));
      final context = tester.element(find.byType(DisposePage));
      await tester.runAsync(() => precacheImage(MemoryImage(photo), context));
      store.station = DisposalStationState(
        recognized ? StationStage.itemMatched : StationStage.itemUncertain,
        intakeEnabled: true,
        captureId: 'grace-capture',
        photo: photo,
        detectedItem: recognized ? DisposalItemCategory.mouse : null,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: notice, matching: find.text('Disposal time is up')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('notice-dismiss')));
      await tester.pumpAndSettle();
      expect(notice, findsNothing);

      final retrieve = find.widgetWithText(
        recognized ? OutlinedButton : FilledButton,
        recognized ? 'Open door & remove item' : 'Open door to retrieve item',
      );
      expect(tester.widget<ButtonStyleButton>(retrieve).onPressed, isNotNull);
      expect(find.text('Retake photo'), findsNothing);
      final deposit = find.widgetWithText(FilledButton, 'Deposit item');
      if (recognized) {
        expect(tester.widget<FilledButton>(deposit).onPressed, isNotNull);
        expect(
          tester.getBottomLeft(deposit).dy,
          lessThan(tester.getTopLeft(retrieve).dy),
        );
      } else {
        expect(deposit, findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'demo sessions and used sessions without hardware proof expose no station actions',
    (tester) async {
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(store.time, status: 'used'),
        'is_demo': true,
      });
      await open(tester);
      expect(store.stationReads, isEmpty);
      expect(find.text('QR scanned successfully'), findsNothing);
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(store.time, status: 'used'),
        'verified_device_id': null,
      });
      store.events.add(null);
      await tester.pumpAndSettle();
      expect(store.stationReads, isEmpty);
      expect(find.text('QR scanned successfully'), findsNothing);
      expect(find.text('Take item photo'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'selected bin details use readable label and value rows on wide and narrow screens',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      for (final narrow in [false, true]) {
        await tester.pumpWidget(const SizedBox());
        tester.view.physicalSize = Size(narrow ? 320 : 480, 820);
        await open(
          tester,
          theme: narrow ? AppTheme.dark : AppTheme.light,
          textScale: narrow ? 1.4 : 1,
        );
        final selector = find.byType(DropdownButtonFormField<String>);
        final placeholder = find.text('Select Smart Bin');
        expect(placeholder, findsOneWidget);
        expect(
          tester.getCenter(placeholder).dy,
          closeTo(tester.getCenter(selector).dy, 1),
        );
        await tester.tap(selector);
        await tester.pumpAndSettle();
        expect(find.text('Normal').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Community Hall'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Semantics>(find.byKey(const ValueKey('disposal-step-1')))
              .properties
              .selected,
          isTrue,
        );
        expect(
          tester.getCenter(find.text('SB-JHR-001 · Community Hall')).dy,
          closeTo(tester.getCenter(selector).dy, 1),
        );
        final metrics = find.byKey(const ValueKey('disposal-bin-metrics'));
        expect(metrics, findsOneWidget);
        expect(
          find.descendant(of: metrics, matching: find.text('Bin details')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: metrics, matching: find.text('Normal')),
          findsOneWidget,
        );
        expect(find.text('Address'), findsNothing);
        expect(find.text('18 Jalan Maju'), findsNothing);
        final badge = find.descendant(
          of: metrics,
          matching: find.byType(StatusBadge),
        );
        final alignedBadge = find
            .ancestor(of: badge, matching: find.byType(Align))
            .first;
        expect(
          tester.getTopRight(badge).dx,
          closeTo(tester.getTopRight(alignedBadge).dx, .01),
        );
        final label = find.descendant(
          of: metrics,
          matching: find.text('Fill level'),
        );
        final value = find.descendant(of: metrics, matching: find.text('40%'));
        expect(
          tester.getCenter(value).dy,
          closeTo(tester.getCenter(label).dy, 1),
        );
        expect(
          tester.getTopRight(value).dx,
          closeTo(tester.getTopRight(badge).dx, 1),
        );
        expect(find.text('Last bin update'), findsNothing);
        expect(store.createCount, 0);
        expect(find.byType(QrCodeView), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'the bin menu shows each status alongside its bin code on a narrow screen',
    (tester) async {
      addTearDown(store.close);
      store = _BinOptionsStore();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 820);
      addTearDown(tester.view.reset);
      await open(tester, theme: AppTheme.dark, textScale: 1.4);

      final selector = find.byType(DropdownButtonFormField<String>);
      await tester.tap(selector);
      await tester.pumpAndSettle();
      for (final (index, label) in [
        'Normal',
        'Almost full',
        'Full',
        'Unavailable',
      ].indexed) {
        final option = find.widgetWithText(
          DropdownMenuItem<String>,
          'Bin ${index + 1}',
        );
        final badge = find.descendant(of: option, matching: find.text(label));
        await tester.scrollUntilVisible(
          badge,
          80,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        expect(badge.hitTestable(), findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(badge).didExceedMaxLines,
          isFalse,
          reason: '$label must fit inside its menu option',
        );
      }
      await tester.ensureVisible(find.text('Bin 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bin 2'));
      await tester.pumpAndSettle();
      expect(find.text('SB-2 · Bin 2'), findsOneWidget);
      expect(find.text('Almost full'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a cancelled or expired QR leaves the bin selector empty on arrival',
    (tester) async {
      for (final (status, reason) in [
        ('failed', 'cancelled'),
        ('expired', 'expired'),
      ]) {
        store.session = DisposalQrSession.fromMap({
          ...sessionRow(store.time, status: status),
          'failure_reason': reason,
        });
        await open(tester);
        expect(find.text('Select Smart Bin'), findsOneWidget);
        expect(find.byKey(const ValueKey('disposal-bin-metrics')), findsNothing);
        final generate = find.widgetWithText(FilledButton, 'Generate QR');
        await tester.scrollUntilVisible(generate, 160);
        expect(tester.widget<FilledButton>(generate).onPressed, isNull);
        expect(store.createCount, 0);
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets(
    'a completed historical disposal does not replace the default choose-bin prompt',
    (tester) async {
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(store.time, status: 'used'),
        'closed_at': store.time.toIso8601String(),
      });
      store.records = [
        SmartBinDisposal.fromMap({
          ...disposalRow(store.time),
          'disposal_status': 'accepted',
        }),
      ];
      await open(tester);
      expect(find.text('Choose your Smart Bin'), findsOneWidget);
      expect(find.text('Generate QR'), findsOneWidget);
      expect(find.text('Deposit recorded'), findsNothing);
      expect(find.text('QR used · session closed'), findsNothing);
      expect(find.text('Refresh QR'), findsNothing);
      await tester.scrollUntilVisible(find.text('Disposal history'), 150);
      await tester.pumpAndSettle();
      expect(find.text('Disposal history'), findsOneWidget);
      expect(store.records.single.disposalStatus, 'accepted');
      expect(store.createCount, 0);
    },
  );

  testWidgets(
    'an automatic QR requires only a bin and can be cancelled after reopening',
    (tester) async {
      await open(tester);
      await selectBin(tester);
      final generate = find.widgetWithText(FilledButton, 'Generate QR');
      await tester.scrollUntilVisible(generate.hitTestable(), 160);
      await tester.pumpAndSettle();
      await tester.tap(generate);
      await tester.pumpAndSettle();
      expect(store.createCount, 1);
      expect(store.session?.declaredCategory, isNull);
      expect(find.byType(ChoiceChip), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      expect(store.session?.declaredCategory, isNull);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byType(QrCodeView), findsNothing);
      expect(find.text('QR already active'), findsOneWidget);
      final cancel = find.widgetWithText(OutlinedButton, 'Cancel QR');
      await tester.scrollUntilVisible(cancel.hitTestable(), 160);
      await tester.pumpAndSettle();
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm cancellation'));
      await tester.pumpAndSettle();
      expect(store.cancelCount, 1);
      expect(store.createCount, 1);
    },
  );

  testWidgets('a QR can be refreshed without choosing an item', (tester) async {
    store.session = DisposalQrSession.fromMap(
      sessionRow(store.time, category: null),
    );
    await open(tester);
    final refresh = find.widgetWithText(FilledButton, 'Refresh QR');
    await tester.scrollUntilVisible(refresh, 160);
    expect(tester.widget<FilledButton>(refresh).onPressed, isNotNull);
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.ensureVisible(refresh);
    await tester.pumpAndSettle();
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm refresh'));
    await tester.pumpAndSettle();
    expect(store.createCount, 1);
    expect(store.session?.declaredCategory, isNull);
  });

  testWidgets('Accepted items aligns with the selector trailing edge', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final width in [320.0, 390.0]) {
      tester.view.physicalSize = Size(width, 844);
      await open(tester, textScale: width == 320 ? 1.4 : 1);
      final selector = tester.getRect(
        find.byType(DropdownButtonFormField<String>),
      );
      final accepted = tester.getRect(
        find.widgetWithText(TextButton, 'Accepted items'),
      );
      expect(accepted.right, closeTo(selector.right, 1));
      expect(accepted.height, greaterThanOrEqualTo(48));
      expect(find.text('Try demo workflow'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    'accepted-item guidance uses the server-approved physical item list',
    (tester) async {
      store.acceptedItemTypes = ['computer_mouse', 'phone_charger'];
      await open(tester);
      await selectBin(tester);
      final action = find.widgetWithText(TextButton, 'Accepted items');
      await Scrollable.ensureVisible(tester.element(action), alignment: .5);
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      for (final label in ['Computer mice', 'Phone chargers']) {
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }
      expect(find.text('USB cables'), findsNothing);
      expect(find.text('Wired earphones'), findsNothing);
      expect(store.acceptedItemLoads, greaterThan(0));
      expect(store.createCount, 0);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.byType(DropdownButtonFormField<String>),
            )
            .initialValue,
        binCode,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'real bin selection renders server QR without prototype AI or points',
    (tester) async {
      await open(tester);
      expect(
        find.bySemanticsLabel('Step 1. Choose your Smart Bin'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Step 2. Generate a disposal QR'),
        findsOneWidget,
      );
      expect(find.byType(QrCodeView), findsNothing);
      expect(
        tester
            .widget<Semantics>(find.byKey(const ValueKey('disposal-step-0')))
            .properties
            .selected,
        isTrue,
      );
      await selectBin(tester);
      final generate = find.widgetWithText(FilledButton, 'Generate QR');
      await tester.scrollUntilVisible(generate.hitTestable(), 160);
      await tester.pumpAndSettle();
      final creation = store.creation = Completer<IssuedDisposalQr>();
      await tester.tap(generate);
      await tester.pump();
      expect(find.text('Generating QR code…'), findsOneWidget);
      expect(find.byType(QrCodeView), findsNothing);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, category: null),
      );
      creation.complete(
        IssuedDisposalQr(
          session: store.session!,
          payload: qrPayload,
          serverTime: store.time,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Generating QR code…'), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('disposal-step-1')).hitTestable(),
        -160,
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Semantics>(find.byKey(const ValueKey('disposal-step-1')))
            .properties
            .selected,
        isTrue,
      );
      await tester.scrollUntilVisible(
        find.byType(QrCodeView).hitTestable(),
        160,
      );
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Step 2. Show your QR to the bin scanner'),
        findsOneWidget,
      );
      expect(
        tester.widget<QrCodeView>(find.byType(QrCodeView)).data,
        qrPayload,
      );
      expect(find.text('Waiting for bin scan'), findsNothing);
      expect(find.text('QR ready to scan'), findsNothing);
      expect(find.textContaining('Session bin:'), findsNothing);
      expect(find.textContaining('Expires '), findsNothing);
      expect(find.textContaining('Valid '), findsOneWidget);
      expect(find.text('USR-10215'), findsNothing);
      expect(find.text('94%'), findsNothing);
      expect(find.text('+20 pts'), findsNothing);
      expect(store.records, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancel hides the code and displays confirmed cancellation', (
    tester,
  ) async {
    await open(tester);
    final qrIcon = find.descendant(
      of: find.byType(DisposalGuidance),
      matching: find.byIcon(Icons.qr_code_2),
    );
    expect(
      tester.widget<Icon>(qrIcon).color,
      tester.element(qrIcon).colors.greenDeep,
    );
    await selectAndCreate(tester);
    await tester.scrollUntilVisible(find.text('Cancel QR').hitTestable(), 160);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel QR'));
    await tester.pumpAndSettle();
    expect(store.cancelCount, 0);
    expect(find.text('Cancel QR code?'), findsOneWidget);
    final readAfterCancel = store.loading = Completer<DisposalSnapshot>();
    await tester.tap(find.text('Confirm cancellation'));
    await tester.pump();
    expect(find.text('Cancelling QR code…'), findsOneWidget);
    expect(find.text('QR already active'), findsNothing);
    expect(find.text('QR cancelled'), findsNothing);
    expect(find.byType(QrCodeView), findsNothing);
    store.loading = null;
    readAfterCancel.complete(
      DisposalSnapshot(
        customerId: customerId,
        session: store.session,
        records: const [],
        hasMore: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(QrCodeView), findsNothing);
    expect(find.text('Cancelling QR code…'), findsNothing);
    expect(find.text('QR cancelled'), findsWidgets);
    expect(
      tester.widget<Icon>(qrIcon).color,
      tester.element(qrIcon).colors.greenDeep,
    );
    expect(find.textContaining('Expires '), findsNothing);
    expect(
      find.text('Generate a new QR code when you’re ready.'),
      findsOneWidget,
    );
    expect(store.cancelCount, 1);
    expect(find.text('Cancelled QR scanned'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    store.scannedRejectedQrIds.add(sessionId);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Cancelled QR scanned'), findsOneWidget);
    expect(
      find.text(
        'The bin rejected this code. Generate a new QR code to continue.',
      ),
      findsOneWidget,
    );
    expect(store.stationActions, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(find.text('Cancelled QR scanned'), findsOneWidget);
    expect(find.text('Select Smart Bin'), findsOneWidget);
    expect(
      find.text(
        'The bin rejected this code. Choose a bin above to generate a new code.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Generate QR'),
          )
          .onPressed,
      isNull,
    );
  });

  for (final replace in [false, true]) {
    testWidgets(
      'declining QR ${replace ? 'refresh' : 'cancellation'} preserves the active code',
      (tester) async {
        await open(tester);
        await selectAndCreate(tester);
        final label = replace ? 'Refresh QR' : 'Cancel QR';
        await tester.scrollUntilVisible(find.text(label).hitTestable(), 160);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(store.createCount, 1);
        expect(store.cancelCount, 0);
        await tester.tap(find.text('Cancel').last);
        await tester.pumpAndSettle();
        expect(store.createCount, 1);
        expect(store.cancelCount, 0);
        expect(
          tester.widget<QrCodeView>(find.byType(QrCodeView)).data,
          qrPayload,
        );
      },
    );
  }
  testWidgets(
    'refreshing an active QR sends one create only after confirmation',
    (tester) async {
      await open(tester);
      await selectAndCreate(tester);
      await tester.scrollUntilVisible(
        find.text('Refresh QR').hitTestable(),
        160,
      );
      await tester.tap(find.text('Refresh QR'));
      await tester.pumpAndSettle();
      expect(store.createCount, 1);
      final refresh = store.creation = Completer<IssuedDisposalQr>();
      await tester.tap(find.text('Confirm refresh'));
      await tester.pump();
      expect(find.text('Refreshing QR code…'), findsOneWidget);
      expect(
        find.text('Please wait while we generate a new code.'),
        findsOneWidget,
      );
      expect(find.text('QR already active'), findsNothing);
      expect(find.byType(QrCodeView), findsNothing);
      expect(store.createCount, 2);
      const renewedSessionId = 'eeeeeeee-eeef-eeee-eeee-eeeeeeeeeeee';
      final renewedPayload =
          'ecocycle:disposal:v1:$renewedSessionId:${'b' * 64}';
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(store.time, category: null),
        'qr_session_id': renewedSessionId,
      });
      refresh.complete(
        IssuedDisposalQr(
          session: store.session!,
          payload: renewedPayload,
          serverTime: store.time,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Refreshing QR code…'), findsNothing);
      expect(
        tester.widget<QrCodeView>(find.byType(QrCodeView)).data,
        renewedPayload,
      );
      expect(store.createCount, 2);
      expect(store.cancelCount, 0);
    },
  );
  testWidgets('QR confirmation cannot act on a changed session', (
    tester,
  ) async {
    await open(tester);
    await selectAndCreate(tester);
    await tester.scrollUntilVisible(find.text('Cancel QR').hitTestable(), 160);
    await tester.tap(find.text('Cancel QR'));
    await tester.pumpAndSettle();
    store.session = DisposalQrSession.fromMap({
      ...sessionRow(store.time),
      'qr_session_id': 'another-session',
    });
    store.events.add(null);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirm cancellation'),
          )
          .onPressed,
      isNull,
    );
    expect(store.cancelCount, 0);
    expect(find.textContaining('no longer available'), findsOneWidget);
  });
  testWidgets('sign-out disables a pending QR confirmation without a write', (
    tester,
  ) async {
    await open(tester);
    await selectAndCreate(tester);
    await tester.scrollUntilVisible(find.text('Cancel QR').hitTestable(), 160);
    await tester.tap(find.text('Cancel QR'));
    await tester.pumpAndSettle();
    store.signOut();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirm cancellation'),
          )
          .onPressed,
      isNull,
    );
    expect(store.cancelCount, 0);
  });

  testWidgets('steps occupy equal thirds of the content width', (tester) async {
    for (final width in [320.0, 520.0]) {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      await open(tester);
      final steps = List.generate(
        3,
        (index) => tester.getRect(find.byKey(ValueKey('disposal-step-$index'))),
      );
      final card = tester.getRect(find.byType(SurfaceCard).first);
      expect(steps.first.left, closeTo(card.left, 0.1));
      expect(steps.last.right, closeTo(card.right, 0.1));
      for (final step in steps) {
        expect(step.width, closeTo(card.width / 3, 0.1));
      }
      expect(steps[1].center.dx, closeTo(card.center.dx, 0.1));
      expect(tester.takeException(), isNull);
    }
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  });

  testWidgets('step shortcuts scroll to each available disposal section', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 620);
    addTearDown(tester.view.reset);
    await open(tester);
    final scroll = tester
        .widget<AppPage>(find.byType(AppPage))
        .scrollController!;
    Finder shortcut(int index) => find.byKey(ValueKey('disposal-step-$index'));

    Future<void> tapStep(int index) async {
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(shortcut(index));
      await tester.pumpAndSettle();
    }

    await tapStep(0);
    expect(find.text('Choose your Smart Bin').hitTestable(), findsOneWidget);
    expect(scroll.offset, greaterThan(0));
    await tapStep(1);
    expect(find.text('Generate a disposal QR').hitTestable(), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Generate QR'),
          )
          .onPressed,
      isNull,
    );
    await tapStep(2);
    expect(find.text('Deposit your item').hitTestable(), findsOneWidget);
    expect(
      find
          .text('Scan your QR code at the bin to start your deposit.')
          .hitTestable(),
      findsOneWidget,
    );
    expect(find.text('Close door & scan'), findsNothing);
    expect(store.createCount, 0);

    await tapStep(0);
    await selectAndCreate(tester);
    await tapStep(1);
    expect(
      find.text('Show your QR to the bin scanner').hitTestable(),
      findsOneWidget,
    );
    expect(store.createCount, 1);
    store.session = DisposalQrSession.fromMap(
      sessionRow(store.time, status: 'used', category: null),
    );
    store.station = const DisposalStationState(
      StationStage.intakeOpen,
      intakeEnabled: true,
    );
    store.events.add(null);
    await tester.pumpAndSettle();

    await tapStep(1);
    expect(find.text('QR scanned successfully').hitTestable(), findsOneWidget);
    await tapStep(2);
    expect(find.text('Deposit your item').hitTestable(), findsOneWidget);
    expect(find.text('Close door & scan').hitTestable(), findsOneWidget);
    expect(store.stationActions, isEmpty);
    expect(store.cancelCount, 0);
  });

  testWidgets(
    'failed generation shows a persistent inline error without failing history',
    (tester) async {
      store.createError = const PostgrestException(
        message: 'Bin unavailable or monitoring is stale.',
      );
      await open(tester);
      await selectAndCreate(tester);
      expect(find.byKey(const Key('disposal-action-error')), findsOneWidget);
      expect(find.text('QR could not be generated'), findsOneWidget);
      expect(find.text('Ready for your QR'), findsNothing);
      expect(find.textContaining('This bin is unavailable'), findsOneWidget);
      expect(find.byType(QrCodeView), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('disposal-action-error')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('No disposal records yet.').hitTestable(),
        160,
      );
      expect(
        find.text('Disposal history could not be confirmed.'),
        findsNothing,
      );
      expect(store.records, isEmpty);
    },
  );

  testWidgets(
    'idle polling keeps the empty page and selection mounted without a spinner',
    (tester) async {
      await open(tester);
      await tester.scrollUntilVisible(
        find.text('No disposal records yet.').hitTestable(),
        160,
      );
      await tester.pumpAndSettle();
      final page = tester.widget<AppPage>(find.byType(AppPage));
      store.loading = Completer<DisposalSnapshot>();
      await tester.pump(const Duration(seconds: 10));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('No disposal records yet.'), findsOneWidget);
      expect(
        identical(tester.widget<AppPage>(find.byType(AppPage)), page),
        isTrue,
      );
      store.loading!.complete(
        const DisposalSnapshot(
          customerId: customerId,
          session: null,
          records: [],
          hasMore: false,
        ),
      );
      await tester.pump();
      expect(
        identical(tester.widget<AppPage>(find.byType(AppPage)), page),
        isTrue,
      );
    },
  );

  testWidgets(
    'background polls preserve QR widget and realtime still shows a pending deposit',
    (tester) async {
      await open(tester);
      await selectAndCreate(tester);
      final qr = tester.widget<QrCodeView>(find.byType(QrCodeView));
      await tester.pump(const Duration(seconds: 10));
      expect(
        identical(tester.widget<QrCodeView>(find.byType(QrCodeView)), qr),
        isTrue,
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      store.records = [SmartBinDisposal.fromMap(disposalRow(store.time))];
      store.events.add(null);
      await tester.pumpAndSettle();
      expect(find.byType(QrCodeView), findsNothing);
      expect(find.text('Disposal: Checking your disposal'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('disposal-step-2')).hitTestable(),
        -160,
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Semantics>(find.byKey(const ValueKey('disposal-step-2')))
            .properties
            .selected,
        isTrue,
      );
      expect(find.textContaining('SB-JHR-001'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'undeployed backend shows a recoverable message and no invented success',
    (tester) async {
      store.loadError = const PostgrestException(
        message: 'absent',
        code: 'PGRST205',
      );
      await open(tester);
      expect(find.textContaining('not available yet'), findsOneWidget);
      expect(find.byType(QrCodeView), findsNothing);
      expect(find.text('Saved'), findsNothing);
      expect(find.byTooltip('Reload disposal data'), findsOneWidget);
    },
  );

  testWidgets(
    'detail polling keeps its record visible and only rebuilds for changed status',
    (tester) async {
      store.records = [SmartBinDisposal.fromMap(disposalRow(store.time))];
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: DisposalDetailPage(store: store, disposalId: disposalId),
        ),
      );
      await tester.pumpAndSettle();
      final page = tester.widget<AppPage>(find.byType(AppPage));
      store.detailLoading = Completer<SmartBinDisposal?>();
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('Checking your disposal'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(
        identical(tester.widget<AppPage>(find.byType(AppPage)), page),
        isTrue,
      );
      store.detailLoading!.complete(
        SmartBinDisposal.fromMap(disposalRow(store.time)),
      );
      await tester.pump();
      expect(
        identical(tester.widget<AppPage>(find.byType(AppPage)), page),
        isTrue,
      );
      store.detailLoading = null;
      store.records = [
        SmartBinDisposal.fromMap({
          ...disposalRow(store.time),
          'item_type': 'USB Cable',
          'disposal_status': 'accepted',
          'verified_at': store.time.toIso8601String(),
        }),
      ];
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('Successful'), findsOneWidget);
    },
  );

  testWidgets(
    'pending history opens authenticated details and clears on logout',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 900);
      addTearDown(tester.view.reset);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      store.records = [SmartBinDisposal.fromMap(disposalRow(store.time))];
      await open(tester);
      await tester.scrollUntilVisible(
        find.text('Awaiting item recognition').hitTestable(),
        220,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Awaiting item recognition'));
      await tester.pumpAndSettle();
      expect(find.text('Disposal details'), findsOneWidget);
      expect(find.text('Checking your disposal'), findsOneWidget);
      await tester.tap(find.text('Reference details'));
      await tester.pumpAndSettle();
      expect(find.text(disposalId), findsOneWidget);
      store.signOut();
      await tester.pumpAndSettle();
      expect(find.text(disposalId), findsNothing);
      expect(
        find.text('This disposal is unavailable for your account.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('small dark screen displays disposal controls without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await open(tester, theme: AppTheme.dark);
    await selectAndCreate(tester);
    expect(tester.takeException(), isNull);
  });

  for (final status in ['unavailable', 'full']) {
    testWidgets(
      '$status bin checks eligibility on Generate and preserves selection',
      (tester) async {
        await store.close();
        store = _UnavailableBinStore(status);
        store.createError = const PostgrestException(
          message: 'Bin unavailable or monitoring is stale.',
        );
        if (status == 'unavailable') {
          tester.view.physicalSize = const Size(320, 740);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
        }
        await open(
          tester,
          theme: status == 'unavailable' ? AppTheme.dark : AppTheme.light,
          textScale: status == 'unavailable' ? 1.4 : 1,
        );
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        expect(
          find.text(status == 'full' ? 'Full' : 'Unavailable').hitTestable(),
          findsOneWidget,
        );
        await tester.tap(find.text('Community Hall'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Generate QR').hitTestable(),
          150,
        );
        await tester.pumpAndSettle();
        final button = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Generate QR'),
        );
        expect(button.onPressed, isNotNull);
        expect(find.byKey(const Key('disposal-action-error')), findsNothing);
        expect(find.text('Generate a disposal QR'), findsOneWidget);
        expect(find.byType(QrCodeView), findsNothing);
        expect(find.text('Check connection'), findsNothing);
        expect(store.createCount, 0);
        await tester.tap(find.text('Generate QR'));
        await tester.pumpAndSettle();
        expect(store.createCount, 1);
        expect(find.byKey(const Key('disposal-action-error')), findsOneWidget);
        expect(find.textContaining('This bin is unavailable'), findsOneWidget);
        expect(find.byType(QrCodeView), findsNothing);
        expect(store.records, isEmpty);
        final loads = store.loads;
        await tester.scrollUntilVisible(
          find.byTooltip('Reload disposal data').hitTestable(),
          -160,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Reload disposal data'));
        await tester.pumpAndSettle();
        expect(store.loads, loads + 1);
        expect(store.createCount, 1);
        await tester.scrollUntilVisible(
          find.byType(DropdownButtonFormField<String>).hitTestable(),
          -160,
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<DropdownButtonFormField<String>>(
                find.byType(DropdownButtonFormField<String>),
              )
              .initialValue,
          binCode,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'full-length disposal QR decodes with the existing QR encoder',
    () async {
      expect(await decodeQrPhoto(qrPhoto(qrPayload)), qrPayload);
    },
  );
}

class _UnavailableBinStore extends MemoryDisposalStore {
  _UnavailableBinStore(this.status) : super(DateTime.now().toUtc());
  final String status;
  @override
  Future<List<DisposalBin>> bins() async => [
    DisposalBin.fromMap({
      ...binRow(time),
      'status': status,
      'fill_level': status == 'full' ? 95 : 0,
    }),
  ];
}

class _BinOptionsStore extends MemoryDisposalStore {
  _BinOptionsStore() : super(DateTime.now().toUtc());

  @override
  Future<List<DisposalBin>> bins() async => [
    for (final (index, status) in [
      'normal',
      'almost_full',
      'full',
      'unavailable',
    ].indexed)
      DisposalBin.fromMap({
        ...binRow(time),
        'bin_code': 'SB-${index + 1}',
        'location_name': 'Bin ${index + 1}',
        'status': status,
      }),
  ];
}
