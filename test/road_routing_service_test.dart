import 'package:ecocycle/src/services/road_routing_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';

void main() {
  const origin = LatLng(3.1390, 101.6869);
  const destination = LatLng(3.1500, 101.7000);

  test('OSRM route parses GeoJSON lon/lat and road metrics', () async {
    final client = MockClient((request) async {
      expect(request.url.path, contains('/route/v1/driving/'));
      expect(request.url.path, contains('101.6869,3.139'));
      expect(request.url.queryParameters['geometries'], 'geojson');
      return http.Response('''{
        "code":"Ok","routes":[{
          "distance":2420.5,"duration":450,
          "geometry":{"type":"LineString","coordinates":[
            [101.6869,3.1390],[101.6900,3.1450],[101.7000,3.1500]
          ]}
        }]
      }''', 200);
    });
    addTearDown(client.close);

    final result = await OsrmRoadRoutingService(
      client: client,
    ).route(origin, destination);

    expect(result, isNotNull);
    expect(result!.points.first, origin);
    expect(result.points.last, destination);
    expect(result.distanceMeters, 2420.5);
    expect(result.etaMinutes, 8);
  });

  test(
    'OSRM directions preserve maneuver steps for in-app navigation',
    () async {
      final client = MockClient((request) async {
        expect(request.url.queryParameters['steps'], 'true');
        expect(request.url.queryParameters['overview'], 'full');
        return http.Response('''{
        "code":"Ok","routes":[{
          "distance":2420.5,"duration":450,
          "geometry":{"type":"LineString","coordinates":[
            [101.6869,3.1390],[101.6900,3.1450],[101.7000,3.1500]
          ]},
          "legs":[{"steps":[
            {"distance":500,"name":"Jalan Ampang",
             "maneuver":{"type":"depart","location":[101.6869,3.1390]}},
            {"distance":1500,"name":"Jalan Maju",
             "maneuver":{"type":"turn","modifier":"left",
                         "location":[101.6900,3.1450]}},
            {"distance":0,"name":"",
             "maneuver":{"type":"arrive","location":[101.7000,3.1500]}}
          ]}]
        }]
      }''', 200);
      });
      addTearDown(client.close);
      final route = await OsrmRoadRoutingService(
        client: client,
      ).directions(origin, destination);
      expect(route, isNotNull);
      expect(route!.steps, hasLength(3));
      expect(route.steps.first.distanceMeters, 500);
      expect(route.steps[1].instruction, 'Turn left onto Jalan Maju');
      expect(route.steps.last.instruction, 'Arrive at the pickup point');
    },
  );

  test(
    'missing navigation steps fail closed instead of inventing guidance',
    () async {
      final client = MockClient(
        (_) async => http.Response('''{
      "code":"Ok","routes":[{"distance":100,"duration":30,
      "geometry":{"type":"LineString","coordinates":[
        [101.6869,3.1390],[101.7000,3.1500]
      ]}}]
    }''', 200),
      );
      addTearDown(client.close);
      expect(
        await OsrmRoadRoutingService(
          client: client,
        ).directions(origin, destination),
        isNull,
      );
    },
  );

  test('OSRM no-route response never invents a straight line', () async {
    final client = MockClient(
      (_) async => http.Response('{"code":"NoRoute","routes":[]}', 200),
    );
    addTearDown(client.close);
    expect(
      await OsrmRoadRoutingService(client: client).route(origin, destination),
      isNull,
    );
  });

  test(
    'guidance advances maneuvers with GPS progress and rejects off-route GPS',
    () {
      const route = RoadRoute(
        points: [LatLng(2.0, 102.0), LatLng(2.01, 102.0), LatLng(2.02, 102.0)],
        distanceMeters: 2400,
        durationSeconds: 480,
        steps: [
          RoadStep(
            type: 'depart',
            point: LatLng(2.0, 102.0),
            distanceMeters: 1200,
          ),
          RoadStep(
            type: 'turn',
            modifier: 'left',
            point: LatLng(2.01, 102.0),
            distanceMeters: 1200,
          ),
          RoadStep(
            type: 'arrive',
            point: LatLng(2.02, 102.0),
            distanceMeters: 0,
          ),
        ],
      );
      final start = route.guidanceAt(const LatLng(2.0, 102.0));
      expect(start?.nextStep?.instruction, 'Turn left');
      expect(start?.distanceToNextMeters, 1200);
      final afterTurn = route.guidanceAt(const LatLng(2.015, 102.0));
      expect(afterTurn?.nextStep?.instruction, 'Arrive at the pickup point');
      expect(afterTurn!.remainingMeters, closeTo(600, 10));
      expect(afterTurn.etaMinutes, 2);
      expect(route.guidanceAt(const LatLng(2.015, 102.005)), isNull);
    },
  );

  test('Malformed route coordinates are not displayed', () async {
    final client = MockClient(
      (_) async => http.Response('''{
      "code":"Ok","routes":[{"distance":100,"duration":30,
      "geometry":{"type":"LineString","coordinates":[[999,3],[101,4]]}}
    ]}''', 200),
    );
    addTearDown(client.close);
    expect(
      await OsrmRoadRoutingService(client: client).route(origin, destination),
      isNull,
    );
  });
}
