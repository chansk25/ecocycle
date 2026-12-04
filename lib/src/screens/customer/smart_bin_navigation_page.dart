import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart' show PositionUpdateException;
import 'package:latlong2/latlong.dart';

import '../../models/app_models.dart';
import '../../models/pickup_tracking_data.dart' show PositionSample;
import '../../services/road_routing_service.dart';
import '../../services/smart_bin_distance.dart';
import '../../services/smart_bin_position_source.dart';
import '../../services/mock_gps_demo_launcher.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/app_widgets.dart' show ecoActionOutline;
import '../../widgets/moving_map_marker.dart';
import '../../widgets/mock_gps_controls.dart';

/// Customer-only, foreground GPS guidance. Navigation never creates a QR
/// session, verifies a disposal, awards points or writes location records.
class SmartBinNavigationPage extends StatefulWidget {
  const SmartBinNavigationPage({
    super.key,
    required this.bin,
    this.positionSource = const DeviceSmartBinPositionSource(),
    this.routingService = const OsrmRoadRoutingService(),
    this.tileProvider,
    this.now,
    this.mockGpsLauncher = const BrowserMockGpsDemoLauncher(),
    this.showMockGpsDemo = false,
    this.autoStartNavigation = false,
  });

  final SmartBinRecord bin;
  final SmartBinPositionSource positionSource;
  final RoadRoutingService routingService;
  final TileProvider? tileProvider;
  final DateTime Function()? now;
  final MockGpsDemoLauncher mockGpsLauncher;
  final bool showMockGpsDemo;

  /// Opt-in for the standalone presentation only. Normal navigation stays explicit.
  final bool autoStartNavigation;

  @override
  State<SmartBinNavigationPage> createState() => _SmartBinNavigationPageState();
}

