import 'dart:async';

import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/screens/customer/dispose_page.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_demo_page.dart'
    show smartBinDemoBuildEnabled;
import 'package:ecocycle/src/services/handover_qr.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/qr_code_view.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:ecocycle/src/widgets/disposal_record_card.dart';
import 'package:flutter/material.dart';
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
    String? requestedBinId,
    ValueNotifier<bool>? active,
    VoidCallback? onViewRewards,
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
                  requestedBinId: requestedBinId,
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
    await tester.pumpAndSettle();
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

  Future<void> chooseItem(
    WidgetTester tester,
    DisposalItemCategory category,
  ) async {
    final chip = find.widgetWithText(ChoiceChip, category.label);
    if (chip.evaluate().isEmpty) await tester.scrollUntilVisible(chip, 180);
    await Scrollable.ensureVisible(tester.element(chip), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
  }

  Future<void> selectBin(WidgetTester tester) async {
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SB-JHR-001 · Community Hall').last);
    await tester.pumpAndSettle();
  }

  Future<void> selectAndCreate(
    WidgetTester tester, {
    DisposalItemCategory category = DisposalItemCategory.mouse,
  }) async {
    await selectBin(tester);
    await chooseItem(tester, category);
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
      await selectAndCreate(tester);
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
      expect(find.text('Take item photo'), findsOneWidget);
      expect(store.createCount, 1);
    },
  );

  for (final change in [
    'expired',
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
          store.session = DisposalQrSession.fromMap({
            ...sessionRow(store.time),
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
    'green door opens once, rescans after adjustment and ties tray to current photo',
    (tester) async {
      tester.view.physicalSize = const Size(720, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, status: 'used'),
      );
      store.station = const DisposalStationState(
        StationStage.intakeOpening,
        intakeEnabled: true,
      );
      await open(tester);
      expect(find.text('Close door & scan'), findsNothing);
      expect(store.stationActions, isEmpty);

      final photo = img.encodeJpg(img.Image(width: 36, height: 24));
      final context = tester.element(find.byType(DisposePage));
      await tester.runAsync(() => precacheImage(MemoryImage(photo), context));
      Future<void> report(
        StationStage stage, {
        String? captureId,
        bool matched = false,
      }) async {
        store.station = DisposalStationState(
          stage,
          intakeEnabled: true,
          captureId: captureId,
          photo: captureId == null ? null : photo,
          detectedItem: matched ? DisposalItemCategory.mouse : null,
        );
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
      }

      const adjust = 'Open door to adjust or remove item';
      await report(StationStage.intakeOpen);
      await tester.tap(find.text('Close door & scan'));
      await tester.pumpAndSettle();
      expect(find.text(adjust), findsNothing);
      await report(StationStage.itemUncertain, captureId: 'one');
      expect(find.text('Retake photo'), findsOneWidget);
      await tester.tap(find.text('Retake photo'));
      await tester.pumpAndSettle();
      await report(StationStage.itemMatched, captureId: 'two', matched: true);
      expect(find.text('Open tray'), findsOneWidget);
      await tester.tap(find.text(adjust));
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Item photographed on the bin tray'),
        findsNothing,
      );
      expect(find.text('Open tray'), findsNothing);
      await report(StationStage.intakeOpen);
      expect(find.text('Open tray'), findsNothing);
      await tester.tap(find.text('Close door & scan'));
      await tester.pumpAndSettle();
      await report(StationStage.itemMatched, captureId: 'three', matched: true);
      await tester.tap(find.text('Open tray'));
      await tester.pumpAndSettle();
      expect(store.stationActions.map((a) => a.kind), [
        'capture',
        'capture',
        'open_intake',
        'capture',
        'open_tray',
      ]);
      expect(store.stationActions.last.captureId, 'three');
      expect(find.text(adjust), findsNothing);
      expect(find.text('End this attempt'), findsNothing);
      await report(StationStage.trayOpening);
      expect(find.text(adjust), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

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
      await tester.pumpAndSettle();
      store.station = const DisposalStationState(
        StationStage.intakeOpen,
        intakeEnabled: true,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      await tester.tap(find.text('End this attempt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Go back'));
      await tester.pumpAndSettle();
      expect(store.stationActions.map((a) => a.kind), ['open_intake']);
      await tester.tap(find.text('End this attempt'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close door & end'));
      await tester.pumpAndSettle();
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
      expect(find.text('End this attempt'), findsOneWidget);
      expect(find.text('Open tray'), findsNothing);
      store.station = const DisposalStationState(
        StationStage.intakeEnded,
        intakeEnabled: true,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expectFreshDraft(tester);
      expect(store.records, isEmpty);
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
    expect(find.text('End this attempt'), findsNothing);
    await tester.tap(find.text('Open door to retrieve item'));
    await tester.pumpAndSettle();
    store.station = const DisposalStationState(
      StationStage.intakeOpen,
      intakeEnabled: true,
      retrievalOnly: true,
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Close door & scan'), findsNothing);
    expect(find.text('Retake photo'), findsNothing);
    expect(find.text('Open tray'), findsNothing);
    expect(find.text('End this attempt'), findsOneWidget);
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
      expect(find.text('Open tray'), findsNothing);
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
      await tester.pumpAndSettle();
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
      expect(find.text('Open tray'), findsNothing);
      await tester.tap(find.text('Retake photo'));
      await tester.pumpAndSettle();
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
      expect(find.text('Open tray'), findsNothing);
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
      expect(find.text('Open tray'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Item photographed on the bin tray'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 2));
      expect(store.stationReads.last.photo, isFalse);
      await tester.tap(find.text('Open tray'));
      await tester.pumpAndSettle();
      expect(store.stationActions.map((a) => a.kind), [
        'capture',
        'capture',
        'open_tray',
      ]);
      expect(store.stationActions.map((a) => a.request).toSet(), hasLength(3));
      expect(find.text('Open tray'), findsNothing);
      store.station = DisposalStationState(
        StationStage.trayOpened,
        photo: photo,
        captureId: 'third-capture',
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
      expect(find.text('Open tray'), findsNothing);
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
      expect(find.text('+100 points'), findsOneWidget);
      expect(find.textContaining('tray completed its cycle'), findsOneWidget);
      expect(find.textContaining('confirmed the tray was empty'), findsNothing);
      expect(find.text('Open tray'), findsNothing);
      expect(store.stationReads.last.photo, isFalse);
      final receiptReadCount = store.stationReads.length;
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      expect(find.text('Choose a Smart Bin'), findsOneWidget);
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

  for (final leave in ['another item', 'switch tabs', 'background']) {
    testWidgets('live reward is shown once and resets after $leave', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 1650);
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
      );
      finishMouse();
      store.events.add(null);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('+100 points'), findsOneWidget);
      expect(find.text('Dispose another item'), findsOneWidget);
      expect(find.text('View rewards'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.text('Generate QR'), findsNothing);
      expect(find.byType(DisposalHistoryCard), findsOneWidget);
      switch (leave) {
        case 'another item':
          await tester.tap(find.text('Dispose another item'));
        case 'switch tabs':
          await tester.tap(find.text('View rewards'));
          await tester.pumpAndSettle();
          expect(active.value, isFalse);
          active.value = true;
        case 'background':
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
      expect(find.textContaining('Session bin:'), findsNothing);
      expect(find.text('+100 points'), findsNothing);
      expect(store.createCount, 0);
      expect(store.cancelCount, 0);
      expect(store.records.single.disposalId, disposalId);
      expect(store.stationActions, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  }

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
      await open(tester, active: active);
      active.value = false;
      await tester.pumpAndSettle();
      active.value = true;
      await tester.pumpAndSettle();
      expect(find.textContaining('operating the tray'), findsOneWidget);
      expect(find.text('Item for this QR: Phone charger'), findsOneWidget);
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
        find.descendant(of: row, matching: find.text('Accepted')),
        findsOneWidget,
      );
      expect(tester.widget<DisposalHistoryCard>(row).record.disposedAt, visit);
      expectFreshDraft(tester);
      await openHistoryDetails(tester);
      expect(find.text('Phone charger'), findsOneWidget);
      expect(find.text('Accepted'), findsOneWidget);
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
      await open(tester, active: active);
      active.value = false;
      await tester.pumpAndSettle();
      finishMouse();
      store.events.add(null);
      await tester.pumpAndSettle();
      active.value = true;
      await tester.pumpAndSettle();
      expectFreshDraft(tester);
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
      await tester.pumpAndSettle();
      expect(store.mouseRechecks, [disposalId]);
      expect(
        find.textContaining('taking the additional tray photo'),
        findsOneWidget,
      );
      expect(button, findsNothing);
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
      await open(tester);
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
      expect(find.text('Open tray'), findsNothing);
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
      await tester.pumpAndSettle();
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
        expect(find.text('End this attempt'), findsNothing);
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
    final button = find.text('End this attempt');
    await tester.scrollUntilVisible(button.hitTestable(), 120);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(store.endedAttempts, [sessionId]);
    expect(store.stationActions, isEmpty);
    expect(find.textContaining('Attempt ended.'), findsOneWidget);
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
      expect(find.text('End this attempt'), findsNothing);
      expect(find.text('Open tray'), findsNothing);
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
        find.descendant(of: history, matching: find.text('Pending review')),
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
      await tester.scrollUntilVisible(tile, 180);
      await tester.ensureVisible(tile);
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

  testWidgets(
    'demo sessions and used sessions without hardware proof expose no station actions',
    (tester) async {
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(store.time, status: 'used'),
        'is_demo': true,
      });
      await open(tester);
      expect(store.stationReads, isEmpty);
      store.session = DisposalQrSession.fromMap({
        ...sessionRow(store.time, status: 'used'),
        'verified_device_id': null,
      });
      store.events.add(null);
      await tester.pumpAndSettle();
      expect(store.stationReads, isEmpty);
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
        await tester.tap(find.text('SB-JHR-001 · Community Hall').last);
        await tester.pumpAndSettle();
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
        for (final pair in [('Fill level', '40%')]) {
          final label = find.descendant(
            of: metrics,
            matching: find.text(pair.$1),
          );
          final value = find.descendant(
            of: metrics,
            matching: find.text(pair.$2),
          );
          // The nested card has a narrow reading column even on a wide screen.
          expect(tester.getTopLeft(value).dx, tester.getTopLeft(label).dx);
          expect(
            tester.getTopLeft(value).dy - tester.getBottomLeft(label).dy,
            greaterThanOrEqualTo(8),
          );
        }
        expect(find.text('Last bin update'), findsNothing);
        expect(store.createCount, 0);
        expect(find.byType(QrCodeView), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'opening Dispose for a bin preselects it without generating a QR',
    (tester) async {
      await open(tester, requestedBinId: binCode);
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(
              find.byType(DropdownButtonFormField<String>),
            )
            .initialValue,
        binCode,
      );
      expect(
        find.byKey(const ValueKey('disposal-bin-metrics')),
        findsOneWidget,
      );
      expect(store.createCount, 0);
      await tester.scrollUntilVisible(find.text('Generate QR'), 160);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Generate QR'),
            )
            .onPressed,
        isNull,
      );
      expect(find.byType(ChoiceChip), findsNWidgets(2));
      expect(store.records, isEmpty);
      expect(find.byType(QrCodeView), findsNothing);
      expect(tester.takeException(), isNull);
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
      expect(find.text('Choose a Smart Bin'), findsOneWidget);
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
    'a customer can change the draft, but the issued QR keeps the chosen item',
    (tester) async {
      await open(tester, requestedBinId: binCode);
      await chooseItem(tester, DisposalItemCategory.mouse);
      await chooseItem(tester, DisposalItemCategory.charger);
      final generate = find.widgetWithText(FilledButton, 'Generate QR');
      await tester.ensureVisible(generate);
      await tester.pumpAndSettle();
      await tester.tap(generate);
      await tester.pumpAndSettle();
      expect(store.issuedCategories, [DisposalItemCategory.charger]);
      expect(find.text('Item for this QR: Phone charger'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      await tester.scrollUntilVisible(
        find.text('Item for this QR: Phone charger'),
        160,
      );
      expect(find.text('Item for this QR: Phone charger'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byType(QrCodeView), findsNothing);
      final cancel = find.widgetWithText(OutlinedButton, 'Cancel QR');
      await tester.ensureVisible(cancel);
      await tester.pumpAndSettle();
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm cancellation'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(generate).onPressed, isNull);
      await chooseItem(tester, DisposalItemCategory.mouse);
      expect(tester.widget<FilledButton>(generate).onPressed, isNotNull);
      expect(store.issuedCategories, [DisposalItemCategory.charger]);
    },
  );

  testWidgets(
    'an older QR without a category needs a choice to issue its replacement',
    (tester) async {
      store.session = DisposalQrSession.fromMap(
        sessionRow(store.time, category: null),
      );
      await open(tester);
      final refresh = find.widgetWithText(FilledButton, 'Refresh QR');
      await tester.scrollUntilVisible(refresh, 160);
      expect(tester.widget<FilledButton>(refresh).onPressed, isNull);
      expect(find.text('Item for replacement QR'), findsOneWidget);
      await chooseItem(tester, DisposalItemCategory.charger);
      await tester.ensureVisible(refresh);
      await tester.pumpAndSettle();
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm refresh'));
      await tester.pumpAndSettle();
      expect(store.issuedCategories, [DisposalItemCategory.charger]);
      expect(find.text('Item for this QR: Phone charger'), findsOneWidget);
    },
  );

  testWidgets('disposal guidance actions share the selector leading edge', (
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
      expect(accepted.left, closeTo(selector.left, 1));
      expect(accepted.height, greaterThanOrEqualTo(48));
      final demo = find.widgetWithText(TextButton, 'Try demo workflow');
      if (smartBinDemoBuildEnabled) {
        final bounds = tester.getRect(demo);
        expect(bounds.top, greaterThanOrEqualTo(accepted.bottom));
        expect(bounds.left, closeTo(accepted.left, 1));
        expect(
          tester.getTopLeft(find.text('Try demo workflow')).dx,
          closeTo(tester.getTopLeft(find.text('Accepted items')).dx, 1),
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    'accepted-item guidance uses the server-approved physical item list',
    (tester) async {
      store.acceptedItemTypes = ['computer_mouse', 'phone_charger'];
      await open(tester, requestedBinId: binCode);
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
      expect(find.byType(QrCodeView), findsNothing);
      expect(
        tester
            .widget<Semantics>(find.byKey(const ValueKey('disposal-step-0')))
            .properties
            .selected,
        isTrue,
      );
      await selectAndCreate(tester);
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
        tester.widget<QrCodeView>(find.byType(QrCodeView)).data,
        qrPayload,
      );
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
    await selectAndCreate(tester);
    await tester.scrollUntilVisible(find.text('Cancel QR').hitTestable(), 160);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel QR'));
    await tester.pumpAndSettle();
    expect(store.cancelCount, 0);
    expect(find.text('Cancel QR code?'), findsOneWidget);
    await tester.tap(find.text('Confirm cancellation'));
    await tester.pumpAndSettle();
    expect(find.byType(QrCodeView), findsNothing);
    expect(find.text('QR cancelled'), findsWidgets);
    expect(store.cancelCount, 1);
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
      await tester.tap(find.text('Confirm refresh'));
      await tester.pumpAndSettle();
      expect(store.createCount, 2);
      expect(store.cancelCount, 0);
      expect(store.issuedCategories, [
        DisposalItemCategory.mouse,
        DisposalItemCategory.mouse,
      ]);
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
      expect(find.text('Disposal: Pending verification'), findsOneWidget);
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
      expect(find.text('Pending verification'), findsOneWidget);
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
      expect(find.text('Accepted'), findsOneWidget);
    },
  );

  testWidgets(
    'pending history opens authenticated details and clears on logout',
    (tester) async {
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
      expect(find.text('Pending verification'), findsOneWidget);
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
        await tester.tap(find.text('SB-JHR-001 · Community Hall').last);
        await tester.pumpAndSettle();
        await chooseItem(tester, DisposalItemCategory.mouse);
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
