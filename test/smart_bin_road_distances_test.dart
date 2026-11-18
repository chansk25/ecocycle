import 'dart:async';
import 'dart:convert';
import 'package:ecocycle/src/services/smart_bin_road_distances.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'support/road_distance_fixtures.dart';

void main() {
  const origin = LatLng(2.5, 102.8),
      a = LatLng(2.51, 102.81),
      b = LatLng(2.52, 102.82);
  Map<String, dynamic> table(List<dynamic> values) => {
    'code': 'Ok',
    'distances': [values],
    'sources': [
      {'distance': 3},
    ],
    'destinations': [
      for (final _ in values) {'distance': 5},
    ],
  };
  test(
    'OSRM table uses driving, longitude first, batches and metres to km without fallback estimates',
    () async {
      final source = OsrmSmartBinRoadDistanceSource(
        client: MockClient((uri) async {
          expect(
            uri.url.path,
            contains('/table/v1/driving/102.8,2.5;102.81,2.51;102.82,2.52'),
          );
          expect(uri.url.queryParameters['sources'], '0');
          expect(uri.url.queryParameters['destinations'], '1;2');
          expect(uri.url.queryParameters['annotations'], 'distance');
          expect(
            uri.url.queryParameters.containsKey('fallback_speed'),
            isFalse,
          );
          return http.Response(jsonEncode(table([9000, 1200])), 200);
        }),
      );
      expect(await source.distances(origin, [a, b]), [9.0, 1.2]);
    },
  );
  test(
    'null routes, invalid distances and distant road snaps never become fabricated km',
    () async {
      for (final payload in [
        table([null, -3]),
        table(['1000', 500]),
        {
          ...table([100, 200]),
          'fallback_speed_cells': [
            [0, 0],
          ],
        },
        {
          ...table([100, 200]),
          'sources': [
            {'distance': 1001},
          ],
        },
        {
          ...table([100, 200]),
          'destinations': [
            {'distance': 2000},
            {'distance': 5},
          ],
        },
        {
          ...table([100, 200]),
          'distances': [
            [100],
          ],
        },
      ]) {
        final source = OsrmSmartBinRoadDistanceSource(
          client: MockClient(
            (_) async => http.Response(jsonEncode(payload), 200),
          ),
        );
        final result = await source.distances(origin, [a, b]);
        expect(result.first, isNull);
      }
    },
  );
  test(
    'network, malformed response, missing coordinates and no route fail gracefully',
    () async {
      for (final response in [
        http.Response('oops', 200),
        http.Response('{}', 200),
        http.Response('{"code":"NoTable"}', 400),
      ]) {
        final source = OsrmSmartBinRoadDistanceSource(
          client: MockClient((_) async => response),
        );
        expect(await source.distances(origin, [a, b]), [null, null]);
      }
      final source = OsrmSmartBinRoadDistanceSource(
        client: MockClient((_) async => throw StateError('unavailable')),
      );
      expect(await source.distances(origin, [a]), [null]);
      expect(await source.distances(origin, [const LatLng(91, 0)]), [null]);
    },
  );
  test(
    'cache shares in-flight work across screens and keys both origin and destination',
    () async {
      final source = FixtureRoadDistances()
        ..pending = Completer<List<double?>>();
      final cache = SmartBinRoadDistances(source: source);
      final first = cache.load(origin, {'a': a, 'same': a});
      final second = cache.load(origin, {'other-id': a});
      await Future<void>.delayed(Duration.zero);
      expect(source.calls, 1);
      source.pending!.complete([4.2]);
      expect(await first, {'a': 4.2, 'same': 4.2});
      expect(await second, {'other-id': 4.2});
      expect(await cache.load(origin, {'a': a}), {'a': 4.2});
      expect(source.calls, 1);
      source.pending = null;
      await cache.load(b, {'a': a});
      await cache.load(origin, {'a': b});
      expect(source.calls, 3);
    },
  );
  test(
    'success/failure TTL, bounded LRU and clear prevent perpetual stale or missing results',
    () async {
      var now = DateTime.utc(2026, 11, 9);
      final source = FixtureRoadDistances()..overrides['2.51,102.81'] = null;
      final cache = SmartBinRoadDistances(
        source: source,
        clock: () => now,
        maxEntries: 2,
      );
      await cache.load(origin, {'a': a, 'b': b});
      await cache.load(origin, {'a': a});
      expect(source.calls, 1);
      now = now.add(const Duration(minutes: 2));
      await cache.load(origin, {'a': a, 'b': b});
      expect(source.batches.last, [a]);
      now = now.add(const Duration(minutes: 9));
      await cache.load(origin, {'b': b});
      expect(source.batches.last, [b]);
      await cache.load(origin, {'c': const LatLng(2.53, 102.83)});
      expect(cache.hasFresh(origin, a), isFalse);
      cache.clear();
      expect(cache.hasFresh(origin, b), isFalse);
    },
  );
  test('100 bins are batched by 40, partial failures remain null', () async {
    final source = FixtureRoadDistances();
    final cache = SmartBinRoadDistances(source: source);
    final result = await cache.load(origin, {
      for (var i = 0; i < 100; i++) '$i': LatLng(2.6 + i * .001, 102.8),
    });
    expect(source.batches.map((b) => b.length), [40, 40, 20]);
    expect(result.length, 100);
    expect(result.values.every((d) => d != null), isTrue);
  });
  test(
    'old origin results and queued work after clear cannot affect current profile',
    () async {
      final source = FixtureRoadDistances()
        ..pending = Completer<List<double?>>();
      final cache = SmartBinRoadDistances(source: source);
      final controller = SmartBinRoadDistanceController(cache);
      controller.update(origin, {'a': a});
      await Future<void>.delayed(Duration.zero);
      final oldPending = source.pending!;
      final newPending = Completer<List<double?>>();
      source.pending = newPending;
      controller.update(b, {'a': a});
      oldPending.complete([12]);
      await Future<void>.delayed(Duration.zero);
      expect(controller.values['a'], isNull);
      newPending.complete([7.5]);
      await Future<void>.delayed(Duration.zero);
      expect(controller.values['a'], 7.5);
      controller.update(null, {});
      expect(controller.values, isEmpty);
      controller.dispose();
      cache.clear();
      expect(cache.hasFresh(origin, a), isFalse);
    },
  );
  test(
    'same-input controller refresh retries failures only after the failure cache expires',
    () async {
      var now = DateTime.utc(2026, 11, 9);
      final source = FixtureRoadDistances()..overrides['2.51,102.81'] = null;
      final cache = SmartBinRoadDistances(source: source, clock: () => now);
      final controller = SmartBinRoadDistanceController(cache);
      controller.update(origin, {'a': a});
      await Future<void>.delayed(Duration.zero);
      expect(controller.values['a'], isNull);
      controller.update(origin, {'a': a});
      await Future<void>.delayed(Duration.zero);
      expect(source.calls, 1);
      now = now.add(const Duration(minutes: 2));
      source.overrides['2.51,102.81'] = 4.7;
      controller.update(origin, {'a': a});
      await Future<void>.delayed(Duration.zero);
      expect(controller.values['a'], 4.7);
      expect(source.calls, 2);
      controller.dispose();
    },
  );

  test(
    'stale queued network requests are skipped after session clear',
    () async {
      final source = FixtureRoadDistances()
        ..pending = Completer<List<double?>>();
      final cache = SmartBinRoadDistances(source: source);
      final first = cache.load(origin, {'a': a});
      final queued = cache.load(b, {'a': a});
      await Future<void>.delayed(Duration.zero);
      cache.clear();
      source.pending!.complete([1]);
      await first;
      expect(await queued, {'a': null});
      expect(source.calls, 1);
      expect(cache.hasFresh(origin, a), isFalse);
    },
  );
}
