import 'dart:async';

import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/widgets/realtime_sections.dart';
import 'package:ecocycle/src/widgets/smart_bin_refresh_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('refresh waits for both views and retains existing cards', (
    tester,
  ) async {
    final refresh = SmartBinRefreshController();
    final map = StreamController<List<SmartBinRecord>>.broadcast();
    final list = StreamController<List<SmartBinRecord>>.broadcast();
    addTearDown(refresh.dispose);
    addTearDown(map.close);
    addTearDown(list.close);
    const bin = SmartBinRecord(
      id: '1',
      binCode: 'SB-1',
      name: 'SB-1',
      locationName: 'Hall',
      latitude: 2.5,
      longitude: 102.8,
      fillLevel: 20,
      status: 'normal',
      sensorBattery: 0,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                SmartBinRealtimeMap(
                  refreshController: refresh,
                  loadBins: () => map.stream,
                ),
                SmartBinRealtimeList(
                  refreshController: refresh,
                  loadBins: () => list.stream,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    map.add([]);
    list.add([bin]);
    await tester.pumpAndSettle();
    final pending = refresh.refresh();
    await tester.pump();
    expect(refresh.refreshing, isTrue);
    expect(find.byType(SmartBinLocationCard), findsOneWidget);
    map.add([]);
    await tester.pump();
    expect(refresh.refreshing, isTrue);
    list.add([bin]);
    await tester.pumpAndSettle();
    await pending;
    expect(refresh.refreshing, isFalse);
    // A quiet realtime stream must not turn into a refresh timeout later.
    await tester.pump(const Duration(seconds: 16));
    expect(
      find.text('Unable to load Smart Bin data from Supabase.'),
      findsNothing,
    );
    expect(find.byType(SmartBinLocationCard), findsOneWidget);

    final timedOut = refresh.refresh();
    await tester.pump();
    expect(refresh.refreshing, isTrue);
    await tester.pump(const Duration(seconds: 16));
    await timedOut;
    expect(refresh.refreshing, isFalse);
    expect(
      find.text('Unable to load Smart Bin data from Supabase.'),
      findsNWidgets(2),
    );
    map.add([]);
    list.add([bin]);
    await tester.pumpAndSettle();
    expect(find.byType(SmartBinLocationCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
