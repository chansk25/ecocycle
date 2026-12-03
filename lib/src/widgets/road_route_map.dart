import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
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
    this.radius = AppRadii.lg,
    this.pulseMoving = false,
    this.tileProvider,
  });

  final double radius;
  final bool pulseMoving;

  final LatLng origin;
  final LatLng destination;
  final List<MapPinData> pins;
  final double height;
  final RoadRoutingService? routingService;
  final double? originAccuracyMeters;
  final TileProvider? tileProvider;

  @override
  State<RoadRouteMap> createState() => _RoadRouteMapState();
}

class _RoadRouteMapState extends State<RoadRouteMap> {
  // Fetch a new road route only after this much movement, so frequent GPS
  // updates do not reset the map or flash the route away.
  static const _refetchAfterMeters = 120.0;

  RoadRoute? _route;
  bool _loading = false;
  int _requestId = 0;
  LatLng? _requestedOrigin;
  LatLng? _requestedDestination;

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
            _refetchAfterMeters;
    final changedStop = _requestedDestination != widget.destination;
    if (changedStop) _route = null;
    if (moved || changedStop) _request();
  }

  Future<void> _request() async {
    final id = ++_requestId;
    _requestedOrigin = widget.origin;
    _requestedDestination = widget.destination;
    _loading = true;
    RoadRoute? route;
    try {
      route = await (widget.routingService ?? const OsrmRoadRoutingService())
          .route(widget.origin, widget.destination);
    } catch (_) {
      route = null;
    }
    // Ignore answers to older requests; keep the last good route on failure.
    if (!mounted || id != _requestId) return;
    setState(() {
      _loading = false;
      if (route != null) _route = route;
    });
  }

  @override
  Widget build(BuildContext context) {
    final route = _route;
    final approximate =
        widget.originAccuracyMeters != null &&
        widget.originAccuracyMeters! > maxPreciseNavigationAccuracyMeters;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        EcoMap(
          center: LatLng(
            (widget.origin.latitude + widget.destination.latitude) / 2,
            (widget.origin.longitude + widget.destination.longitude) / 2,
          ),
          pins: widget.pins,
          movingPinIndex: widget.pins.indexWhere(
            (pin) => pin.point == widget.origin && pin.icon == AppIcons.truck,
          ),
          route: route?.points ?? const [],
          fitPins: true,
          height: widget.height,
          radius: widget.radius,
          pulseMoving: widget.pulseMoving,
          tileProvider: widget.tileProvider,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(
              route == null ? AppIcons.route : AppIcons.routeSolid,
              size: 17,
              color: route == null ? context.colors.muted : context.accent,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                route != null
                    ? '${approximate ? 'Approx. ' : ''}${(route.distanceMeters / 1000).toStringAsFixed(1)} km by road · about ${route.etaMinutes} min'
                    : _loading
                    ? 'Calculating road route...'
                    : 'Road route unavailable; showing locations only.',
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
            ),
          ],
        ),
        if (route != null)
          Text(
            approximate
                ? 'GPS accuracy about +/-${widget.originAccuracyMeters!.round()} m. Route starts from an approximate position; ETA excludes traffic.'
                : 'Route: OSRM / OpenStreetMap · ETA excludes live traffic.',
            style: TextStyle(color: context.colors.muted, fontSize: 11),
          ),
      ],
    );
  }
}
