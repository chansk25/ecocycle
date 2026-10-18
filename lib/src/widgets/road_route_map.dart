import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../models/app_models.dart';
import '../services/road_routing_service.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';
import 'eco_map.dart';

class RoadRouteMap extends StatefulWidget {
  const RoadRouteMap({
    super.key,
    required this.origin,
    required this.destination,
    required this.pins,
    this.height = 285,
    this.routingService,
    this.originAccuracyMeters,
  });

  final LatLng origin;
  final LatLng destination;
  final List<MapPinData> pins;
  final double height;
  final RoadRoutingService? routingService;
  final double? originAccuracyMeters;

  @override
  State<RoadRouteMap> createState() => _RoadRouteMapState();
}

class _RoadRouteMapState extends State<RoadRouteMap> {
  Future<RoadRoute?>? _route;
  LatLng? _requestedOrigin;
  LatLng? _requestedDestination;
  DateTime? _requestedAt;

  @override
  void initState() {
    super.initState();
    _request();
  }

  @override
  void didUpdateWidget(covariant RoadRouteMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final moved =
        _requestedOrigin == null ||
        const Distance().as(
              LengthUnit.Meter,
              _requestedOrigin!,
              widget.origin,
            ) >
            120;
    final changedStop = _requestedDestination != widget.destination;
    final expired =
        _requestedAt == null ||
        DateTime.now().difference(_requestedAt!) > const Duration(seconds: 45);
    if (moved || changedStop || expired) _request();
  }

  void _request() {
    _requestedOrigin = widget.origin;
    _requestedDestination = widget.destination;
    _requestedAt = DateTime.now();
    _route = (widget.routingService ?? const OsrmRoadRoutingService())
        .route(widget.origin, widget.destination)
        .catchError((Object _) => null);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<RoadRoute?>(
    future: _route,
    builder: (context, snapshot) {
      final route = snapshot.connectionState == ConnectionState.done
          ? snapshot.data
          : null;
      final approximate =
          widget.originAccuracyMeters != null &&
          widget.originAccuracyMeters! > maxPreciseNavigationAccuracyMeters;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          EcoMap(
            key: ValueKey(route == null ? 'route-pins' : 'route-road'),
            center: LatLng(
              (widget.origin.latitude + widget.destination.latitude) / 2,
              (widget.origin.longitude + widget.destination.longitude) / 2,
            ),
            pins: widget.pins,
            route: route?.points ?? const [],
            fitPins: true,
            height: widget.height,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                route == null ? AppIcons.route : AppIcons.routeSolid,
                size: 17,
                color: route == null ? AppColors.muted : AppColors.green,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  route != null
                      ? '${approximate ? 'Approx. ' : ''}${(route.distanceMeters / 1000).toStringAsFixed(1)} km by road · about ${route.etaMinutes} min'
                      : snapshot.connectionState == ConnectionState.waiting
                      ? 'Calculating road route...'
                      : 'Road route unavailable; showing locations only.',
                  style: const TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ),
            ],
          ),
          if (route != null)
            Text(
              approximate
                  ? 'GPS accuracy about +/-${widget.originAccuracyMeters!.round()} m. Route starts from an approximate position; ETA excludes traffic.'
                  : 'Route: OSRM / OpenStreetMap · ETA excludes live traffic.',
              style: const TextStyle(color: AppColors.muted, fontSize: 11),
            ),
        ],
      );
    },
  );
}
