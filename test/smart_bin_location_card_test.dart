import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:ecocycle/src/widgets/realtime_sections.dart';
import 'package:ecocycle/src/widgets/smart_bin_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'all bin cards share equal dimensions across statuses and varied text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final bins = [
        for (final (i, status) in [
          'normal',
          'almost_full',
          'full',
          'offline',
          'maintenance',
        ].indexed)
          SmartBinRecord(
            id: '$i',
            binCode: 'SB-JHR-00$i',
            name: i == 2 ? 'Additional bin description' : 'SB-JHR-00$i',
            locationName: i.isEven
                ? 'A short location'
                : 'A much longer community collection location name that needs wrapping',
            address: i == 0
                ? ''
                : 'A longer street address in Segamat District, Johor, 85000',
            latitude: 2.5,
            longitude: 102.8,
            fillLevel: i == 1
                ? 80
                : i == 2
                ? 95
                : 40,
            status: status,
            sensorBattery: 0,
          ),
      ];
      for (final narrow in [false, true]) {
        tester.view.physicalSize = Size(narrow ? 320 : 560, 850);
        await tester.pumpWidget(
          MaterialApp(
            theme: narrow ? AppTheme.dark : AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(narrow ? 1.4 : 1)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    for (final bin in bins)
                      SmartBinLocationCard(
                        key: ValueKey('equal-card-${bin.id}'),
                        bin: bin,
                        showDistance: true,
                        distanceKm: bin.id == '0'
                            ? null
                            : double.parse(bin.id) * 1.2,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final sizes = [
          for (final bin in bins)
            tester.getSize(find.byKey(ValueKey('equal-card-${bin.id}'))),
        ];
        expect(sizes.every((size) => size == sizes.first), isTrue);
        expect(find.text('Fill reading unavailable'), findsNWidgets(2));
        expect(find.byType(FillMeter), findsNWidgets(3));
        expect(find.text('Distance unavailable'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'bin card keeps reported status and fill distinct on a small screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final status in ['offline', 'maintenance', 'full', 'normal']) {
        final bin = SmartBinRecord(
          id: 'test-bin',
          binCode: 'SB-JHR-001',
          name: 'SB-JHR-001',
          locationName: 'TAR UMT Johor Branch Campus',
          latitude: 2.5,
          longitude: 102.8,
          fillLevel: status == 'full' ? 95 : 0,
          status: status,
          sensorBattery: 0,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.4)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: SmartBinLocationCard(bin: bin),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(bin.binCode), findsOneWidget);
        expect(find.text(bin.locationName), findsOneWidget);
        final label = smartBinStatusLabel(bin.status);
        expect(find.text(label), findsOneWidget);
        expect(
          tester.getTopLeft(find.text(bin.binCode)).dy,
          greaterThan(tester.getBottomLeft(find.text(bin.locationName)).dy),
        );
        expect(
          tester.getTopLeft(find.text(label)).dx,
          greaterThan(tester.getTopRight(find.text(bin.locationName)).dx),
        );
        if (status == 'offline' || status == 'maintenance') {
          expect(find.text('Fill level'), findsNothing);
          expect(find.text('${bin.fillLevel}%'), findsNothing);
          expect(find.byType(FillMeter), findsNothing);
          expect(find.text('Normal'), findsNothing);
          expect(find.text('Unavailable'), findsOneWidget);
          expect(find.text('Offline'), findsNothing);
          expect(find.text('Maintenance'), findsNothing);
          expect(bin.status, status);
        } else {
          expect(find.text('Fill level'), findsOneWidget);
          expect(find.text('${bin.fillLevel}%'), findsOneWidget);
          expect(
            tester.widget<FillMeter>(find.byType(FillMeter)).value,
            bin.fillRatio,
          );
        }
        expect(tester.takeException(), isNull);
      }
    },
  );

  for (final status in [
    'offline',
    'maintenance',
    'normal',
    'almost_full',
    'full',
  ]) {
    testWidgets(
      '$status map details use the shared dialog and hide unavailable fill',
      (tester) async {
        final record = SmartBinRecord(
          id: 'test',
          binCode: 'SB-JHR-001',
          name: 'SB-JHR-001',
          locationName: 'Tarumt Johor',
          latitude: 2.5,
          longitude: 102.8,
          fillLevel: status == 'full'
              ? 95
              : status == 'almost_full'
              ? 80
              : 35,
          status: status,
          sensorBattery: 0,
        );
        final pin = smartBinMapPin(record);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showSmartBinMapDetails(context, record),
                  child: const Text('Open bin'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open bin'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text('Tarumt Johor'), findsOneWidget);
        expect(find.textContaining('SB-JHR-001'), findsOneWidget);
        final unavailable = status == 'offline' || status == 'maintenance';
        expect(find.text('Status'), findsNothing);
        expect(find.text(smartBinStatusLabel(status)), findsOneWidget);
        final statusBadge = find.widgetWithText(
          StatusBadge,
          smartBinStatusLabel(status),
        );
        expect(
          tester.getTopLeft(statusBadge).dx,
          greaterThan(tester.getTopRight(find.text('Tarumt Johor')).dx),
        );
        expect(
          find.text('Fill level'),
          unavailable ? findsNothing : findsOneWidget,
        );
        expect(
          find.byType(FillMeter),
          unavailable ? findsNothing : findsOneWidget,
        );
        if (!unavailable) {
          expect(find.text('${record.fillLevel}%'), findsOneWidget);
          expect(
            tester.widget<FillMeter>(find.byType(FillMeter)).value,
            record.fillRatio,
          );
        } else {
          expect(find.textContaining('Disposals are paused'), findsOneWidget);
        }
        expect(pin.subtitle.contains('%'), !unavailable);
        expect(pin.subtitle.contains('% full'), isFalse);
        expect(find.widgetWithText(OutlinedButton, 'Close'), findsOneWidget);
        final directions = find.widgetWithText(FilledButton, 'Get directions');
        final address = find.byKey(const ValueKey('smart-bin-address-card'));
        final directionAlignment = find
            .ancestor(of: directions, matching: find.byType(Align))
            .first;
        expect(
          tester.getTopRight(directions).dx,
          closeTo(tester.getTopRight(directionAlignment).dx, .01),
        );
        expect(
          tester.getSize(directions).width,
          lessThan(tester.getSize(address).width * .75),
        );
        expect(
          tester.getTopLeft(directions).dy,
          greaterThan(
            tester.getBottomLeft(find.text('Address not provided.')).dy,
          ),
        );
        expect(
          tester.getTopLeft(find.text('Accepted items')).dy,
          greaterThan(tester.getBottomLeft(directions).dy),
        );
        await tester.ensureVisible(directions);
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.4;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(statusBadge).dx,
          greaterThan(tester.getTopRight(find.text('Tarumt Johor')).dx),
        );
        expect(
          tester.getTopLeft(statusBadge).dx,
          greaterThan(tester.getTopRight(find.text('SB-JHR-001')).dx),
        );
        await tester.ensureVisible(directions);
        await tester.pumpAndSettle();
        expect(directions.hitTestable(), findsOneWidget);
        expect(pin.subtitle.contains('Unavailable'), unavailable);
        expect(
          tester.getTopRight(directions).dx,
          closeTo(tester.getTopRight(directionAlignment).dx, .01),
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
