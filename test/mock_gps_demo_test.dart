import 'dart:async';
import 'dart:convert';

import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_navigation_page.dart';
import 'package:ecocycle/src/services/mock_gps_demo_launcher.dart';
import 'package:ecocycle/src/services/smart_bin_position_source.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'support/smart_bin_navigation_fixtures.dart';

class TestMockLauncher extends MockGpsDemoLauncher {
  @override
  bool supported = true;
  @override
  bool connected = true;
  MockGpsDemoState? currentState;
  bool activateOnOpen = false;
  @override
  MockGpsDemoState? get state => currentState;
  final actions = <String>[];
  @override
  Future<void> control(
    String action, {
    double? speedKmh,
    int? multiplier,
  }) async {
    actions.add(action);
    if (action == 'finish') {
      currentState = null;
    } else if (currentState case final state?) {
      currentState = MockGpsDemoState(
        session: state.session,
        binId: state.binId,
        playing: action == 'play',
        finished: false,
        progress: action == 'restart' ? 0 : state.progress,
        speedKmh: speedKmh ?? state.speedKmh,
        multiplier: multiplier ?? state.multiplier,
        point: state.point,
      );
    }
  }

  final calls = <(SmartBinRecord, LatLng)>[];
  MockGpsDemoException? error;
  Completer<void>? pending;
  @override
  Future<void> open({
    required SmartBinRecord bin,
    required LatLng start,
  }) async {
    calls.add((bin, start));
    if (error != null) throw error!;
    await pending?.future;
    if (activateOnOpen) {
      currentState = MockGpsDemoState(
        session: 1,
        binId: bin.id,
        playing: false,
        finished: false,
        progress: 0,
        speedKmh: 30,
        multiplier: 10,
        point: start,
      );
    }
  }
}

