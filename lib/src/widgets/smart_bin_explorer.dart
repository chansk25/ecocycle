import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/app_models.dart';
import '../services/eco_repository.dart';
import '../services/smart_bin_distance.dart';
import '../services/smart_bin_road_distances.dart';
import '../theme/app_theme.dart';
import 'app_loading_indicator.dart';
import 'eco_map.dart';
import 'realtime_sections.dart'
    show SmartBinLocationCard, smartBinMapPin, showSmartBinMapDetails;
import 'smart_bin_refresh_controller.dart';

/// One live snapshot drives search, map markers and paginated list results.
class SmartBinExplorer extends StatefulWidget {
  const SmartBinExplorer({
    super.key,
    this.loadBins,
    this.refreshController,
    this.height = 280,
    this.tileProvider,
    this.onDispose,
    this.pickupPoint,
    this.requestedBinId,
    this.requestVersion = 0,
    this.nearbyRequested = false,
    this.roadDistances,
  });
  final Stream<List<SmartBinRecord>> Function()? loadBins;
  final SmartBinRefreshController? refreshController;
  final double height;
  final TileProvider? tileProvider;
  final ValueChanged<String>? onDispose;
  final LatLng? pickupPoint;
  final String? requestedBinId;
  final int requestVersion;
  final bool nearbyRequested;
  final SmartBinRoadDistances? roadDistances;
  @override
  State<SmartBinExplorer> createState() => _SmartBinExplorerState();
}

enum _Filter {
  all('All'),
  normal('Normal'),
  almostFull('Almost full'),
  unavailable('Unavailable/Full');

  const _Filter(this.label);
  final String label;
}

class _SmartBinExplorerState extends State<SmartBinExplorer> {
  final _ownedRoadDistances = SmartBinRoadDistances();
  late SmartBinRoadDistanceController _roads;
  void _roadChanged() {
    if (mounted) setState(() {});
  }

  void _updateRoads() => _roads.update(widget.pickupPoint, {
    for (final bin in _bins) bin.id: bin.point,
  });
  final _search = TextEditingController();
  final _map = MapController();
  final _mapKey = GlobalKey();
  StreamSubscription<List<SmartBinRecord>>? _subscription;
  Timer? _timeout;
  Completer<void>? _reloadDone;
  List<SmartBinRecord> _bins = [];
  String _query = '';
  String? _selectedId, _error, _pendingBinId;
  _Filter _filter = _Filter.all;
  bool _nearby = false;
  bool _pendingNearby = false;
  bool get _hasPickupPoint => validMapCoordinates(
    widget.pickupPoint?.latitude,
    widget.pickupPoint?.longitude,
  );
  int _limit = 10, _epoch = 0, _focusVersion = 0;
  bool _loading = true, _mapReady = false, _cameraQueued = false;
  String? _lastCamera;
  @override
  void initState() {
    super.initState();
    _roads = SmartBinRoadDistanceController(
      widget.roadDistances ?? _ownedRoadDistances,
    )..addListener(_roadChanged);
    widget.refreshController?.register(_reload);
    _pendingBinId = widget.requestedBinId;
    _pendingNearby = widget.nearbyRequested;
    _subscribe();
  }

  @override
  void didUpdateWidget(SmartBinExplorer old) {
    super.didUpdateWidget(old);
    if (old.refreshController != widget.refreshController) {
      old.refreshController?.unregister(_reload);
      widget.refreshController?.register(_reload);
    }
    if (old.loadBins != widget.loadBins) _reload();
    if (old.roadDistances != widget.roadDistances) {
      _roads.dispose();
      _roads = SmartBinRoadDistanceController(
        widget.roadDistances ?? _ownedRoadDistances,
      )..addListener(_roadChanged);
    }
    _updateRoads();
    if (!_hasPickupPoint) _nearby = false;
    if (old.requestedBinId != widget.requestedBinId ||
        old.requestVersion != widget.requestVersion ||
        old.nearbyRequested != widget.nearbyRequested) {
      _pendingBinId = widget.requestedBinId;
      _pendingNearby = widget.nearbyRequested;
    }
    _consumeMapRequest();
  }

