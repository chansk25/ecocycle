import 'package:ecocycle/src/screens/customer/smart_bin_details_page.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_navigation_page.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:latlong2/latlong.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/realtime_sections.dart';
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