void main() {
  final now = DateTime.utc(2026, 11, 24);
  late NavigationGps gps;
  late TestMockLauncher launcher;
  setUp(() {
    gps = NavigationGps(
      PositionSample(
        point: const LatLng(2.51, 102.81),
        accuracyMeters: 8,
        sampledAt: now,
      ),
    );
    launcher = TestMockLauncher();
  });
  tearDown(() => gps.changes.close());
  Future<void> open(
    WidgetTester t, {
    bool narrow = false,
    bool show = true,
  }) async {
    await t.binding.setSurfaceSize(
      narrow ? const Size(320, 650) : const Size(900, 900),
    );
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(narrow ? 1.5 : 1)),
          child: child!,
        ),
        home: SmartBinNavigationPage(
          bin: navigationBin,
          positionSource: gps,
          routingService: NavigationRoutes(navigationRoute()),
          tileProvider: NavigationTiles(),
          now: () => now,
          mockGpsLauncher: launcher,
          showMockGpsDemo: show,
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t) async {
    final button = find.byKey(const ValueKey('bin-demo-navigation'));
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pump();
    // Broadcast subscription cancellation can complete outside FakeAsync.
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump();
  }

  Future<void> action(WidgetTester t, String key) async {
    final button = find.byKey(ValueKey(key));
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
  }

  test(
    'handoff sends the selected bin and current start to the local companion',
    () {
      final payload = mockGpsDemoRequest(
        bin: navigationBin,
        start: const LatLng(2.51, 102.81),
      );
      expect(payload['start'], [2.51, 102.81]);
      final bin = payload['bin'] as Map;
      expect(bin['id'], navigationBin.id);
      expect(bin['binCode'], navigationBin.binCode);
      expect(bin['locationName'], navigationBin.locationName);
      expect(bin['address'], navigationBin.address);
      expect(bin['latitude'], navigationBin.latitude);
      expect(bin['longitude'], navigationBin.longitude);
      expect(
        () =>
            mockGpsDemoRequest(bin: navigationBin, start: const LatLng(91, 0)),
        throwsA(isA<MockGpsDemoException>()),
      );
    },
  );
  testWidgets(
    'mock GPS replaces the internal player and leaves the device source attached',
    (t) async {
      await open(t);
      final demo = t.getRect(find.byKey(const ValueKey('bin-demo-navigation')));
      final start = t.getRect(
        find.byKey(const ValueKey('bin-start-navigation')),
      );
      expect(demo.right, closeTo(start.right, 1));
      expect(demo.bottom, lessThanOrEqualTo(start.top));
      expect(demo.width, lessThan(start.width / 2));
      expect(demo.height, greaterThanOrEqualTo(48));
      await press(t);
      expect(launcher.calls.single, (
        navigationBin,
        const LatLng(2.51, 102.81),
      ));
      expect(gps.changes.hasListener, true);
      expect(find.text('Mock GPS demo'), findsOneWidget);
      expect(find.text('Demo navigation'), findsNothing);
      expect(find.text('Auto'), findsNothing);
      expect(find.text('Manual'), findsNothing);
      expect(find.textContaining('Mock GPS is ready here'), findsOneWidget);
      expect(
        t
            .widget<FlutterMap>(find.byType(FlutterMap))
            .mapController!
            .camera
            .center
            .latitude,
        isNotNaN,
      );
      await finish(t);
    },
  );
  testWidgets(
    'missing GPS asks for a map starting point without faking a device position',
    (t) async {
      gps.error = const SmartBinLocationException('No GPS');
      await open(t);
      await press(t);
      expect(launcher.calls, isEmpty);
      expect(
        find.text('Tap the map to choose a mock GPS starting point'),
        findsOneWidget,
      );
      final map = find.byType(FlutterMap);
      final rect = t.getRect(map);
      await t.tapAt(rect.center + const Offset(50, 0));
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      expect(launcher.calls, hasLength(1));
      expect(launcher.calls.single.$1.id, navigationBin.id);
      expect(find.byKey(const ValueKey('bin-live-position')), findsNothing);
      await finish(t);
    },
  );
  testWidgets('companion failure is actionable and retains normal navigation', (
    t,
  ) async {
    launcher.error = const MockGpsDemoException(
      'Start the Mock GPS companion on your laptop, then try again.',
    );
    await open(t, narrow: true);
    await press(t);
    expect(find.textContaining('Start the Mock GPS companion'), findsOneWidget);
    expect(find.byType(PolylineLayer), findsOneWidget);
    expect(t.takeException(), isNull);
    await finish(t);
  });
  testWidgets(
    'closing while opening the companion cannot update a disposed page',
    (t) async {
      launcher.pending = Completer<void>();
      await open(t);
      final button = find.byKey(const ValueKey('bin-demo-navigation'));
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pump();
      await finish(t);
      launcher.pending!.complete();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'the controlled mock GPS page does not offer a second demo launcher',
    (t) async {
      await open(t, show: false);
      expect(find.byKey(const ValueKey('bin-demo-navigation')), findsNothing);
      await finish(t);
    },
  );
  testWidgets('in-app controls start, pause, restart and end browser GPS', (
    t,
  ) async {
    launcher.activateOnOpen = true;
    await open(t);
    await press(t);
    expect(find.text('Mock GPS · Paused'), findsOneWidget);
    expect(find.text('Mock GPS demo'), findsNothing);
    expect(gps.reads, 2);
    await action(t, 'mock-gps-play');
    expect(launcher.actions.last, 'play');
    expect(find.text('Mock GPS · Moving'), findsOneWidget);
    expect(find.text('Mock GPS navigation'), findsOneWidget);
    await action(t, 'mock-gps-play');
    expect(launcher.actions.last, 'pause');
    expect(find.text('Mock GPS · Paused'), findsOneWidget);
    await action(t, 'mock-gps-restart');
    expect(launcher.actions.last, 'restart');
    expect(gps.reads, 3);
    expect(gps.changes.hasListener, true);
    await action(t, 'mock-gps-end');
    expect(launcher.actions.last, 'finish');
    expect(gps.reads, 4);
    expect(find.text('Route to Smart Bin'), findsOneWidget);
    expect(find.text('Mock GPS demo'), findsOneWidget);
    await finish(t);
    expect(launcher.actions.where((x) => x == 'finish'), hasLength(1));
  });
  testWidgets('leaving navigation ends its owned mock GPS session', (t) async {
    launcher.activateOnOpen = true;
    await open(t);
    await press(t);
    await finish(t);
    expect(launcher.actions, ['finish']);
  });
  testWidgets(
    'ordinary browser opens the demo link and keeps its own GPS unchanged',
    (t) async {
      launcher.connected = false;
      await open(t);
      await press(t);
      expect(launcher.calls.single.$1, navigationBin);
      expect(find.textContaining('Opening the demo website'), findsOneWidget);
      expect(gps.reads, 1);
      expect(gps.changes.hasListener, true);
      await finish(t);
    },
  );
  test(
    'the direct demo link carries the selected bin with no app login data',
    () async {
      Uri? opened;
      final browser = BrowserMockGpsDemoLauncher(
        openLink: (url) async {
          opened = url;
          return true;
        },
      );
      await browser.open(bin: navigationBin, start: const LatLng(2.51, 102.81));
      expect(opened!.scheme, 'ecocycle-mock-gps');
      expect(opened!.host, 'demo');
      final decoded = jsonDecode(
        utf8.decode(
          base64Url.decode(
            base64Url.normalize(opened!.queryParameters['data']!),
          ),
        ),
      );
      expect(
        decoded,
        mockGpsDemoRequest(
          bin: navigationBin,
          start: const LatLng(2.51, 102.81),
        ),
      );
      expect(opened!.queryParameters.keys, ['data']);
      final blocked = BrowserMockGpsDemoLauncher(openLink: (_) async => false);
      await expectLater(
        blocked.open(bin: navigationBin, start: const LatLng(2.51, 102.81)),
        throwsA(isA<MockGpsDemoException>()),
      );
    },
  );
  testWidgets('mock controls fit a narrow screen with enlarged text', (
    t,
  ) async {
    launcher.activateOnOpen = true;
    await open(t, narrow: true);
    await press(t);
    await action(t, 'mock-gps-restart');
    expect(t.takeException(), isNull);
    await action(t, 'mock-gps-end');
    expect(t.takeException(), isNull);
    await finish(t);
  });
}
