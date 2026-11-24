import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

const maxApproximateRouteAccuracyMeters = 500.0;
const maxPreciseNavigationAccuracyMeters = 100.0;

class RoadRoute {
  const RoadRoute({
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
    this.steps = const [],
  });

  final List<LatLng> points;
  final double distanceMeters;
  final double durationSeconds;
  final List<RoadStep> steps;

  int get etaMinutes => (durationSeconds / 60).ceil();

  RoadGuidance? guidanceAt(LatLng position, {double maxOffsetMeters = 100}) {
    if (points.length < 2 || steps.isEmpty) return null;
    const distance = Distance();
    final longitudeScale = math.cos(position.latitude * math.pi / 180);
    var geometryLength = 0.0;
    var nearestOffset = double.infinity;
    var nearestProgress = 0.0;
    var nearestSegment = 0;
    var nearestFraction = 0.0;
    for (var i = 0; i < points.length - 1; i++) {
      final start = points[i];
      final end = points[i + 1];
      final dx = (end.longitude - start.longitude) * longitudeScale * 111320;
      final dy = (end.latitude - start.latitude) * 111320;
      final px =
          (position.longitude - start.longitude) * longitudeScale * 111320;
      final py = (position.latitude - start.latitude) * 111320;
      final squaredLength = dx * dx + dy * dy;
      final fraction = squaredLength == 0
          ? 0.0
          : ((px * dx + py * dy) / squaredLength).clamp(0.0, 1.0);
      final offset = math.sqrt(
        math.pow(px - fraction * dx, 2) + math.pow(py - fraction * dy, 2),
      );
      final segmentLength = distance.as(LengthUnit.Meter, start, end);
      if (offset < nearestOffset) {
        nearestOffset = offset;
        nearestProgress = geometryLength + segmentLength * fraction;
        nearestSegment = i;
        nearestFraction = fraction;
      }
      geometryLength += segmentLength;
    }
    if (geometryLength <= 0 || nearestOffset > maxOffsetMeters) return null;
    final travelled = (nearestProgress / geometryLength * distanceMeters).clamp(
      0.0,
      distanceMeters,
    );
    var maneuverDistance = 0.0;
    RoadStep? next;
    double? distanceToNext;
    for (var i = 0; i < steps.length; i++) {
      if (i > 0) maneuverDistance += steps[i - 1].distanceMeters;
      final step = steps[i];
      if (step.type == 'depart' || step.type == 'notification') continue;
      if (step.type == 'arrive') maneuverDistance = distanceMeters;
      if (maneuverDistance >= travelled - 10 || step.type == 'arrive') {
        next = step;
        distanceToNext = math.max(0.0, maneuverDistance - travelled);
        break;
      }
    }
    final remaining = math.max(0.0, distanceMeters - travelled);
    final segmentStart = points[nearestSegment];
    final segmentEnd = points[nearestSegment + 1];
    final matchedPoint = LatLng(
      segmentStart.latitude +
          (segmentEnd.latitude - segmentStart.latitude) * nearestFraction,
      segmentStart.longitude +
          (segmentEnd.longitude - segmentStart.longitude) * nearestFraction,
    );
    final remainingSeconds = distanceMeters <= 0
        ? 0.0
        : durationSeconds * remaining / distanceMeters;
    return RoadGuidance(
      nextStep: next,
      distanceToNextMeters: distanceToNext,
      remainingMeters: remaining,
      etaMinutes: (remainingSeconds / 60).ceil(),
      remainingSeconds: remainingSeconds,
      travelledPoints: [...points.take(nearestSegment + 1), matchedPoint],
      remainingPoints: [matchedPoint, ...points.skip(nearestSegment + 1)],
    );
  }
}

class RoadGuidance {
  const RoadGuidance({
    required this.nextStep,
    required this.distanceToNextMeters,
    required this.remainingMeters,
    required this.etaMinutes,
    this.remainingSeconds = 0,
    this.travelledPoints = const [],
    this.remainingPoints = const [],
  });

  final RoadStep? nextStep;
  final double? distanceToNextMeters;
  final double remainingMeters;
  final int etaMinutes;
  final double remainingSeconds;
  final List<LatLng> travelledPoints, remainingPoints;
}

class RoadStep {
  const RoadStep({
    required this.type,
    required this.point,
    required this.distanceMeters,
    this.modifier,
    this.roadName,
    this.exit,
  });

  final String type;
  final String? modifier;
  final String? roadName;
  final int? exit;
  final LatLng point;
  final double distanceMeters;

