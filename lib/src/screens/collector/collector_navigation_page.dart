import 'package:ecocycle/src/widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../models/home_collection_data.dart';
import '../../models/pickup_tracking_data.dart';
import '../../services/collector_position_source.dart';
import '../../services/road_routing_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';

/// Marks arrival with the reading shown on screen. [demo] asks the server to
/// skip the distance check (debug builds only, while the server allows it).
typedef ArrivalCallback =
    Future<bool> Function(PositionSample? position, {bool demo});

class CollectorNavigationPage extends StatefulWidget {
  const CollectorNavigationPage({
    super.key,
    required this.job,
    required this.positionSource,
    this.routingService,
    this.onMarkArrival,
    this.jobsStream,
    this.onTaskClosed,
  });

  final CollectionJob job;
  final CollectorPositionSource positionSource;
  final RoadRoutingService? routingService;
  final ArrivalCallback? onMarkArrival;
  final Stream<List<CollectionJob>>? jobsStream;
  final Future<void> Function()? onTaskClosed;

  @override
  State<CollectorNavigationPage> createState() =>
      _CollectorNavigationPageState();
}

class _CollectorNavigationPageState extends State<CollectorNavigationPage> {
  // Same limits the server applies in collector_mark_arrival.
  static const _arrivalRadiusMeters = 200.0;
  static const _arrivalAccuracyMeters = maxPreciseNavigationAccuracyMeters;
  static const _demoArrivalEnabled = kDebugMode;
  final _mapController = MapController();
  StreamSubscription<PositionSample>? _positionSubscription;
  StreamSubscription<List<CollectionJob>>? _jobsSubscription;
  Timer? _clock;
  PositionSample? _position;
  RoadRoute? _route;
  LatLng? _requestedOrigin;
  DateTime? _requestedAt;
  String? _locationError;
  String? _routeError;
  bool _mapReady = false;
  bool _following = true;
  bool _routing = false;
  bool _arriving = false;
  bool _taskClosed = false;
  int _requestId = 0;

  LatLng get _destination => widget.job.pickupPoint!;
  RoadRoutingService get _routingService =>
      widget.routingService ?? const OsrmRoadRoutingService();