  @override
  void dispose() {
    _epoch++;
    _subscription?.cancel();
    _timeout?.cancel();
    _finishReload();
    widget.refreshController?.unregister(_reload);
    _search.dispose();
    _map.dispose();
    _roads.dispose();
    _ownedRoadDistances.clear();
    super.dispose();
  }

  void _finishReload() {
    _timeout?.cancel();
    if (_reloadDone?.isCompleted == false) _reloadDone!.complete();
  }

  Future<void> _reload() {
    _finishReload();
    final done = _reloadDone = Completer<void>();
    _subscribe();
    return done.future;
  }

  void _subscribe() {
    final epoch = ++_epoch;
    _subscription?.cancel();
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 15), () {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loading = false;
        _error = 'Smart Bin refresh took too long. Please try again.';
      });
      _finishReload();
    });
    var received = false;
    void fail() {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loading = false;
        _error = 'Unable to update Smart Bins. Please try again.';
      });
      _finishReload();
    }

    try {
      final source =
          widget.loadBins?.call() ?? EcoRepository.instance.smartBinsStream();
      _subscription = source.listen(
        (bins) {
          if (!mounted || epoch != _epoch) return;
          received = true;
          setState(() {
            _bins = List.of(bins);
            _loading = false;
            _error = null;
            _updateRoads();
            _reconcileSelection();
          });
          _consumeMapRequest();
          _finishReload();
          _queueCamera();
        },
        onError: (Object error) => fail(),
        onDone: () {
          if (!mounted || epoch != _epoch) return;
          if (!received) fail();
          _finishReload();
        },
      );
    } catch (_) {
      fail();
    }
  }

  bool _matches(SmartBinRecord bin) {
    final available =
        ['normal', 'almost_full'].contains(bin.status) && bin.fillLevel < 90;
    final status = switch (_filter) {
      _Filter.all => true,
      _Filter.normal => available && bin.status == 'normal',
      _Filter.almostFull => available && bin.status == 'almost_full',
      _Filter.unavailable => !available,
    };
    return status &&
        [
          bin.binCode,
          bin.locationName,
          bin.address,
          bin.name,
        ].any((s) => s.toLowerCase().contains(_query));
  }

  List<SmartBinRecord> get _matchesSorted {
    final matches = _bins.where(_matches).toList();
    final distances = _nearby && _hasPickupPoint
        ? _roads.values
        : <String, double?>{};
    return matches..sort((a, b) {
      if (distances.isNotEmpty) {
        final da = distances[a.id], db = distances[b.id];
        // Bins without a valid distance remain at the end.
        if (da == null && db != null) return 1;
        if (da != null && db == null) return -1;
        if (da != null && db != null) {
          final comparison = da.compareTo(db);
          if (comparison != 0) {
            return comparison;
          }
        }
      }
      final code = a.binCode.compareTo(b.binCode);
      return code == 0 ? a.id.compareTo(b.id) : code;
    });
  }

  void _reconcileSelection() {
    final matches = _matchesSorted;
    if (matches.length == 1) {
      _selectedId = matches.single.id;
    } else if (!matches.any((b) => b.id == _selectedId)) {
      _selectedId = null;
    }
  }

  void _changeSearch(String value) {
    setState(() {
      _pendingBinId = null;
      _pendingNearby = false;
      _query = value.trim().toLowerCase();
      _limit = 10;
      _selectedId = null;
      _focusVersion++;
      _reconcileSelection();
    });
    _queueCamera();
  }

  void _clear({bool all = false}) {
    _search.clear();
    setState(() {
      _pendingBinId = null;
      _pendingNearby = false;
      _query = '';
      if (all) _filter = _Filter.all;
      _limit = 10;
      _selectedId = null;
      _focusVersion++;
      _reconcileSelection();
    });
    _queueCamera();
  }

  void _changeFilter(_Filter filter) {
    setState(() {
      _pendingBinId = null;
      _pendingNearby = false;
      _filter = filter;
      _limit = 10;
      _selectedId = null;
      _focusVersion++;
      _reconcileSelection();
    });
    _queueCamera();
  }

  void _consumeMapRequest() {
    if (_pendingNearby) {
      // The profile map pin may arrive after the tab-navigation request.
      if (!_hasPickupPoint) return;
      setState(() {
        _pendingNearby = false;
        _pendingBinId = null;
        _search.clear();
        _query = '';
        _filter = _Filter.all;
        _nearby = true;
        _selectedId = null;
        _limit = 10;
        _focusVersion++;
      });
      _queueCamera();
      _scrollToMap();
      return;
    }
    if (_pendingBinId == null) return;
    final bin = _bins.where((b) => b.id == _pendingBinId).firstOrNull;
    // Home and Bins load independently. Wait for the real bin snapshot rather
    // than fabricating a marker when the Bins page has not received it yet.
    if (bin == null) return;
    _select(bin, scrollToMap: true, reveal: true);
  }

  void _select(
    SmartBinRecord bin, {
    bool scrollToMap = false,
    bool reveal = false,
  }) {
    setState(() {
      _pendingBinId = null;
      _pendingNearby = false;
      if (reveal && !_matches(bin)) {
        _search.clear();
        _query = '';
        _filter = _Filter.all;
      }
      _selectedId = bin.id;
      _focusVersion++;
      final index = _matchesSorted.indexWhere((b) => b.id == bin.id);
      if (index >= _limit) _limit = ((index ~/ 10) + 1) * 10;
    });
    _queueCamera();
    if (scrollToMap) {
      _scrollToMap();
    }
  }

  void _scrollToMap() {
    FocusScope.of(context).unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _mapKey.currentContext != null) {
        Scrollable.ensureVisible(
          _mapKey.currentContext!,
          duration: const Duration(milliseconds: 300),
          alignment: 0.1,
        );
      }
    });
  }

  void _queueCamera() {
    if (!_mapReady || _cameraQueued) return;
    _cameraQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cameraQueued = false;
      if (!mounted || !_mapReady) return;
      final matches = _matchesSorted;
      final cameraBins = List<SmartBinRecord>.of(matches)
        ..sort((a, b) => a.id.compareTo(b.id));
      // Fill readings can change without moving a camera the customer has panned.
      // Refit only for a new search/selection, result set or bin coordinates.
      final signature =
          '$_focusVersion|${cameraBins.map((b) => '${b.id}:${b.latitude}:${b.longitude}').join('|')}|$_selectedId';
      if (signature == _lastCamera) return;
      _lastCamera = signature;
      if (matches.isEmpty) return;
      final selected = matches.where((b) => b.id == _selectedId).firstOrNull;
      if (selected != null) {
        _map.move(selected.point, 16);
      } else if (matches.length == 1) {
        _map.move(matches.single.point, 16);
      } else {
        _map.fitCamera(
          CameraFit.coordinates(
            coordinates: matches.map((b) => b.point).toList(),
            padding: const EdgeInsets.all(48),
            maxZoom: 16,
            minZoom: 4,
          ),
        );
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _openDetails(SmartBinRecord bin) {
    showSmartBinMapDetails(
      context,
      bin,
      distanceKm: _roads.values[bin.id],
      distanceFuture: !_hasPickupPoint
          ? null
          : (widget.roadDistances ?? _ownedRoadDistances)
                .load(widget.pickupPoint!, {bin.id: bin.point})
                .then((values) => values[bin.id]),
      distanceMessage: !_hasPickupPoint
          ? 'Distance unavailable'
          : _roads.loading
          ? 'Calculating route...'
          : 'Route unavailable',
      onDispose: widget.onDispose == null
          ? null
          : () => widget.onDispose!(bin.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final matches = _matchesSorted;
    final selected = matches.where((b) => b.id == _selectedId).firstOrNull;
    final selectedIndex = selected == null ? null : matches.indexOf(selected);
    // Pagination limits cards, never the matching bins shown on the map.
    final pins = matches.map(smartBinMapPin).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_pendingBinId != null && !_loading && _error == null)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              'The selected bin is not currently listed. Refresh or choose another bin.',
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _error!,
                    style: TextStyle(color: context.colors.red),
                  ),
                ),
                TextButton(onPressed: _reload, child: const Text('Retry')),
              ],
            ),
          ),
        SizedBox(
          key: _mapKey,
          height: widget.height,
          child: _loading && _bins.isEmpty
              ? const Center(child: AppLoadingIndicator())
              : EcoMap(
                  center: _bins.isEmpty
                      ? const LatLng(3.139, 101.6869)
                      : _bins.first.point,
                  pins: pins,
                  height: widget.height,
                  mapController: _map,
                  tileProvider: widget.tileProvider,
                  selectedPinIndex: selectedIndex,
                  onMapReady: () {
                    _mapReady = true;
                    _queueCamera();
                  },
                  onPinTap: (pin) {
                    final index = pins.indexOf(pin);
                    if (index >= 0) {
                      _select(matches[index]);
                      _openDetails(matches[index]);
                    }
                  },
                ),
        ),
        if (selected != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: context.colors.greenSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.location_on,
                    color: context.colors.green,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'On map: ${selected.binCode} · ${selected.locationName}',
                      key: const ValueKey('selected-smart-bin'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Smart Bin details',
                    onPressed: () => _openDetails(selected),
                    icon: const Icon(Icons.info_outline),
                  ),
                ],
              ),
            ),
          ),
        if (!_loading && matches.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _bins.isEmpty
                  ? 'No Smart Bins registered yet.'
                  : 'No matching bins on the map.',
            ),
          ),
        const SizedBox(height: 22),
        const Text(
          'Smart Bin locations',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          'Search and filters update both the map and this list.',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _search,
          decoration: InputDecoration(
            labelText: 'Search bin code, location or address',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: _clear,
                    icon: const Icon(Icons.close),
                  ),
          ),
          onChanged: _changeSearch,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final filter in _Filter.values)
              ChoiceChip(
                label: Text(filter.label),
                selected: _filter == filter,
                onSelected: (_) => _changeFilter(filter),
              ),
            Tooltip(
              message: _hasPickupPoint
                  ? 'Nearest first from your saved pickup address'
                  : 'Save a map location in your profile to find nearby bins',
              child: FilterChip(
                key: const ValueKey('bin-nearby'),
                label: const Text('Nearby'),
                avatar: const Icon(Icons.near_me_outlined, size: 18),
                selected: _nearby,
                onSelected: !_hasPickupPoint
                    ? null
                    : (selected) => setState(() {
                        _nearby = selected;
                        _limit = 10;
                      }),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          widget.pickupPoint == null
              ? 'Save a map location in your profile pickup address to see distances.'
              : 'Driving distances from your saved pickup address.',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        const SizedBox(height: 8),
        Text(
          'Showing ${matches.take(_limit).length} of ${matches.length} bins',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        if (matches.isEmpty && _bins.isNotEmpty)
          TextButton(
            onPressed: () => _clear(all: true),
            child: const Text('Clear search and filters'),
          ),
        const SizedBox(height: 12),
        for (final bin in matches.take(_limit))
          Padding(
            key: ValueKey('bin-result-${bin.id}'),
            padding: const EdgeInsets.only(bottom: 12),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: bin.id == _selectedId
                      ? context.colors.green
                      : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Semantics(
                button: true,
                selected: bin.id == _selectedId,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _select(bin, scrollToMap: true),
                    child: SmartBinLocationCard(
                      bin: bin,
                      showDistance: true,
                      distanceKm: _roads.values[bin.id],
                      distanceMessage: !_hasPickupPoint
                          ? 'Distance unavailable'
                          : _roads.loading
                          ? 'Calculating route...'
                          : 'Route unavailable',
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (matches.length > _limit)
          OutlinedButton.icon(
            onPressed: () => setState(() => _limit += 10),
            icon: const Icon(Icons.expand_more),
            label: const Text('Load more'),
          ),
      ],
    );
  }
}