  String get instruction {
    final direction = switch (modifier) {
      'sharp left' => 'sharp left',
      'slight left' => 'slightly left',
      'left' => 'left',
      'sharp right' => 'sharp right',
      'slight right' => 'slightly right',
      'right' => 'right',
      'uturn' => 'around',
      _ => 'straight',
    };
    final road = roadName == null || roadName!.trim().isEmpty
        ? ''
        : ' onto ${roadName!.trim()}';
    return switch (type) {
      'arrive' => 'Arrive at the pickup point',
      'depart' => 'Head toward the pickup point',
      'turn' || 'end of road' || 'roundabout turn' =>
        direction == 'straight'
            ? 'Continue$road'
            : direction == 'around'
            ? 'Make a U-turn$road'
            : 'Turn $direction$road',
      'merge' => 'Merge $direction$road',
      'on ramp' => 'Take the ramp $direction$road',
      'off ramp' => 'Take the exit $direction$road',
      'fork' => 'Keep $direction$road',
      'roundabout' || 'rotary' =>
        exit == null
            ? 'Enter the roundabout'
            : 'Take exit $exit at the roundabout',
      'exit roundabout' || 'exit rotary' => 'Exit the roundabout$road',
      'new name' || 'continue' => 'Continue$road',
      _ => 'Follow the highlighted route',
    };
  }
}

abstract class RoadRoutingService {
  Future<RoadRoute?> route(LatLng origin, LatLng destination);

  Future<RoadRoute?> directions(LatLng origin, LatLng destination) =>
      route(origin, destination);
}

class OsrmRoadRoutingService implements RoadRoutingService {
  const OsrmRoadRoutingService({this.client});

  final http.Client? client;

  static const baseUrl = String.fromEnvironment(
    'ROUTING_BASE_URL',
    defaultValue: 'https://router.project-osrm.org',
  );

  @override
  Future<RoadRoute?> route(LatLng origin, LatLng destination) =>
      _fetch(origin, destination, withSteps: false);

  @override
  Future<RoadRoute?> directions(LatLng origin, LatLng destination) =>
      _fetch(origin, destination, withSteps: true);

  Future<RoadRoute?> _fetch(
    LatLng origin,
    LatLng destination, {
    required bool withSteps,
  }) async {
    final coordinates =
        '${origin.longitude},${origin.latitude};'
        '${destination.longitude},${destination.latitude}';
    final uri = Uri.parse(
      '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/route/v1/driving/'
      '$coordinates?overview=${withSteps ? 'full' : 'simplified'}'
      '&geometries=geojson&steps=$withSteps',
    );
    final headers = kIsWeb
        ? <String, String>{}
        : {'User-Agent': 'EcoCycle-FYP/1.0'};
    final response =
        await (client == null
                ? http.get(uri, headers: headers)
                : client!.get(uri, headers: headers))
            .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return null;
    final body = jsonDecode(response.body);
    if (body is! Map || body['code'] != 'Ok') return null;
    final routes = body['routes'];
    if (routes is! List || routes.isEmpty || routes.first is! Map) return null;
    final first = routes.first as Map;
    final geometry = first['geometry'];
    if (geometry is! Map || geometry['type'] != 'LineString') return null;
    final coordinatesJson = geometry['coordinates'];
    if (coordinatesJson is! List || coordinatesJson.length < 2) return null;
    final points = <LatLng>[];
    for (final coordinate in coordinatesJson) {
      if (coordinate is! List ||
          coordinate.length < 2 ||
          coordinate[0] is! num ||
          coordinate[1] is! num) {
        return null;
      }
      final point = LatLng(
        (coordinate[1] as num).toDouble(),
        (coordinate[0] as num).toDouble(),
      );
      if (point.latitude.abs() > 90 || point.longitude.abs() > 180) return null;
      points.add(point);
    }
    final distance = first['distance'];
    final duration = first['duration'];
    if (distance is! num || duration is! num || distance < 0 || duration < 0) {
      return null;
    }
    final steps = <RoadStep>[];
    if (withSteps) {
      final legs = first['legs'];
      if (legs is! List || legs.isEmpty || legs.first is! Map) return null;
      final rawSteps = (legs.first as Map)['steps'];
      if (rawSteps is! List || rawSteps.isEmpty) return null;
      for (final raw in rawSteps) {
        if (raw is! Map || raw['maneuver'] is! Map) return null;
        final maneuver = raw['maneuver'] as Map;
        final location = maneuver['location'];
        final stepDistance = raw['distance'];
        if (location is! List ||
            location.length < 2 ||
            location[0] is! num ||
            location[1] is! num ||
            stepDistance is! num ||
            stepDistance < 0 ||
            maneuver['type'] is! String) {
          return null;
        }
        final point = LatLng(
          (location[1] as num).toDouble(),
          (location[0] as num).toDouble(),
        );
        if (point.latitude.abs() > 90 || point.longitude.abs() > 180) {
          return null;
        }
        steps.add(
          RoadStep(
            type: maneuver['type'] as String,
            modifier: maneuver['modifier'] as String?,
            roadName: raw['name'] as String?,
            exit: (maneuver['exit'] as num?)?.toInt(),
            point: point,
            distanceMeters: stepDistance.toDouble(),
          ),
        );
      }
    }
    return RoadRoute(
      points: points,
      distanceMeters: distance.toDouble(),
      durationSeconds: duration.toDouble(),
      steps: steps,
    );
  }
}