  @override
  void initState() {
    super.initState();
    unawaited(_startGps());
    _jobsSubscription = widget.jobsStream?.listen((jobs) {
      final matches = jobs.where(
        (job) => job.bookingId == widget.job.bookingId,
      );
      if (matches.isEmpty ||
          !const {'assigned', 'en_route'}.contains(matches.first.taskStatus)) {
        if (!mounted || _taskClosed) return;
        setState(() {
          _taskClosed = true;
          _route = null;
        });
        _requestId++;
        unawaited(_positionSubscription?.cancel());
        if (widget.onTaskClosed != null) {
          unawaited(widget.onTaskClosed!().catchError((Object _) {}));
        }
      }
    });
    _clock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _requestId++;
    _clock?.cancel();
    unawaited(_positionSubscription?.cancel());
    unawaited(_jobsSubscription?.cancel());
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _startGps() async {
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    if (mounted) setState(() => _locationError = null);
    try {
      final current = await widget.positionSource.current();
      if (!mounted || _taskClosed) return;
      _usePosition(current);
      _positionSubscription = widget.positionSource.updates().listen(
        _usePosition,
        onError: (Object error) {
          if (mounted) {
            _requestId++;
            _requestedAt = null;
            setState(() {
              _position = null;
              _route = null;
              _routing = false;
              _locationError = _positionMessage(error);
            });
          }
        },
      );
    } catch (error) {
      if (mounted) {
        _requestId++;
        _requestedAt = null;
        setState(() {
          _position = null;
          _route = null;
          _routing = false;
          _locationError = _positionMessage(error);
        });
      }
    }
  }

  String _positionMessage(Object error) => error is PositionSourceException
      ? error.message
      : 'Current GPS is unavailable. Check Location permission and try again.';

  void _usePosition(PositionSample sample) {
    if (!mounted || _taskClosed) return;
    setState(() {
      _position = sample;
      _locationError = null;
    });
    if (_mapReady && _following) {
      final camera = _mapController.camera;
      // The marker and distance update for every fix. Ignore GPS jitter when following.
      if (const Distance().as(LengthUnit.Meter, camera.center, sample.point) >=
          8) {
        _mapController.move(sample.point, camera.zoom);
      }
    }
    if (!_hasRouteGps(sample) || _routing) return;
    final now = DateTime.now();
    final elapsed = _requestedAt == null
        ? const Duration(days: 1)
        : now.difference(_requestedAt!);
    final moved = _requestedOrigin == null
        ? double.infinity
        : const Distance().as(
            LengthUnit.Meter,
            _requestedOrigin!,
            sample.point,
          );
    final offRoute =
        _route != null &&
        _route!.guidanceAt(
              sample.point,
              maxOffsetMeters: _routeTolerance(sample),
            ) ==
            null;
    if (_requestedAt == null ||
        (_route == null && elapsed >= const Duration(seconds: 10)) ||
        (offRoute && elapsed >= const Duration(seconds: 10)) ||
        elapsed >= const Duration(seconds: 60) ||
        (elapsed >= const Duration(seconds: 25) && moved >= 80)) {
      unawaited(_requestRoute(sample.point));
    }
  }

  bool _hasRouteGps(PositionSample sample) =>
      sample.accuracyMeters.isFinite &&
      sample.accuracyMeters >= 0 &&
      sample.accuracyMeters <= maxApproximateRouteAccuracyMeters &&
      DateTime.now().difference(sample.sampledAt).inSeconds <= 40;

  bool _hasPreciseGps(PositionSample sample) =>
      _hasRouteGps(sample) &&
      sample.accuracyMeters <= maxPreciseNavigationAccuracyMeters;

  double _routeTolerance(PositionSample sample) =>
      (sample.accuracyMeters * 2).clamp(60.0, 1000.0);

  Future<void> _requestRoute(LatLng origin) async {
    if (_taskClosed) return;
    final id = ++_requestId;
    _requestedAt = DateTime.now();
    _requestedOrigin = origin;
    setState(() {
      _routing = true;
      _routeError = null;
    });
    try {
      final result = await _routingService.directions(origin, _destination);
      if (!mounted || _taskClosed || id != _requestId) return;
      setState(() {
        _route = result;
        _routeError = result == null
            ? 'Road route unavailable. Check the pickup pin and connection.'
            : null;
      });
    } catch (_) {
      if (!mounted || _taskClosed || id != _requestId) return;
      setState(() {
        _route = null;
        _routeError = 'Road route unavailable. Retry when connected.';
      });
    } finally {
      if (mounted && !_taskClosed && id == _requestId) {
        setState(() => _routing = false);
      }
    }
  }

  void _recenter() {
    setState(() => _following = true);
    if (_mapReady && _position != null) {
      _mapController.move(_position!.point, 16);
    }
  }

  void _showWholeRoute() {
    final route = _route;
    if (!_mapReady || route == null) return;
    setState(() => _following = false);
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: route.points,
        padding: const EdgeInsets.fromLTRB(35, 125, 35, 275),
      ),
    );
  }

  Future<void> _markArrival({bool demo = false}) async {
    if (widget.onMarkArrival == null || _arriving || _taskClosed) return;
    setState(() => _arriving = true);
    try {
      final success = await widget.onMarkArrival!(_position, demo: demo);
      if (success && mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _arriving = false);
    }
  }

  Future<void> _confirmDemoArrival() async {
    if (widget.onMarkArrival == null || _arriving || _taskClosed) return;
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        title: const Text('Demo arrival'),
        content: const Text(
          'This skips the GPS distance check and marks this pickup as arrived '
          'in Supabase. Use only for a demo.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Mark arrived'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _markArrival(demo: true);
  }

  double? get _directDistance {
    final position = _position;
    if (position == null) return null;
    return const Distance().as(LengthUnit.Meter, position.point, _destination);
  }

  bool get _nearPickup =>
      _position != null &&
      _hasRouteGps(_position!) &&
      _position!.accuracyMeters <= _arrivalAccuracyMeters &&
      (_directDistance ?? double.infinity) <= _arrivalRadiusMeters;

  String get _arrivalHint {
    final position = _position;
    if (position == null) return 'Waiting for your current GPS position.';
    final distance = _directDistance;
    final distanceText = distance == null
        ? 'Pickup distance unavailable.'
        : '${_distanceText(distance)} straight-line from pickup.';
    if (!_hasRouteGps(position)) {
      return '$distanceText Waiting for a fresh GPS reading.';
    }
    if (position.accuracyMeters > _arrivalAccuracyMeters) {
      return '$distanceText GPS accuracy must be +/-${_arrivalAccuracyMeters.round()} m or better.';
    }
    if (distance == null || distance > _arrivalRadiusMeters) {
      return '$distanceText Move within 200 m to mark arrival.';
    }
    return '$distanceText Arrival can now be marked.';
  }

  @override
  Widget build(BuildContext context) {
    final position = _position;
    final routeGpsReady = position != null && _hasRouteGps(position);
    final preciseGpsReady = position != null && _hasPreciseGps(position);
    final guidance = routeGpsReady && _route != null
        ? _route!.guidanceAt(
            position.point,
            maxOffsetMeters: _routeTolerance(position),
          )
        : null;
    final routeVisible = guidance != null && !_taskClosed;
    final guidanceReady = routeVisible && preciseGpsReady && !_routing;
    final routeMetricsReady = routeVisible && !_routing;
    final next = guidanceReady ? guidance.nextStep : null;
    final distanceToNext = guidanceReady ? guidance.distanceToNextMeters : null;
    final topStatus = _taskClosed
        ? 'This pickup is no longer active'
        : next?.instruction ??
              _locationError ??
              (!routeGpsReady
                  ? position == null
                        ? 'Finding your GPS position...'
                        : 'GPS is too inaccurate or stale for a road route.'
                  : _routeError ??
                        (_routing
                            ? 'Calculating road route...'
                            : routeVisible && !preciseGpsReady
                            ? 'Approximate route only. Wait for more accurate GPS for turn guidance.'
                            : _route != null && !routeVisible
                            ? 'GPS position changed. Recalculating route...'
                            : 'Calculating road route...'));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Navigate to pickup'),
        actions: [
          IconButton(
            tooltip: 'Refresh road route',
            onPressed: !routeGpsReady || _routing || _taskClosed
                ? null
                : () => _requestRoute(position.point),
            icon: const Icon(AppIcons.refresh),
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: position?.point ?? _destination,
              initialZoom: 15,
              minZoom: 4,
              maxZoom: 18,
              onMapReady: () {
                _mapReady = true;
                if (_following && _position != null) _recenter();
              },
              onPositionChanged: (_, hasGesture) {
                if (hasGesture && _following && mounted) {
                  setState(() => _following = false);
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.example.ecocycle',
              ),
              if (routeVisible)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: _route!.points,
                      strokeWidth: 6,
                      color: AppColors.green,
                    ),
                  ],
                ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: _destination,
                    width: 48,
                    height: 48,
                    child: Icon(
                      AppIcons.mapPinSolid,
                      color: context.colors.green,
                      size: 44,
                    ),
                  ),
                  if (position != null)
                    Marker(
                      point: position.point,
                      width: 32,
                      height: 32,
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.blue,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: context.colors.panel,
                            width: 4,
                          ),
                          boxShadow: const [
                            BoxShadow(color: Colors.black26, blurRadius: 8),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const RichAttributionWidget(
                attributions: [
                  TextSourceAttribution('OpenStreetMap contributors'),
                ],
              ),
            ],
          ),
          Positioned(
            top: 12,
            left: 14,
            right: 14,
            child: SafeArea(
              bottom: false,
              child: Material(
                elevation: 3,
                color: AppColors.ink,
                borderRadius: BorderRadius.circular(AppRadii.md),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        next == null ? AppIcons.route : _stepIcon(next),
                        color: Colors.white,
                        size: 29,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              topStatus,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            if (distanceToNext != null)
                              Text(
                                'In about ${_distanceText(distanceToNext)}',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 15,
            bottom: widget.onMarkArrival == null || _taskClosed
                ? 205
                : _demoArrivalEnabled
                ? 365
                : 300,
            child: Column(
              children: [
                FloatingActionButton.small(
                  heroTag: 'nav-follow',
                  tooltip: _following ? 'Following GPS' : 'Recenter on my GPS',
                  onPressed: _recenter,
                  child: Icon(
                    _following
                        ? AppIcons.currentLocation
                        : AppIcons.currentLocation,
                  ),
                ),
                if (routeVisible) ...[
                  const SizedBox(height: 8),
                  FloatingActionButton.small(
                    heroTag: 'nav-whole-route',
                    tooltip: 'Show whole route',
                    onPressed: _showWholeRoute,
                    child: const Icon(AppIcons.route),
                  ),
                ],
                if (_locationError != null) ...[
                  const SizedBox(height: 8),
                  FloatingActionButton.small(
                    heroTag: 'nav-retry-gps',
                    tooltip: 'Retry GPS',
                    onPressed: _startGps,
                    child: const Icon(AppIcons.locating),
                  ),
                ],
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Material(
                elevation: 6,
                color: context.colors.panel,
                child: RefreshIndicator(
                  onRefresh: () async {
                    if (_routing || _taskClosed || _arriving) return;
                    if (routeGpsReady) {
                      await _requestRoute(position.point);
                    } else {
                      await _startGps();
                    }
                  },
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: ClampingScrollPhysics(),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(17, 13, 17, 13),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.job.customerName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 17,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            widget.job.pickupAddress,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: context.colors.muted),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Icon(
                                AppIcons.route,
                                size: 18,
                                color: routeMetricsReady
                                    ? context.colors.green
                                    : context.colors.muted,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  _taskClosed
                                      ? 'Close navigation and check your tasks.'
                                      : routeMetricsReady
                                      ? '${preciseGpsReady ? '' : 'Approx. '}${_distanceText(guidance.remainingMeters)} remaining · about ${guidance.etaMinutes} min'
                                      : _routing
                                      ? 'Updating road route...'
                                      : _routeError ??
                                            'Road guidance unavailable',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (position != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              'GPS accuracy about +/-${position.accuracyMeters.round()} m · '
                              'Route estimate excludes traffic',
                              style: TextStyle(
                                color: context.colors.muted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                          if (_taskClosed) ...[
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                onPressed: () => Navigator.of(context).pop(),
                                child: const Text('Close navigation'),
                              ),
                            ),
                          ] else if (widget.onMarkArrival != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              _arrivalHint,
                              style: TextStyle(
                                color: context.colors.muted,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _nearPickup && !_arriving
                                    ? _markArrival
                                    : null,
                                icon: const Icon(AppIcons.checkCircle),
                                label: Text(
                                  _nearPickup
                                      ? 'Mark arrival at pickup'
                                      : 'Mark arrival available within 200 m',
                                ),
                              ),
                            ),
                            if (_demoArrivalEnabled) ...[
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: OutlinedButton.icon(
                                  onPressed: _arriving
                                      ? null
                                      : _confirmDemoArrival,
                                  icon: const Icon(AppIcons.science),
                                  label: const Text('Demo: mark arrival'),
                                ),
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  IconData _stepIcon(RoadStep step) {
    if (step.type == 'arrive') return AppIcons.flag;
    if (step.type == 'roundabout' || step.type == 'rotary') {
      return AppIcons.altRoute;
    }
    if (step.modifier?.contains('left') == true) return AppIcons.turnLeft;
    if (step.modifier?.contains('right') == true) return AppIcons.turnRight;
    if (step.modifier == 'uturn') return AppIcons.uTurn;
    return AppIcons.straight;
  }

  String _distanceText(double meters) => meters >= 1000
      ? '${(meters / 1000).toStringAsFixed(1)} km'
      : '${meters.round()} m';
}
