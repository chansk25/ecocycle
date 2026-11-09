import 'dart:async';
import 'dart:convert';

import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/services/road_routing_service.dart';
import 'package:ecocycle/src/services/smart_bin_position_source.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

const navigationBin = SmartBinRecord(
  id: 'bin-1',
  binCode: 'SB-JHR-001',
  name: 'SB-JHR-001',
  locationName: 'Campus collection point',
  address: '18 Jalan Maju, Segamat',
  latitude: 2.52,
  longitude: 102.82,
  fillLevel: 20,
  status: 'normal',
  sensorBattery: 0,
);

class NavigationGps implements SmartBinPositionSource {
  NavigationGps(this.sample);
  PositionSample sample;
  Object? error;
  Completer<PositionSample>? pending;
  int reads = 0;
  final changes = StreamController<PositionSample>.broadcast();
  @override
  Future<PositionSample> current() async {
    reads++;
    if (error != null) throw error!;
    return pending?.future ?? sample;
  }

  @override
  Stream<PositionSample> updates() => changes.stream;
}

class NavigationRoutes implements RoadRoutingService {
  NavigationRoutes(this.result);
  RoadRoute? result;
  Object? error;
  Completer<RoadRoute?>? pending;
  final requests = <(LatLng, LatLng)>[];
  @override
  Future<RoadRoute?> route(LatLng origin, LatLng destination) =>
      directions(origin, destination);
  @override
  Future<RoadRoute?> directions(LatLng origin, LatLng destination) async {
    requests.add((origin, destination));
    if (error != null) throw error!;
    return pending?.future ?? result;
  }
}

RoadRoute navigationRoute({LatLng origin = const LatLng(2.51, 102.81)}) =>
    RoadRoute(
      points: [origin, navigationBin.point],
      distanceMeters: 2400,
      durationSeconds: 480,
      steps: [
        RoadStep(type: 'depart', point: origin, distanceMeters: 500),
        const RoadStep(
          type: 'turn',
          modifier: 'left',
          roadName: 'Jalan Maju',
          point: LatLng(2.515, 102.815),
          distanceMeters: 1900,
        ),
        RoadStep(type: 'arrive', point: navigationBin.point, distanceMeters: 0),
      ],
    );

class NavigationTiles extends TileProvider {
  final image = MemoryImage(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    ),
  );
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      image;
}
