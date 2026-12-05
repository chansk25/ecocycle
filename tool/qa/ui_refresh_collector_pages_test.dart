// Screenshots of the collector pages as they are today, inside the staff
// appearance they run under. Production widgets with isolated fixtures; no
// network access. Output goes to the external artifact folder (AGENTS.md).
//
//   flutter test tool/qa/ui_refresh_collector_pages_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ecocycle/src/screens/collector/collector_shell.dart';
import 'package:ecocycle/src/models/pickup_exception_data.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/screens/collector/collector_navigation_page.dart';
import 'package:ecocycle/src/screens/collector/handover_verification_page.dart';
import 'package:ecocycle/src/screens/collector/pickup_exception_report_page.dart';
import 'package:ecocycle/src/services/collector_position_source.dart';
import 'package:ecocycle/src/services/pickup_exception_store.dart';
import 'package:ecocycle/src/services/road_routing_service.dart';
import 'package:latlong2/latlong.dart';
import 'package:ecocycle/src/screens/collector/home_collection_collector_page.dart';
import 'package:ecocycle/src/screens/shared/bin_clearance_page.dart';
import 'package:ecocycle/src/screens/shared/collector_timetable_page.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/theme/appearance.dart';
import 'package:ecocycle/src/widgets/staff_interactions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/bin_clearance_review_test.dart' as bins;
import '../../test/home_collection_test.dart' as collector;
import '../../test/inspection_typography_test.dart' as inspection;
import '../../test/support/fake_auth_service.dart';
import '../../test/support/schedule_fixture.dart' as schedule;
import 'screenshot_fixtures.dart' as fixtures;
import 'preview_support.dart';

class _Gps implements CollectorPositionSource {
  _Gps([this.point = const LatLng(2.5149, 102.8158)]);
  final LatLng point;
  @override
  Future<PositionSample> current() async => PositionSample(
    point: point,
    accuracyMeters: 10,
    sampledAt: DateTime.now(),
  );
  @override
  Stream<PositionSample> updates() => const Stream.empty();
}

class _Roads implements RoadRoutingService {
  @override
  Future<RoadRoute?> route(LatLng origin, LatLng destination) async =>
      RoadRoute(
        points: [origin, destination],
        distanceMeters: 1200,
        durationSeconds: 240,
      );
  @override
  Future<RoadRoute?> directions(LatLng origin, LatLng destination) =>
      route(origin, destination);
}

class _Exceptions extends Fake implements PickupExceptionStore {
  @override
  Future<DateTime?> arrivalTime(String taskId) async =>
      DateTime.now().subtract(const Duration(minutes: 12));
  @override
  Future<List<PickupContactAttempt>> contactAttempts(String taskId) async =>
      const [];
}

final _boundary = GlobalKey();
final _phoneWidth =
    double.tryParse(Platform.environment['ECOCYCLE_UI_WIDTH'] ?? '') ?? 360;
final _textScale =
    double.tryParse(Platform.environment['ECOCYCLE_UI_SCALE'] ?? '') ?? 1.15;
final _out = Directory(
  previewDirectory(
    'ui-refresh-2026-11-30/'
    '${Platform.environment['ECOCYCLE_UI_REFRESH_SET'] ?? 'collector'}',
  ),
);

Future<void> _mount(WidgetTester t, Widget page, ThemeMode mode) async {
  await t.pumpWidget(const SizedBox.shrink());
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = previewSize(Size(_phoneWidth, 1500));
  final appearance = AppearanceController(initialMode: mode);
  addTearDown(appearance.dispose);
  final pushed = previewViewportHeight != null;
  final screen = StaffAppearance(field: true, child: Scaffold(body: page));
  await t.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: AuthScope(
        service: FakeAuthService(),
        child: AppearanceScope(
          controller: appearance,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(_textScale)),
              child: child!,
            ),
            theme: mode == ThemeMode.dark ? AppTheme.dark : AppTheme.light,
            home: pushed ? const SizedBox.shrink() : screen,
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  if (pushed) await pushForReport(t, screen);
}

Future<void> _snap(WidgetTester t, String name) =>
    captureScreenfuls(t, name, (name) => _shoot(t, name));

