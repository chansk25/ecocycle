import 'dart:async';

import 'package:ecocycle/src/screens/customer/smart_bin_details_page.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_navigation_page.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:latlong2/latlong.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/realtime_sections.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/smart_bin_navigation_fixtures.dart';

const record = SmartBinRecord(
  id: '1',
  binCode: 'SB-JHR-001',
  name: 'SB-JHR-001',
  locationName: 'Campus collection point',
  address: 'Jalan Segamat / Labis, 85000 Segamat, Johor',
  latitude: 2.5,
  longitude: 102.8,
  fillLevel: 20,
  status: 'normal',
  sensorBattery: 0,
);

void main() {
  testWidgets(
    'customer directions offers Mock GPS in the Windows browser',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: SmartBinDetailsPage(bin: record, reloadBin: () async => record),
        ),
      );
      await tester.ensureVisible(find.text('Get directions'));
      await tester.tap(find.text('Get directions'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final demoButton = find.byKey(const ValueKey('bin-demo-navigation'));
      expect(demoButton, kIsWeb ? findsOneWidget : findsNothing);
      expect(find.byType(SmartBinNavigationPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 25));
    },
    variant: TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'details refresh keeps loaded data while waiting and updates the selected bin',
    (t) async {
      final pending = Completer<SmartBinRecord?>();
      var reads = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: SmartBinDetailsPage(
            bin: record,
            reloadBin: () {
              reads++;
              return pending.future;
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('20%'), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, 'Refresh').hitTestable(),
        findsOneWidget,
      );
      await t.tap(find.byTooltip('Refresh Smart Bin'));
      await t.pump();
      expect(reads, 1);
      expect(find.text('20%'), findsOneWidget);
      expect(
        t
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('bin-details-refresh')),
            )
            .onPressed,
        isNull,
      );
      final page = t.widget<SmartBinDetailsPage>(
        find.byType(SmartBinDetailsPage),
      );
      pending.complete(
        SmartBinRecord(
          id: record.id,
          binCode: record.binCode,
          name: record.name,
          locationName: 'Updated collection point',
          address: record.address,
          latitude: record.latitude,
          longitude: record.longitude,
          fillLevel: 65,
          status: 'normal',
          sensorBattery: record.sensorBattery,
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('65%'), findsOneWidget);
      expect(find.text('Updated collection point'), findsOneWidget);
      expect(
        t
            .widget<OutlinedButton>(
              find.byKey(const ValueKey('bin-details-refresh')),
            )
            .onPressed,
        isNotNull,
      );
      expect(page.bin.id, record.id);
    },
  );

  testWidgets('failed details refresh retains the last bin and allows retry', (
    t,
  ) async {
    var reads = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: SmartBinDetailsPage(
          bin: record,
          reloadBin: () async {
            if (++reads == 1) throw StateError('offline');
            return record;
          },
        ),
      ),
    );
    await t.tap(find.byTooltip('Refresh Smart Bin'));
    await t.pumpAndSettle();
    expect(find.text('20%'), findsOneWidget);
    expect(
      find.text('Could not refresh this Smart Bin. Please try again.'),
      findsOneWidget,
    );
    await t.tap(find.byTooltip('Refresh Smart Bin'));
    await t.pumpAndSettle();
    expect(reads, 2);
    expect(
      find.text('Could not refresh this Smart Bin. Please try again.'),
      findsNothing,
    );
    expect(find.text('Campus collection point'), findsOneWidget);
  });

  Future<void> open(
    WidgetTester tester,
    NavigationGps gps,
    NavigationRoutes routes,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSmartBinMapDetails(
                context,
                record,
                reloadBin: () async => record,
                navigationBuilder: (bin) => SmartBinNavigationPage(
                  bin: bin,
                  positionSource: gps,
                  routingService: routes,
                  tileProvider: NavigationTiles(),
                ),
              ),
              child: const Text('Open bin'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open bin'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Get directions'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Get directions opens in-app navigation for exact selected bin and returns to details',
    (tester) async {
      final gps = NavigationGps(
        PositionSample(
          point: const LatLng(2.51, 102.81),
          accuracyMeters: 10,
          sampledAt: DateTime.now(),
        ),
      );
      final routes = NavigationRoutes(navigationRoute());
      addTearDown(gps.changes.close);
      await open(tester, gps, routes);
      expect(
        gps.reads,
        0,
      ); // Location access starts only after the explicit click.
      await tester.tap(find.text('Get directions'));
      await tester.pumpAndSettle();
      expect(find.byType(SmartBinNavigationPage), findsOneWidget);
      expect(
        tester
            .widget<SmartBinNavigationPage>(find.byType(SmartBinNavigationPage))
            .bin,
        same(record),
      );
      expect(routes.requests.single.$2, record.point);
      expect(gps.reads, 1);
      expect(find.text('Route preview'), findsOneWidget);
      expect(find.text('Turn left onto Jalan Maju'), findsNothing);
      expect(find.text('Get directions'), findsNothing);
      await tester.ensureVisible(find.text('Close preview'));
      await tester.tap(find.text('Close preview'));
      await tester.pumpAndSettle();
      expect(find.byType(SmartBinNavigationPage), findsNothing);
      expect(find.byType(SmartBinDetailsPage), findsOneWidget);
      expect(find.text('Get directions'), findsOneWidget);
      expect(gps.changes.hasListener, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'narrow details page can start navigation and denied GPS stays inside ecoCycle',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gps = NavigationGps(
        PositionSample(
          point: const LatLng(2.51, 102.81),
          accuracyMeters: 10,
          sampledAt: DateTime.now(),
        ),
      )..error = StateError('permission denied');
      final routes = NavigationRoutes(null);
      addTearDown(gps.changes.close);
      await open(tester, gps, routes);
      await tester.tap(find.text('Get directions'));
      await tester.pumpAndSettle();
      expect(find.byType(SmartBinNavigationPage), findsOneWidget);
      expect(
        find.textContaining('Current location is unavailable'),
        findsOneWidget,
      );
      expect(routes.requests, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
