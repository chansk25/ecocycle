import 'dart:async';

import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/realtime_sections.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

SmartBinRecord bin(int number, {String status = 'normal', int fill = 0}) =>
    SmartBinRecord(
      id: '$number',
      binCode: 'SB-JHR-${number.toString().padLeft(3, '0')}',
      name: 'Bin $number',
      locationName: 'Community Hall $number',
      latitude: 2.5,
      longitude: 102.8,
      fillLevel: fill,
      status: status,
      sensorBattery: 0,
    );

void main() {
  late StreamController<List<SmartBinRecord>> updates;
  setUp(() => updates = StreamController<List<SmartBinRecord>>.broadcast());
  tearDown(() => updates.close());

  Future<void> open(WidgetTester tester, List<SmartBinRecord> bins) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: SmartBinRealtimeList(binsStream: updates.stream),
          ),
        ),
      ),
    );
    updates.add(bins);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  List<String> shown(WidgetTester tester) => tester
      .widgetList<SmartBinLocationCard>(find.byType(SmartBinLocationCard))
      .map((card) => card.bin.id)
      .toList();

  testWidgets(
    'manual refresh reloads map and list without resetting list controls',
    (tester) async {
      var version = 0, mapLoads = 0, listLoads = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => SingleChildScrollView(
                child: Column(
                  children: [
                    TextButton(
                      onPressed: () => update(() => version++),
                      child: const Text('Refresh'),
                    ),
                    SmartBinRealtimeMap(
                      refreshVersion: version,
                      loadBins: () {
                        mapLoads++;
                        return Stream.value(<SmartBinRecord>[]);
                      },
                    ),
                    SmartBinRealtimeList(
                      refreshVersion: version,
                      loadBins: () {
                        listLoads++;
                        return Stream.value(
                          List.generate(
                            23,
                            (i) => bin(i + 1, fill: version == 0 ? 0 : 30),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'hall');
      await tester.pumpAndSettle();
      await tap(tester, find.widgetWithText(ChoiceChip, 'Normal'));
      await tap(tester, find.text('Load more'));
      expect(shown(tester).length, 20);
      await tap(tester, find.text('Refresh'));
      expect(mapLoads, 2);
      expect(listLoads, 2);
      expect(shown(tester).length, 20);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'hall',
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Normal'))
            .selected,
        isTrue,
      );
      expect(
        tester
            .widgetList<SmartBinLocationCard>(find.byType(SmartBinLocationCard))
            .every((card) => card.bin.fillLevel == 30),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('100 bins show ten at a time and search reaches unloaded cards', (
    tester,
  ) async {
    await open(tester, List.generate(100, (i) => bin(i + 1)).reversed.toList());
    expect(shown(tester), List.generate(10, (i) => '${i + 1}'));
    expect(find.text('Showing 10 of 100 bins'), findsOneWidget);
    await tap(tester, find.text('Load more'));
    expect(shown(tester).length, 20);
    expect(find.text('Showing 20 of 100 bins'), findsOneWidget);

    // Background updates preserve the expanded window.
    updates.add(List.generate(100, (i) => bin(i + 1, fill: 25)));
    await tester.pumpAndSettle();
    expect(shown(tester).length, 20);
    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '  sb-jhr-100  ');
    await tester.pumpAndSettle();
    expect(shown(tester), ['100']);
    expect(find.text('Load more'), findsNothing);
    await tap(tester, find.byTooltip('Clear search'));
    expect(shown(tester).length, 10);

    await tester.enterText(find.byType(TextField), 'community hall 99');
    await tester.pumpAndSettle();
    expect(shown(tester), ['99']);
  });

  testWidgets('filters combine with search and survive status changes', (
    tester,
  ) async {
    await open(tester, [
      bin(1),
      bin(2, status: 'almost_full', fill: 75),
      bin(3, status: 'unavailable'),
      bin(4, status: 'unavailable'),
      bin(5, status: 'full', fill: 95),
      bin(6, fill: 95),
    ]);
    await tap(tester, find.widgetWithText(ChoiceChip, 'Normal'));
    expect(shown(tester), ['1']);
    await tap(tester, find.widgetWithText(ChoiceChip, 'Almost full'));
    expect(shown(tester), ['2']);
    await tap(tester, find.widgetWithText(ChoiceChip, 'Unavailable/Full'));
    expect(shown(tester), ['3', '4', '5', '6']);
    await tester.enterText(find.byType(TextField), 'hall 3');
    await tester.pumpAndSettle();
    expect(shown(tester), ['3']);
    updates.add([bin(3)]);
    await tester.pumpAndSettle();
    expect(shown(tester), isEmpty);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'hall 3',
    );
    expect(
      tester
          .widget<ChoiceChip>(
            find.widgetWithText(ChoiceChip, 'Unavailable/Full'),
          )
          .selected,
      isTrue,
    );
    await tap(tester, find.text('Clear search and filters'));
    expect(shown(tester), ['3']);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '',
    );
  });

  testWidgets(
    'final partial page hides load more and filter resets the window',
    (tester) async {
      await open(tester, List.generate(23, (i) => bin(i + 1)));
      await tap(tester, find.text('Load more'));
      await tap(tester, find.text('Load more'));
      expect(shown(tester).length, 23);
      expect(find.text('Showing 23 of 23 bins'), findsOneWidget);
      expect(find.text('Load more'), findsNothing);
      await tap(tester, find.widgetWithText(ChoiceChip, 'Normal'));
      expect(shown(tester).length, 10);
    },
  );

  testWidgets('empty and failed streams recover on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await open(tester, []);
    expect(find.text('No Smart Bins registered yet.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'hall');
    updates.addError(StateError('Test connection failure'));
    await tester.pumpAndSettle();
    expect(
      find.text('Unable to load Smart Bin data from Supabase.'),
      findsOneWidget,
    );
    updates.add([bin(1)]);
    await tester.pumpAndSettle();
    expect(shown(tester), ['1']);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'hall',
    );
    expect(tester.takeException(), isNull);
  });
}
