import 'dart:async';

import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:ecocycle/src/services/road_routing_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/road_route_map.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

const _phone = MarketplaceProduct(
  productId: 'p1',
  itemId: 'i1',
  refurbishmentId: 'r1',
  productName: 'Apple iPhone 13 128GB',
  price: 1199,
  productStatus: 'available',
  stockQuantity: 1,
  category: 'Smartphone',
  brand: 'Apple',
  grade: 'A',
  capacity: '128GB',
  warrantyMonths: 3,
  batteryHealth: 90,
  diagnostics: 'All basic checks passed',
);

class _CountingStore implements MarketplaceStore {
  int loads = 0;
  List<MarketplaceProduct> listings = const [_phone];

  @override
  Future<List<MarketplaceProduct>> loadProducts({bool admin = false}) async {
    loads++;
    return listings;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ControlledRoutes implements RoadRoutingService {
  final requests = <Completer<RoadRoute?>>[];

  @override
  Future<RoadRoute?> route(LatLng origin, LatLng destination) {
    final request = Completer<RoadRoute?>();
    requests.add(request);
    return request.future;
  }

  @override
  Future<RoadRoute?> directions(LatLng origin, LatLng destination) =>
      route(origin, destination);
}

const _pickup = LatLng(2.5200, 102.8200);

RoadRoute _route(double km) => RoadRoute(
  points: const [LatLng(2.5100, 102.8100), _pickup],
  distanceMeters: km * 1000,
  durationSeconds: 300,
);

Widget _map(LatLng origin, _ControlledRoutes routes) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(
    body: SingleChildScrollView(
      child: RoadRouteMap(
        origin: origin,
        destination: _pickup,
        pins: const [],
        routingService: routes,
      ),
    ),
  ),
);

void main() {
  testWidgets('home preview reloads listings on each home visit', (
    tester,
  ) async {
    final store = _CountingStore();
    Widget preview(int visit) => MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: MarketplacePreview(
          store: store,
          refreshKey: visit,
          onOpen: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(preview(0));
    await tester.pumpAndSettle();
    expect(store.loads, 1);
    expect(find.text('Apple iPhone 13 128GB'), findsOneWidget);

    store.listings = const [];
    await tester.pumpWidget(preview(1));
    await tester.pumpAndSettle();
    expect(store.loads, 2);
    expect(find.text('Apple iPhone 13 128GB'), findsNothing);
  });

  testWidgets('route map keeps its route while GPS updates arrive', (
    tester,
  ) async {
    final routes = _ControlledRoutes();
    await tester.pumpWidget(_map(const LatLng(2.5100, 102.8100), routes));
    routes.requests.single.complete(_route(1.6));
    await tester.pumpAndSettle();
    expect(find.textContaining('1.6 km by road'), findsOneWidget);

    // A small move does not refetch or blank the route.
    await tester.pumpWidget(_map(const LatLng(2.5104, 102.8100), routes));
    await tester.pump();
    expect(routes.requests, hasLength(1));
    expect(find.textContaining('1.6 km by road'), findsOneWidget);

    // A real move refetches, and the old route stays until the new one lands.
    await tester.pumpWidget(_map(const LatLng(2.5150, 102.8150), routes));
    await tester.pump();
    expect(routes.requests, hasLength(2));
    expect(find.textContaining('1.6 km by road'), findsOneWidget);
    routes.requests.last.complete(_route(0.8));
    await tester.pumpAndSettle();
    expect(find.textContaining('0.8 km by road'), findsOneWidget);
  });
}
