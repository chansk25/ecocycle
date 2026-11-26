import 'dart:async';
import 'package:ecocycle/src/services/eco_repository.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/smart_bin_fixtures.dart';

void main() {
  test(
    'archived rows are hidden without changing the saved status of current bins',
    () async {
      final current = binRow(DateTime.now());
      final bins = await projectSmartBinDirectory(
        Stream.value([
          current,
          {
            ...current,
            'bin_code': 'RETIRED',
            'archived_at': DateTime.now().toIso8601String(),
          },
        ]),
      ).first;
      expect(bins.map((b) => b.binCode), [binCode]);
      expect(bins.single.status, 'normal');
    },
  );
  testWidgets(
    'periodic reconciliation removes RLS-hidden bins even without a realtime event',
    (tester) async {
      final events = StreamController<List<Map<String, dynamic>>>();
      var serverRows = [binRow(DateTime.now())];
      final values = <List<Map<String, dynamic>>>[];
      final errors = <Object>[];
      var reads = 0;
      final subscription = reconcileSmartBinDirectory(
        events.stream,
        fetch: () async {
          reads++;
          return serverRows;
        },
        interval: const Duration(seconds: 30),
      ).listen(values.add, onError: errors.add);
      events.addError(StateError('Live connection unavailable'));
      await tester.pump();
      expect(reads, 1);
      expect(values.last, hasLength(1));
      expect(errors, isEmpty);
      serverRows = [];
      await tester.pump(const Duration(seconds: 30));
      expect(values.last, isEmpty);
      // Even a cached snapshot for a different bin cannot reintroduce the hidden row.
      events.add([binRow(DateTime.now())]);
      await tester.pump();
      expect(values.last, isEmpty);
      await tester.runAsync(() async {
        await subscription.cancel();
        await events.close();
      });
      final count = reads;
      await tester.pump(const Duration(seconds: 60));
      expect(reads, count);
    },
  );
  testWidgets(
    'reconciliation serializes updates and ignores late responses after cancellation',
    (tester) async {
      final events = StreamController<List<Map<String, dynamic>>>();
      final pending = Completer<List<Map<String, dynamic>>>();
      final values = <List<Map<String, dynamic>>>[];
      var reads = 0;
      final subscription = reconcileSmartBinDirectory(
        events.stream,
        fetch: () {
          reads++;
          return pending.future;
        },
      ).listen(values.add);
      events.add([]);
      events.add([]);
      await tester.pump();
      expect(reads, 1);
      await tester.runAsync(() async {
        await subscription.cancel();
        await events.close();
      });
      pending.complete([binRow(DateTime.now())]);
      await tester.pump();
      expect(values, isEmpty);
      expect(reads, 1);
    },
  );
  test(
    'location-only updates refresh customer availability and map coordinates',
    () async {
      final bins = StreamController<List<Map<String, dynamic>>>();
      final values = <List<SmartBinRecord>>[];
      final sub = projectSmartBinDirectory(bins.stream).listen(values.add);
      final raw = binRow(DateTime.now());
      bins.add([raw]);
      await Future<void>.delayed(Duration.zero);
      expect(values.last.single.status, 'normal');
      bins.add([
        {
          ...raw,
          'status': 'unavailable',
          'latitude': 2.8,
          'address': 'Changed',
        },
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(values.last.single.status, 'unavailable');
      expect(values.last.single.latitude, 2.8);
      expect(values.last.single.address, 'Changed');
      expect(values.last.single.fillLevel, 40);
      bins.add([raw]);
      await Future<void>.delayed(Duration.zero);
      expect(values.last.single.status, 'normal');
      await sub.cancel();
      await bins.close();
    },
  );
  testWidgets('old readings keep the four saved statuses and update times', (
    tester,
  ) async {
    final source = StreamController<List<Map<String, dynamic>>>();
    final rows = <List<SmartBinRecord>>[];
    final sub = projectSmartBinDirectory(source.stream).listen(rows.add);
    final updated = DateTime.utc(2020, 1, 1);
    source.add([
      for (final status in ['normal', 'almost_full', 'full', 'unavailable'])
        {...binRow(updated), 'bin_code': 'BIN-$status', 'status': status},
    ]);
    await tester.pump();
    expect(rows.single.map((bin) => bin.status), [
      'normal',
      'almost_full',
      'full',
      'unavailable',
    ]);
    expect(rows.single.every((bin) => bin.lastUpdated == updated), isTrue);
    await tester.pump(const Duration(minutes: 6));
    expect(rows, hasLength(1));
    source.add([
      {...binRow(updated), 'status': 'almost_full', 'fill_level': 80},
    ]);
    await tester.pump();
    expect(rows.last.single.status, 'almost_full');
    expect(rows.last.single.fillLevel, 80);
    await tester.runAsync(() async {
      await sub.cancel();
      await source.close();
    });
  });
  test('missing merged location produces an error and can recover', () async {
    final bins = StreamController<List<Map<String, dynamic>>>();
    final errors = <Object>[];
    final rows = <List<SmartBinRecord>>[];
    final sub = projectSmartBinDirectory(
      bins.stream,
    ).listen(rows.add, onError: errors.add);
    final raw = binRow(DateTime.now());
    bins.add([
      {'bin_code': binCode},
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(errors, hasLength(1));
    expect(rows, isEmpty);
    bins.add([raw]);
    await Future<void>.delayed(Duration.zero);
    expect(rows.single.single.binCode, 'SB-JHR-001');
    await sub.cancel();
    await bins.close();
  });
  test(
    'cancelling directory listener cleans up its single subscription',
    () async {
      var cancelled = false;
      final bins = StreamController<List<Map<String, dynamic>>>(
        onCancel: () {
          cancelled = true;
        },
      );
      final sub = projectSmartBinDirectory(bins.stream).listen((_) {});
      await sub.cancel();
      expect(cancelled, isTrue);
      await bins.close();
    },
  );
}
