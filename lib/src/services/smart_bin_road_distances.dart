import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'road_routing_service.dart';
import 'smart_bin_distance.dart';

abstract class SmartBinRoadDistanceSource {
  /// Kilometres along driving routes, in destination order. Null means no route.
  Future<List<double?>> distances(LatLng origin, List<LatLng> destinations);
}

class OsrmSmartBinRoadDistanceSource implements SmartBinRoadDistanceSource {
  const OsrmSmartBinRoadDistanceSource({this.client});
  final http.Client? client;

  @override
  Future<List<double?>> distances(
    LatLng origin,
    List<LatLng> destinations,
  ) async {
    final unavailable = List<double?>.filled(destinations.length, null);
    if (destinations.isEmpty ||
        destinations.length > 40 ||
        !validMapCoordinates(origin.latitude, origin.longitude) ||
        destinations.any(
          (p) => !validMapCoordinates(p.latitude, p.longitude),
        )) {
      return unavailable;
    }
    final coordinates = [
      origin,
      ...destinations,
    ].map((p) => '${p.longitude},${p.latitude}').join(';');
    // Same driving provider/configuration as live navigation. Do not enable
    // fallback_speed: an unreachable road must never become an air estimate.
    final uri =
        Uri.parse(
          '${OsrmRoadRoutingService.baseUrl.replaceAll(RegExp(r'/+$'), '')}/table/v1/driving/$coordinates',
        ).replace(
          queryParameters: {
            'sources': '0',
            'destinations': List.generate(
              destinations.length,
              (i) => '${i + 1}',
            ).join(';'),
            'annotations': 'distance',
          },
        );
    try {
      final headers = kIsWeb
          ? <String, String>{}
          : {'User-Agent': 'EcoCycle-FYP/1.0'};
      final response =
          await (client?.get(uri, headers: headers) ??
                  http.get(uri, headers: headers))
              .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return unavailable;
      final body = jsonDecode(response.body);
      if (body is! Map ||
          body['code'] != 'Ok' ||
          body.containsKey('fallback_speed_cells')) {
        return unavailable;
      }
      final rows = body['distances'],
          sources = body['sources'],
          targets = body['destinations'];
      if (rows is! List ||
          rows.length != 1 ||
          rows.first is! List ||
          (rows.first as List).length != destinations.length ||
          sources is! List ||
          sources.length != 1 ||
          targets is! List ||
          targets.length != destinations.length) {
        return unavailable;
      }
      bool snapped(dynamic waypoint) {
        if (waypoint is! Map) return false;
        final distance = waypoint['distance'];
        return distance is num &&
            distance.isFinite &&
            distance >= 0 &&
            distance <= 1000;
      }

      if (!snapped(sources.first)) return unavailable;
      final values = rows.first as List;
      return List.generate(destinations.length, (i) {
        final metres = values[i];
        return snapped(targets[i]) &&
                metres is num &&
                metres.isFinite &&
                metres >= 0
            ? metres.toDouble() / 1000
            : null;
      });
    } catch (_) {
      return unavailable;
    }
  }
}

/// Session-memory cache only: no addresses, credentials, GPS or database writes.
/// Cache keys include both endpoints; pending requests are shared across pages.
class SmartBinRoadDistances {
  SmartBinRoadDistances({
    this.source = const OsrmSmartBinRoadDistanceSource(),
    DateTime Function()? clock,
    this.successTtl = const Duration(minutes: 10),
    this.failureTtl = const Duration(minutes: 1),
    this.maxEntries = 500,
    Duration? minimumRequestInterval,
  }) : _clock = clock ?? DateTime.now,
       minimumRequestInterval =
           minimumRequestInterval ??
           (source is OsrmSmartBinRoadDistanceSource
               ? const Duration(seconds: 1)
               : Duration.zero);
  final SmartBinRoadDistanceSource source;
  final DateTime Function() _clock;
  final Duration successTtl, failureTtl;
  final int maxEntries;
  final Duration minimumRequestInterval;
  DateTime? _lastStarted;
  final _cache = <String, ({double? km, DateTime expires})>{};
  final _pending = <String, Future<double?>>{};
  Future<void>? _queue;
  int _generation = 0;

  String _key(LatLng origin, LatLng destination) =>
      '${origin.latitude},${origin.longitude}|${destination.latitude},${destination.longitude}';
  bool _valid(LatLng point) =>
      validMapCoordinates(point.latitude, point.longitude);

  bool hasFresh(LatLng origin, LatLng destination) {
    final entry = _cache[_key(origin, destination)];
    return entry != null && _clock().isBefore(entry.expires);
  }

