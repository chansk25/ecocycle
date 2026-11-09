import 'dart:async';
import 'package:ecocycle/src/services/smart_bin_road_distances.dart';
import 'package:ecocycle/src/services/smart_bin_distance.dart';
import 'package:latlong2/latlong.dart';

/// Deterministic TEST fixture only. Production never uses this air-distance
/// approximation. Overrides deliberately model roads with a different ordering.
class FixtureRoadDistances implements SmartBinRoadDistanceSource {
  int calls = 0;
  final Map<String, double?> overrides = {};
  Completer<List<double?>>? pending;
  Object? error;
  final batches = <List<LatLng>>[];
  String key(LatLng point) => '${point.latitude},${point.longitude}';
  @override
  Future<List<double?>> distances(
    LatLng origin,
    List<LatLng> destinations,
  ) async {
    calls++;
    batches.add(destinations);
    if (error != null) throw error!;
    if (pending != null) return pending!.future;
    return destinations
        .map(
          (p) => overrides.containsKey(key(p))
              ? overrides[key(p)]
              : smartBinDistanceKm(origin, p.latitude, p.longitude),
        )
        .toList();
  }
}