Future<void> _shoot(WidgetTester t, String name) async {
  await t.pumpAndSettle();
  final error = t.takeException();
  if (error != null) {
    // ignore: avoid_print
    print('[$name] $error');
  }
  final boundary =
      _boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
  noteCrampedSpots(boundary, _out.path, name);
  await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: previewPixelRatio(1.5));
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await _out.create(recursive: true);
    await File(
      '${_out.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadPreviewFonts();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => Directory.systemTemp.path,
        );
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final pages = <String, Widget Function()>{
    for (final entry in {
      'tasks': 0,
      'route': 1,
      'history': 3,
      'profile': 4,
    }.entries)
      entry.key: () => HomeCollectionCollectorPage(
        view: entry.value,
        store: collector.FakeCollectionStore(
          collector.jobWithStatus('assigned'),
        ),
        trackingStore: collector.FakeTrackingStore(),
      ),
    if (previewViewportHeight != null)
      'history-filled': () => HomeCollectionCollectorPage(
        view: 3,
        store: collector.FakeCollectionStore(
          collector.jobWithStatus('completed'),
        ),
        trackingStore: collector.FakeTrackingStore(),
      ),
    'tasks-arrived': () => HomeCollectionCollectorPage(
      view: 0,
      store: collector.FakeCollectionStore(collector.jobWithStatus('arrived')),
      trackingStore: collector.FakeTrackingStore(),
    ),
    'handover': () => HandoverVerificationPage(
      job: collector.jobWithStatus('arrived'),
      store: collector.FakeCollectionStore(collector.jobWithStatus('arrived')),
    ),
    'inspection': () =>
        inspection.typographyInspection(inspection.TypographyReviewStore()),
    'navigation': () => CollectorNavigationPage(
      job: collector.jobWithStatus('en_route', withPoint: true),
      positionSource: _Gps(),
      routingService: _Roads(),
      onMarkArrival: (_) async => false,
    ),
    // The report set shows the collector standing at a booked map point.
    'exception-report': () => PickupExceptionReportPage(
      job: collector.jobWithStatus(
        'arrived',
        withPoint: previewViewportHeight != null,
      ),
      store: _Exceptions(),
      positionSource: previewViewportHeight == null
          ? _Gps()
          : _Gps(const LatLng(2.5200, 102.8200)),
    ),
    'bin-clearances': () => BinClearancePage(
      admin: false,
      store: bins.ReviewClearanceStore(anytime: true),
    ),
    'schedule': () {
      final store = schedule.MemoryScheduleStore()..onlySelf = true;
      return CollectorTimetablePage(
        admin: false,
        store: store,
        initialDate: schedule.scheduleDay,
      );
    },
  };

  testWidgets('shell', (t) async {
    addTearDown(t.view.reset);
    debugDisableShadows = false;
    try {
      await t.pumpWidget(const SizedBox.shrink());
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(_phoneWidth, 844);
      for (final mode in [ThemeMode.light, ThemeMode.dark]) {
        final appearance = AppearanceController(initialMode: mode);
        addTearDown(appearance.dispose);
        await t.pumpWidget(
          RepaintBoundary(
            key: _boundary,
            child: AuthScope(
              service: FakeAuthService(),
              child: AppearanceScope(
                controller: appearance,
                child: MaterialApp(
                  key: ValueKey(mode),
                  debugShowCheckedModeBanner: false,
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(_textScale)),
                    child: child!,
                  ),
                  theme: mode == ThemeMode.dark
                      ? AppTheme.dark
                      : AppTheme.light,
                  home: CollectorShell(
                    collectionStore: collector.FakeCollectionStore(
                      collector.jobWithStatus('arrived'),
                    ),
                    clearanceStore: bins.ReviewClearanceStore(anytime: true),
                    notificationStore: fixtures.ShotNotificationStore([]),
                    scheduleStore: schedule.MemoryScheduleStore()
                      ..onlySelf = true,
                  ),
                ),
              ),
            ),
          ),
        );
        await _snap(t, '${mode.name}-shell-tasks');
        await t.drag(find.byType(Scrollable).first, const Offset(0, -380));
        await _snap(t, '${mode.name}-shell-tasks-scrolled');
        await t.tap(find.text('Me'));
        await _snap(t, '${mode.name}-shell-profile');
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump();
      }
      while (t.takeException() != null) {}
    } finally {
      debugDisableShadows = true;
    }
  });

  for (final entry in pages.entries) {
    testWidgets(entry.key, (t) async {
      addTearDown(t.view.reset);
      debugDisableShadows = false;
      try {
        await _mount(t, entry.value(), ThemeMode.light);
        await _snap(t, 'light-${entry.key}');
        if (entry.key == 'inspection') {
          await t.tap(find.text('Unlocked'));
          await t.tap(find.text('Cracked').first);
          await _snap(t, 'light-inspection-answered');
        }
        if (entry.key == 'handover') {
          await t.enterText(
            find.byKey(const Key('handover-code-field')),
            '4821',
          );
          await _snap(t, 'light-handover-typing');
        }
        while (t.takeException() != null) {}
      } finally {
        debugDisableShadows = true;
      }
    });
  }
}