  double? peek(LatLng origin, LatLng destination, {bool allowStale = false}) =>
      allowStale || hasFresh(origin, destination)
      ? _cache[_key(origin, destination)]?.km
      : null;

  Future<Map<String, double?>> load(
    LatLng origin,
    Map<String, LatLng> destinations,
  ) async {
    if (!_valid(origin)) return {for (final id in destinations.keys) id: null};
    final futures = <String, Future<double?>>{};
    final missing = <({String key, LatLng point, Completer<double?> done})>[];
    for (final item in destinations.entries) {
      final point = item.value;
      if (!_valid(point)) {
        futures[item.key] = Future.value();
        continue;
      }
      final key = _key(origin, point);
      if (hasFresh(origin, point)) {
        final entry = _cache.remove(key)!;
        _cache[key] = entry;
        futures[item.key] = Future.value(entry.km);
      } else if (_pending.containsKey(key)) {
        futures[item.key] = _pending[key]!;
      } else {
        final done = Completer<double?>();
        _pending[key] = done.future;
        futures[item.key] = done.future;
        missing.add((key: key, point: point, done: done));
      }
    }
    final generation = _generation;
    for (var start = 0; start < missing.length; start += 40) {
      final batch = missing.skip(start).take(40).toList();
      _queue = (_queue ?? Future<void>.value()).then((_) async {
        if (generation != _generation) {
          for (final item in batch) {
            item.done.complete(null);
          }
          return;
        }
        final lastStarted = _lastStarted;
        if (lastStarted != null) {
          final wait =
              minimumRequestInterval - _clock().difference(lastStarted);
          if (wait > Duration.zero) await Future<void>.delayed(wait);
        }
        if (generation != _generation) {
          for (final item in batch) {
            item.done.complete(null);
          }
          return;
        }
        _lastStarted = _clock();
        List<double?> results;
        try {
          results = await source
              .distances(origin, batch.map((b) => b.point).toList())
              .timeout(const Duration(seconds: 11));
        } catch (_) {
          results = [];
        }
        for (var i = 0; i < batch.length; i++) {
          final item = batch[i];
          final value = results.length == batch.length ? results[i] : null;
          final km = value != null && value.isFinite && value >= 0
              ? value
              : null;
          if (generation == _generation) {
            _cache.remove(item.key);
            _cache[item.key] = (
              km: km,
              expires: _clock().add(km == null ? failureTtl : successTtl),
            );
            while (_cache.length > maxEntries && _cache.isNotEmpty) {
              _cache.remove(_cache.keys.first);
            }
            _pending.remove(item.key);
          }
          item.done.complete(km);
        }
      });
    }
    final entries = await Future.wait(
      futures.entries.map((e) async => MapEntry(e.key, await e.value)),
    );
    return Map.fromEntries(entries);
  }

  void clear() {
    _generation++;
    _cache.clear();
    _pending.clear();
  }
}

/// One screen's current input snapshot. Late results for an old profile/location
/// cannot update its values. Realtime fill changes don't refetch road distances.
class SmartBinRoadDistanceController extends ChangeNotifier {
  SmartBinRoadDistanceController(this.cache);
  final SmartBinRoadDistances cache;
  Map<String, double?> values = {};
  bool loading = false;
  String? _signature;
  int _version = 0;
  bool _disposed = false;

  void update(LatLng? origin, Map<String, LatLng> destinations) {
    final ids = destinations.keys.toList()..sort();
    String coords(LatLng? p) => '${p?.latitude},${p?.longitude}';
    final signature =
        '${coords(origin)}|${ids.map((id) => '$id:${coords(destinations[id])}').join('|')}';
    final valid =
        origin != null &&
        validMapCoordinates(origin.latitude, origin.longitude);
    if (signature == _signature &&
        (!valid ||
            loading ||
            destinations.values.every(
              (p) =>
                  !validMapCoordinates(p.latitude, p.longitude) ||
                  cache.hasFresh(origin, p),
            ))) {
      return;
    }
    _signature = signature;
    final version = ++_version;
    values = valid
        ? {
            for (final id in ids)
              id: cache.peek(origin, destinations[id]!, allowStale: true),
          }
        : {};
    loading =
        valid &&
        destinations.isNotEmpty &&
        destinations.values.any((p) => !cache.hasFresh(origin, p));
    if (!valid || destinations.isEmpty) return;
    unawaited(
      cache.load(origin, destinations).then((result) {
        if (_disposed || version != _version) return;
        values = result;
        loading = false;
        notifyListeners();
      }),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _version++;
    super.dispose();
  }
}