class _SmartBinNavigationPageState extends State<SmartBinNavigationPage>
    with WidgetsBindingObserver {
  final _map = MapController();
  StreamSubscription<PositionSample>? _gps;
  Timer? _clock;
  Timer? _gpsErrorTimer;
  Timer? _mockClock;
  String? _mockRenderSignature;
  int? _ownedMockSession;
  bool _mockCommandBusy = false;
  bool _choosingMockStart = false, _openingMockGps = false;
  String? _mockGpsMessage;
  PositionSample? _position;
  RoadRoute? _route;
  LatLng? _requestedOrigin;
  DateTime? _requestedAt;
  String? _locationError, _routeError;
  int _gpsEpoch = 0, _routeEpoch = 0;
  bool _foreground = true,
      _mapReady = false,
      _following = false,
      _navigating = false,
      _loadingGps = false,
      _routing = false;

  MockGpsDemoState? get _mockState {
    if (!widget.showMockGpsDemo) return null;
    final state = widget.mockGpsLauncher.state;
    return state?.binId == widget.bin.id ? state : null;
  }

  bool get _validDestination =>
      validMapCoordinates(widget.bin.latitude, widget.bin.longitude);
  LatLng get _destination => LatLng(widget.bin.latitude, widget.bin.longitude);
  DateTime get _now => widget.now?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_validDestination) unawaited(_startGps());
    if (widget.showMockGpsDemo) {
      _mockClock = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (!mounted || !_foreground) return;
        final state = widget.mockGpsLauncher.state;
        final signature =
            '${widget.mockGpsLauncher.connected}:${state?.session}:${state?.playing}:${state?.finished}:${state?.progress}:${state?.speedKmh}:${state?.multiplier}:${state?.point}';
        if (signature == _mockRenderSignature) return;
        _mockRenderSignature = signature;
        setState(() {});
      });
    }
    _clock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || !_foreground) return;
      setState(() {}); // Expire stale readings even if the GPS stream stops.
      final position = _position;
      if (position != null) _maybeRoute(position);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Permission dialogs can temporarily make the app inactive.
    final foreground =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (!foreground) {
      if (_mockState?.session == _ownedMockSession &&
          _ownedMockSession != null) {
        unawaited(
          widget.mockGpsLauncher.control('pause').catchError((Object _) {}),
        );
      }
      _gpsErrorTimer?.cancel();
      _gpsEpoch++;
      _routeEpoch++;
      unawaited(_gps?.cancel());
      _gps = null;
      setState(() {
        _position = null;
        _route = null;
        _routing = false;
        _loadingGps = false;
      });
    } else if (_validDestination) {
      unawaited(_startGps());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gpsEpoch++;
    _routeEpoch++;
    _clock?.cancel();
    _mockClock?.cancel();
    if (_ownedMockSession != null && _mockState?.session == _ownedMockSession) {
      unawaited(
        widget.mockGpsLauncher.control('finish').catchError((Object _) {}),
      );
    }
    _gpsErrorTimer?.cancel();
    unawaited(_gps?.cancel());
    _map.dispose();
    super.dispose();
  }

  Future<void> _startGps() async {
    if (!_foreground || !_validDestination) return;
    _gpsErrorTimer?.cancel();
    _gpsErrorTimer = null;
    final epoch = ++_gpsEpoch;
    _routeEpoch++;
    final previous = _gps;
    _gps = null;
    setState(() {
      _loadingGps = true;
      _locationError = null;
      _routeError = null;
      _position = null;
      _route = null;
      _routing = false;
      _requestedAt = null;
    });
    await previous?.cancel();
    if (!mounted || !_foreground || epoch != _gpsEpoch) return;
    try {
      final sample = await widget.positionSource.current().timeout(
        const Duration(seconds: 25),
      );
      if (!mounted || !_foreground || epoch != _gpsEpoch) return;
      _usePosition(sample);
      _gps = widget.positionSource.updates().listen(
        (sample) {
          if (mounted && _foreground && epoch == _gpsEpoch) {
            _usePosition(sample);
          }
        },
        onError: (Object error) {
          if (mounted && epoch == _gpsEpoch) _gpsStreamError(error, epoch);
        },
        onDone: () {
          if (mounted && _foreground && epoch == _gpsEpoch) {
            _gpsFailed(
              const SmartBinLocationException(
                'Live location updates stopped. Retry location to continue.',
              ),
            );
          }
        },
      );
    } catch (error) {
      if (mounted && _foreground && epoch == _gpsEpoch) _gpsFailed(error);
    }
  }

  void _gpsStreamError(Object error, int epoch) {
    // Chromium's override can briefly report POSITION_UNAVAILABLE immediately
    // before its valid update. Preserve a fresh position for a short recovery
    // window instead of clearing the route on every browser heartbeat.
    // Permission failures, closed streams and prolonged loss still fail closed.
    if (error is PositionUpdateException &&
        _position != null &&
        _fresh(_position!)) {
      _gpsErrorTimer ??= Timer(const Duration(milliseconds: 350), () {
        _gpsErrorTimer = null;
        if (mounted && _foreground && epoch == _gpsEpoch) {
          _gpsFailed(error);
        }
      });
    } else {
      _gpsFailed(error);
    }
  }

  void _gpsFailed(Object error) {
    _gpsErrorTimer?.cancel();
    _gpsErrorTimer = null;
    _routeEpoch++;
    setState(() {
      _loadingGps = false;
      _position = null;
      _route = null;
      _routing = false;
      _requestedAt = null;
      _locationError = error is SmartBinLocationException
          ? error.message
          : 'Current location is unavailable. Check Location permission and your GPS, then retry. On web, use HTTPS or localhost.';
    });
  }

  bool _fresh(PositionSample sample) {
    final age = _now.difference(sample.sampledAt);
    return age >= const Duration(seconds: -5) &&
        age <= const Duration(seconds: 40) &&
        sample.accuracyMeters.isFinite &&
        sample.accuracyMeters >= 0 &&
        validMapCoordinates(sample.point.latitude, sample.point.longitude);
  }

  bool _routeGps(PositionSample sample) =>
      _fresh(sample) &&
      sample.accuracyMeters <= maxApproximateRouteAccuracyMeters;
  bool _preciseGps(PositionSample sample) =>
      _fresh(sample) &&
      sample.accuracyMeters <= maxPreciseNavigationAccuracyMeters;

  String _locationStatus(PositionSample? sample) {
    if (sample == null) return 'Waiting for your current location…';
    final accuracy = sample.accuracyMeters;
    if (!accuracy.isFinite || accuracy < 0) {
      return 'Location accuracy is unavailable. Retry location.';
    }
    final age = _now.difference(sample.sampledAt);
    if (age < const Duration(seconds: -5)) {
      return 'The device location time is invalid. Retry location.';
    }
    if (age > const Duration(seconds: 40)) {
      return 'Your location is out of date. Retry location.';
    }
    return 'Location is too approximate to calculate a route.';
  }

  double _tolerance(PositionSample sample) =>
      (sample.accuracyMeters * 2).clamp(60.0, 1000.0);
  bool get _nearBin =>
      _position != null &&
      _fresh(_position!) &&
      _position!.accuracyMeters <= 30 &&
      const Distance().as(LengthUnit.Meter, _position!.point, _destination) <=
          30;

  void _usePosition(PositionSample sample) {
    if (!validMapCoordinates(sample.point.latitude, sample.point.longitude)) {
      _gpsFailed(
        const SmartBinLocationException(
          'The device returned an invalid location. Retry location.',
        ),
      );
      return;
    }
    if (_fresh(sample)) {
      _gpsErrorTimer?.cancel();
      _gpsErrorTimer = null;
    }
    setState(() {
      _position = sample;
      _loadingGps = false;
      _locationError = null;
    });
    if (_mapReady &&
        _navigating &&
        _following &&
        _routeGps(sample) &&
        const Distance().as(
              LengthUnit.Meter,
              _map.camera.center,
              sample.point,
            ) >=
            1) {
      _map.move(sample.point, _map.camera.zoom);
    }
    _maybeRoute(sample);
    _maybeAutoStartNavigation();
  }

  void _maybeRoute(PositionSample sample) {
    if (!_foreground || !_routeGps(sample) || _routing || _nearBin) {
      return;
    }
    final elapsed = _requestedAt == null
        ? const Duration(days: 1)
        : _now.difference(_requestedAt!);
    final moved = _requestedOrigin == null
        ? double.infinity
        : const Distance().as(
            LengthUnit.Meter,
            _requestedOrigin!,
            sample.point,
          );
    final offRoute =
        _route != null &&
        _route!.guidanceAt(sample.point, maxOffsetMeters: _tolerance(sample)) ==
            null;
    if (_requestedAt == null ||
        ((_route == null || offRoute) &&
            elapsed >= const Duration(seconds: 10)) ||
        // A fresh reading at the same point is a heartbeat, not a new journey.
        // Keep paused mock GPS and stationary real GPS steady, including normal
        // small GPS jitter. Missing/off-route retries still work independently.
        (moved >= 20 && elapsed >= const Duration(seconds: 60)) ||
        (moved >= 80 && elapsed >= const Duration(seconds: 25))) {
      unawaited(_requestRoute(sample.point));
    }
  }

  Future<void> _requestRoute(LatLng origin) async {
    final epoch = ++_routeEpoch;
    _requestedAt = _now;
    _requestedOrigin = origin;
    setState(() {
      _routing = true;
      _routeError = null;
    });
    try {
      final result = await widget.routingService
          .directions(origin, _destination)
          .timeout(const Duration(seconds: 15));
      if (!mounted || !_foreground || epoch != _routeEpoch) return;
      setState(() {
        final valid =
            result != null &&
            result.points.length >= 2 &&
            result.steps.isNotEmpty &&
            result.points.every(
              (p) => validMapCoordinates(p.latitude, p.longitude),
            ) &&
            result.steps.every(
              (step) =>
                  step.distanceMeters.isFinite &&
                  step.distanceMeters >= 0 &&
                  validMapCoordinates(
                    step.point.latitude,
                    step.point.longitude,
                  ),
            ) &&
            result.distanceMeters.isFinite &&
            result.durationSeconds.isFinite &&
            result.distanceMeters >= 0 &&
            result.durationSeconds >= 0;
        _route = valid ? result : null;
        _routeError = valid
            ? null
            : 'No road route is available to this bin. Check the bin location or retry.';
      });
      if (!_navigating && _route != null) _queuePreview();
    } catch (_) {
      if (!mounted || !_foreground || epoch != _routeEpoch) return;
      setState(() {
        _route = null;
        _routeError =
            'Could not load the road route. Check your connection and retry.';
      });
    } finally {
      if (mounted && epoch == _routeEpoch) {
        setState(() => _routing = false);
        _maybeAutoStartNavigation();
      }
    }
  }

  Future<void> _openMockGps({LatLng? start}) async {
    if (_openingMockGps || !_foreground) return;
    final sample = _position;
    start ??= sample != null && _routeGps(sample) ? sample.point : null;
    if (start == null) {
      setState(() {
        _choosingMockStart = true;
        _mockGpsMessage = null;
      });
      return;
    }
    setState(() {
      _openingMockGps = true;
      _choosingMockStart = false;
      _mockGpsMessage = null;
    });
    try {
      await widget.mockGpsLauncher.open(bin: widget.bin, start: start);
      if (!mounted) {
        if (widget.mockGpsLauncher.connected) {
          await widget.mockGpsLauncher.control('finish');
        }
        return;
      }
      _ownedMockSession = _mockState?.session;
      if (widget.mockGpsLauncher.connected) await _startGps();
      if (mounted) {
        setState(
          () => _mockGpsMessage = widget.mockGpsLauncher.connected
              ? 'Mock GPS is ready here. Press Start movement to begin.'
              : 'Opening the demo website. If your browser asks, choose Open. This laptop needs the one-time Mock GPS link setup.',
        );
      }
    } on MockGpsDemoException catch (error) {
      if (mounted) setState(() => _mockGpsMessage = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _mockGpsMessage =
              'Could not open Mock GPS. Check the demo link setup and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _openingMockGps = false);
    }
  }

  Future<void> _mockAction(
    String action, {
    double? speedKmh,
    int? multiplier,
  }) async {
    if (_mockCommandBusy) return;
    if (action == 'play') {
      _startNavigation();
      if (!_navigating) return;
    }
    setState(() {
      _mockCommandBusy = true;
      _mockGpsMessage = null;
    });
    try {
      await widget.mockGpsLauncher.control(
        action,
        speedKmh: speedKmh,
        multiplier: multiplier,
      );
      if (!mounted) return;
      if (action == 'finish' || action == 'restart') {
        if (action == 'finish') _ownedMockSession = null;
        setState(() {
          _navigating = false;
          _following = false;
        });
        await _startGps();
      }
    } on MockGpsDemoException catch (error) {
      if (mounted) setState(() => _mockGpsMessage = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _mockGpsMessage = 'The mock GPS companion is unavailable.',
        );
      }
    } finally {
      if (mounted) setState(() => _mockCommandBusy = false);
    }
  }

  void _recenter() {
    setState(() => _following = true);
    if (_mapReady && _position != null && _routeGps(_position!)) {
      _map.move(_position!.point, 16);
    }
  }

  void _queuePreview() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_navigating && _mapReady && _route != null) _overview();
    });
  }

  void _startNavigation() {
    final position = _position;
    if (_routing ||
        position == null ||
        !_preciseGps(position) ||
        _route?.guidanceAt(
              position.point,
              maxOffsetMeters: _tolerance(position),
            ) ==
            null) {
      return;
    }
    setState(() => _navigating = true);
    _recenter();
  }

  void _maybeAutoStartNavigation() {
    if (widget.autoStartNavigation &&
        _foreground &&
        !_navigating &&
        !_nearBin) {
      _startNavigation();
    }
  }

  List<Widget> _roadLayers(BuildContext context, LatLng point) {
    final position = _position;
    if (position == null) return const [];
    final guidance = _route?.guidanceAt(
      point,
      maxOffsetMeters: _tolerance(position),
    );
    if (guidance == null) return const [];
    return [
      PolylineLayer(
        polylines: [
          if (guidance.travelledPoints.length > 1)
            Polyline(
              points: guidance.travelledPoints,
              strokeWidth: 5,
              color: context.colors.muted.withValues(alpha: .45),
            ),
          Polyline(
            points: guidance.remainingPoints,
            strokeWidth: 6,
            color: context.accent,
          ),
        ],
      ),
    ];
  }

  void _overview() {
    if (!_mapReady || _route == null) return;
    setState(() => _following = false);
    _map.fitCamera(
      CameraFit.coordinates(
        coordinates: _route!.points,
        padding: const EdgeInsets.all(35),
        maxZoom: 16,
      ),
    );
  }

  String _instruction(RoadStep step) => switch (step.type) {
    'arrive' => 'Approach the Smart Bin',
    'depart' => 'Follow the road toward the Smart Bin',
    _ => step.instruction,
  };
  String _distance(double meters) => meters >= 1000
      ? '${(meters / 1000).toStringAsFixed(1)} km'
      : '${meters.round()} m';

  String _remainingDistance(double meters) => meters >= 1000
      ? '${(meters / 1000).toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')} km'
      : '${meters.round()} m';

  String _remainingTime(double seconds) {
    final rounded = seconds.ceil();
    return rounded < 60
        ? '$rounded s'
        : '${rounded ~/ 60} min ${(rounded % 60).toString().padLeft(2, '0')} s';
  }

  @override
  Widget build(BuildContext context) {
    if (!_validDestination) {
      return Scaffold(
        appBar: AppBar(title: const Text('Navigate to Smart Bin')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'This bin has no valid map location. Navigation is unavailable.',
            ),
          ),
        ),
      );
    }
    final mock = _mockState;
    final showMockLauncher =
        mock == null &&
        widget.showMockGpsDemo &&
        widget.mockGpsLauncher.supported;
    final position = _position;
    final routeGps = position != null && _routeGps(position);
    Future<void> refreshRoute() async {
      if (_routing || _loadingGps) return;
      if (routeGps) {
        await _requestRoute(position.point);
      } else {
        await _startGps();
      }
    }

    final precise = position != null && _preciseGps(position);
    final guidance = routeGps
        ? _route?.guidanceAt(
            position.point,
            maxOffsetMeters: _tolerance(position),
          )
        : null;
    final routeVisible = guidance != null;
    final next = _navigating && precise && !_routing
        ? guidance?.nextStep
        : null;
    final heading = _choosingMockStart
        ? 'Tap the map to choose a mock GPS starting point'
        : _nearBin
        ? 'You’re near the Smart Bin'
        : _locationError ??
              (_loadingGps
                  ? 'Finding your current location…'
                  : !routeGps
                  ? _locationStatus(position)
                  : _routing
                  ? 'Calculating road route…'
                  : _routeError ??
                        (!_navigating && routeVisible
                            ? 'Route preview'
                            : !precise
                            ? 'Approximate location. Waiting for accurate GPS…'
                            : next != null
                            ? _instruction(next)
                            : 'Recalculating your route…'));
    return Scaffold(
      appBar: AppBar(
        title: Text(
          mock != null
              ? 'Mock GPS navigation'
              : _navigating
              ? 'Navigate to Smart Bin'
              : 'Route to Smart Bin',
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh route',
            onPressed: _routing || _loadingGps ? null : refreshRoute,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, size) => Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: size.maxHeight * .25),
              child: SingleChildScrollView(
                child: Container(
                  width: double.infinity,
                  margin: const EdgeInsets.all(12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: context.accentSoft,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_routing || _loadingGps)
                        const Padding(
                          padding: EdgeInsets.only(top: 3),
                          child: AppLoadingIndicator(size: 22),
                        )
                      else
                        Icon(
                          _nearBin
                              ? Icons.flag_outlined
                              : next?.modifier?.contains('left') == true
                              ? Icons.turn_left
                              : next?.modifier?.contains('right') == true
                              ? Icons.turn_right
                              : Icons.navigation_outlined,
                          color: context.accent,
                        ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              heading,
                              key: const ValueKey('bin-navigation-guidance'),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            if (!_nearBin &&
                                next != null &&
                                guidance?.distanceToNextMeters != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                'In about ${_distance(guidance!.distanceToNextMeters!)}',
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _map,
                    options: MapOptions(
                      initialCenter: _destination,
                      initialZoom: 15,
                      minZoom: 4,
                      maxZoom: 18,
                      onTap: (_, point) {
                        if (_choosingMockStart) {
                          unawaited(_openMockGps(start: point));
                        }
                      },
                      onMapReady: () {
                        _mapReady = true;
                        if (!_navigating && _route != null) {
                          _queuePreview();
                        } else if (_navigating &&
                            _following &&
                            position != null &&
                            routeGps) {
                          _recenter();
                        }
                      },
                      onPositionChanged: (_, gesture) {
                        if (gesture && _following && mounted) {
                          setState(() => _following = false);
                        }
                      },
                    ),
                    children: [
                      TileLayer(
                        tileProvider: widget.tileProvider,
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.example.ecocycle',
                      ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: _destination,
                            width: 44,
                            height: 44,
                            child: Tooltip(
                              message: widget.bin.locationName,
                              child: Icon(
                                Icons.location_on,
                                size: 42,
                                color: context.accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (routeGps)
                        MovingMapMarker(
                          point: position.point,
                          layersBehindMarker: routeVisible
                              ? (point) => _roadLayers(context, point)
                              : null,
                          builder: (point) => Marker(
                            point: point,
                            width: 30,
                            height: 30,
                            child: Semantics(
                              label: mock != null
                                  ? 'Simulated GPS location'
                                  : 'Your current location',
                              child: Container(
                                key: const ValueKey('bin-live-position'),
                                decoration: BoxDecoration(
                                  color: context.colors.blue,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: context.colors.panel,
                                    width: 4,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      const RichAttributionWidget(
                        attributions: [
                          TextSourceAttribution('OpenStreetMap contributors'),
                        ],
                      ),
                    ],
                  ),
                  Positioned(
                    right: 12,
                    bottom: 45,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (routeVisible) ...[
                          FloatingActionButton.small(
                            heroTag: 'bin-route-overview',
                            tooltip: 'Show whole route',
                            onPressed: _overview,
                            child: const Icon(Icons.route_outlined),
                          ),
                          const SizedBox(width: 8),
                        ],
                        FloatingActionButton.small(
                          heroTag: 'bin-route-follow',
                          tooltip: 'Follow my location',
                          onPressed: routeGps ? _recenter : null,
                          child: Icon(
                            _following
                                ? Icons.my_location
                                : Icons.location_searching,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: size.maxHeight * (mock != null ? .52 : .40),
              ),
              child: RefreshIndicator(
                onRefresh: refreshRoute,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: ClampingScrollPhysics(),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      color: context.colors.panel,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.bin.locationName,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            widget.bin.binCode,
                            style: TextStyle(
                              color: context.colors.muted,
                              fontSize: 12,
                            ),
                          ),
                          if (widget.bin.address.trim().isNotEmpty)
                            Text(
                              widget.bin.address.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: context.colors.muted,
                                fontSize: 12,
                              ),
                            ),
                          const SizedBox(height: 10),
                          Text(
                            _nearBin
                                ? 'Check the bin sign and entrance to complete your journey.'
                                : routeVisible
                                ? '${precise ? '' : 'Approx. '}${_remainingDistance(guidance.remainingMeters)} remaining · about ${_remainingTime(guidance.remainingSeconds)}'
                                : 'Road distance and ETA appear when a route is available.',
                            key: const ValueKey('bin-navigation-remaining'),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            mock != null
                                ? 'Simulated browser GPS · Driving route · ETA excludes traffic'
                                : 'Current location · Driving route · ETA excludes traffic',
                            style: TextStyle(
                              color: context.colors.muted,
                              fontSize: 11,
                            ),
                          ),
                          if (position != null &&
                              position.accuracyMeters.isFinite &&
                              position.accuracyMeters >= 0)
                            Text(
                              'Location accuracy: ±${position.accuracyMeters.round()} m',
                              style: TextStyle(
                                color: context.colors.muted,
                                fontSize: 11,
                              ),
                            ),
                          if (position != null && !routeGps)
                            const Padding(
                              padding: EdgeInsets.only(top: 6),
                              child: Text(
                                'Check device Location and browser permissions, then retry. '
                                'A phone may provide a more precise location.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          if (_locationError != null ||
                              (position != null && !_routeGps(position)) ||
                              (_routeError != null && routeGps))
                            const SizedBox(height: 8),
                          if (_locationError != null ||
                              (position != null && !_routeGps(position)))
                            OutlinedButton.icon(
                              style: ecoActionOutline(context),
                              onPressed: _loadingGps ? null : _startGps,
                              icon: const Icon(Icons.my_location, size: 18),
                              label: const Text('Retry location'),
                            ),
                          if (_routeError != null && routeGps)
                            OutlinedButton.icon(
                              style: ecoActionOutline(context),
                              onPressed: _routing
                                  ? null
                                  : () => _requestRoute(position.point),
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Retry route'),
                            ),
                          const SizedBox(height: 10),
                          if (showMockLauncher)
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: OutlinedButton.icon(
                                key: const ValueKey('bin-demo-navigation'),
                                onPressed: _openingMockGps
                                    ? null
                                    : () => _openMockGps(),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 32),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  tapTargetSize: MaterialTapTargetSize.padded,
                                  textStyle: const TextStyle(fontSize: 12),
                                ).merge(ecoActionOutline(context)),
                                icon: const Icon(Icons.gps_fixed, size: 15),
                                label: Text(
                                  _openingMockGps
                                      ? 'Opening mock GPS…'
                                      : 'Mock GPS demo',
                                ),
                              ),
                            ),
                          if (!_navigating && mock == null) ...[
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                key: const ValueKey('bin-start-navigation'),
                                onPressed:
                                    precise &&
                                        routeVisible &&
                                        !_routing &&
                                        !_nearBin
                                    ? _startNavigation
                                    : null,
                                icon: const Icon(Icons.navigation_outlined),
                                label: const Text('Start navigation'),
                              ),
                            ),
                            if (routeVisible && !precise) ...[
                              const SizedBox(height: 6),
                              const Text(
                                'Waiting for more accurate GPS to start navigation.',
                                style: TextStyle(fontSize: 12),
                              ),
                            ],
                            const SizedBox(height: 8),
                          ],
                          if (mock != null) ...[
                            MockGpsControls(
                              state: mock,
                              busy: _mockCommandBusy,
                              canPlay: precise && routeVisible && !_routing,
                              onAction: (action, {speedKmh, multiplier}) =>
                                  unawaited(
                                    _mockAction(
                                      action,
                                      speedKmh: speedKmh,
                                      multiplier: multiplier,
                                    ),
                                  ),
                            ),
                            const SizedBox(height: 8),
                          ],
                          if (showMockLauncher) ...[
                            if (_choosingMockStart)
                              OutlinedButton(
                                style: ecoActionOutline(context),
                                onPressed: () =>
                                    setState(() => _choosingMockStart = false),
                                child: const Text('Cancel starting point'),
                              ),
                            if (_mockGpsMessage != null)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                child: Text(
                                  _mockGpsMessage!,
                                  key: const ValueKey('mock-gps-message'),
                                ),
                              ),
                            const SizedBox(height: 8),
                          ],
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              style: ecoActionOutline(context),
                              onPressed: () => Navigator.of(context).pop(),
                              child: Text(
                                _navigating
                                    ? 'End navigation'
                                    : 'Close preview',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
