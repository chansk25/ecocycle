import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthException, PostgrestException;
import '../models/app_models.dart';
import '../services/eco_repository.dart';
import '../services/smart_bin_distance.dart';
import '../services/smart_bin_road_distances.dart';
import '../theme/app_theme.dart';
import '../theme/app_icons.dart';
import 'app_loading_indicator.dart';
import 'app_notice.dart';
import 'app_widgets.dart' show ecoActionOutline;
import 'eco_map.dart';
import 'realtime_sections.dart'
    show SmartBinLocationCard, smartBinMapPin, showSmartBinMapDetails;
import 'smart_bin_refresh_controller.dart';

/// One live snapshot drives search, map markers and paginated list results.
class SmartBinExplorer extends StatefulWidget {
  const SmartBinExplorer({
    super.key,
    this.loadBins,
    this.onBins,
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
  final ValueChanged<List<SmartBinRecord>>? onBins;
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

enum _Sort {
  defaultOrder('Default'),
  distanceNearest('Distance: nearest first'),
  distanceFurthest('Distance: furthest first'),
  fillLowest('Fill level: low to high'),
  fillHighest('Fill level: high to low');

  const _Sort(this.label);
  final String label;
  bool get isDistance => this == distanceNearest || this == distanceFurthest;
}

class _SmartBinExplorerState extends State<SmartBinExplorer> {
  Future<void> _showFillLevelGuide() => showEcoDialog<void>(
    context: context,
    builder: (context) {
      // EcoDialog has 24px outer insets and 24px content padding per side.
      // Resolve width before AlertDialog measures its intrinsic dimensions.
      final contentWidth =
          (MediaQuery.sizeOf(context).width -
                  MediaQuery.paddingOf(context).horizontal -
                  96)
              .clamp(1.0, 360.0);
      return EcoDialog(
        title: const Text('Fill-level guide'),
        scrollable: true,
        content: Align(
          widthFactor: 1,
          child: SizedBox(
            width: contentWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ExcludeSemantics(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      height: 10,
                      child: Row(
                        children: [
                          for (final (portion, color) in [
                            (70, context.colors.green),
                            (20, context.colors.amber),
                            (10, context.colors.red),
                          ])
                            Expanded(
                              flex: portion,
                              child: ColoredBox(
                                color: color,
                                child: const SizedBox.expand(),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                _FillLevelScaleLabels(width: contentWidth),
                const SizedBox(height: 16),
                for (final (label, range, color) in [
                  ('Normal', 'Below 70%', context.colors.green),
                  ('Almost full', '70% to below 90%', context.colors.amber),
                  ('Full', '90%–100%', context.colors.red),
                ]) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            label,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            range,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              color: context.colors.muted,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (label != 'Full')
                    Divider(height: 1, color: context.colors.lineSoft),
                ],
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline,
                      size: 16,
                      color: context.colors.muted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Unavailable bins cannot accept items.',
                        style: TextStyle(
                          color: context.colors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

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
  _Sort _sort = _Sort.defaultOrder;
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
    if (!_hasPickupPoint && _sort.isDistance) _sort = _Sort.defaultOrder;
    final newRequest =
        old.requestedBinId != widget.requestedBinId ||
        old.requestVersion != widget.requestVersion ||
        old.nearbyRequested != widget.nearbyRequested;
    if (newRequest) {
      _pendingBinId = widget.requestedBinId;
      _pendingNearby = widget.nearbyRequested;
    }
    _consumeMapRequest(newRequest: newRequest);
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
    void fail([Object? error]) {
      if (!mounted || epoch != _epoch) return;
      // Keep tokens, request details and server messages out of the console.
      // The error type/code still identifies authentication or schema failures.
      if (error != null) {
        debugPrint(
          'Smart Bin directory load failed: ${error.runtimeType}'
          '${error is PostgrestException ? ' (${error.code})' : ''}',
        );
      }
      setState(() {
        _loading = false;
        _error =
            error is AuthException ||
                error is PostgrestException &&
                    const {
                      '42501',
                      'PGRST301',
                      'PGRST303',
                      '401',
                      '403',
                    }.contains(error.code)
            ? 'Could not access Smart Bins. Sign in again and retry.'
            : error is PostgrestException &&
                  const {
                    '42P01',
                    '42703',
                    'PGRST200',
                    'PGRST204',
                    'PGRST205',
                  }.contains(error.code)
            ? 'Smart Bin data could not be loaded. Restart the app and try again.'
            : 'Unable to update Smart Bins. Please try again.';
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
          widget.onBins?.call(bins);
          _consumeMapRequest();
          _finishReload();
          _queueCamera();
        },
        onError: (Object error) => fail(error),
        onDone: () {
          if (!mounted || epoch != _epoch) return;
          if (!received) fail();
          _finishReload();
        },
      );
    } catch (error) {
      fail(error);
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
    final distances = _sort.isDistance && _hasPickupPoint
        ? _roads.values
        : <String, double?>{};
    return matches..sort((a, b) {
      if (distances.isNotEmpty) {
        final da = distances[a.id], db = distances[b.id];
        // Bins without a valid distance remain at the end.
        if (da == null && db != null) return 1;
        if (da != null && db == null) return -1;
        if (da != null && db != null) {
          final comparison = _sort == _Sort.distanceFurthest
              ? db.compareTo(da)
              : da.compareTo(db);
          if (comparison != 0) {
            return comparison;
          }
        }
      }
      if (_sort == _Sort.fillLowest || _sort == _Sort.fillHighest) {
        // Unavailable bins hide their reading, so do not rank that hidden value.
        final aUnavailable = a.statusLabel == 'Unavailable';
        final bUnavailable = b.statusLabel == 'Unavailable';
        if (aUnavailable != bUnavailable) return aUnavailable ? 1 : -1;
        if (!aUnavailable) {
          final comparison = _sort == _Sort.fillHighest
              ? b.fillLevel.compareTo(a.fillLevel)
              : a.fillLevel.compareTo(b.fillLevel);
          if (comparison != 0) return comparison;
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

  void _consumeMapRequest({bool newRequest = false}) {
    if (_pendingNearby) {
      final canSortByDistance = _hasPickupPoint;
      // Reset filters on entry even if the profile pin arrives later.
      if (!canSortByDistance && !newRequest) return;
      setState(() {
        _pendingNearby = !canSortByDistance;
        _pendingBinId = null;
        _search.clear();
        _query = '';
        _filter = _Filter.all;
        _sort = canSortByDistance ? _Sort.distanceNearest : _Sort.defaultOrder;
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
      reloadBin: () async {
        await _reload();
        if (_error != null) throw StateError(_error!);
        return _bins.where((b) => b.id == bin.id).firstOrNull;
      },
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
          : () => widget.onDispose!(bin.binCode),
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
                OutlinedButton(
                  style: ecoActionOutline(context),
                  onPressed: _reload,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        SizedBox(
          key: _mapKey,
          height: widget.height,
          child: _loading && _bins.isEmpty
              ? const Center(child: AppLoadingIndicator())
              : _error != null && _bins.isEmpty
              ? const Center(
                  child: Text('Smart Bin locations could not be loaded.'),
                )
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
                color: context.accentSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(Icons.location_on, color: context.accent, size: 20),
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
        if (!_loading && _error == null && matches.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              _bins.isEmpty
                  ? 'No Smart Bins registered yet.'
                  : 'No matching bins on the map.',
            ),
          ),
        const SizedBox(height: 16),
        Text(
          'Smart Bin locations',
          style: TextStyle(
            color: context.headingColor,
            fontSize: 19,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _search,
          decoration: InputDecoration(
            labelText: 'Search bin code, location name or address',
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
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final filter in _Filter.values) ...[
                      ChoiceChip(
                        label: Text(filter.label),
                        selected: _filter == filter,
                        onSelected: (_) => _changeFilter(filter),
                      ),
                      const SizedBox(width: 7),
                    ],
                  ],
                ),
              ),
            ),
            PopupMenuButton<_Sort>(
              key: const ValueKey('bin-sort'),
              tooltip: 'Sort Smart Bins',
              icon: const Icon(AppIcons.sort),
              initialValue: _sort,
              onSelected: (sort) => setState(() {
                _pendingNearby = false;
                _sort = sort;
                _limit = 10;
              }),
              itemBuilder: (_) => [
                for (final sort in _Sort.values)
                  PopupMenuItem(
                    value: sort,
                    enabled: !sort.isDistance || _hasPickupPoint,
                    child: Text(sort.label),
                  ),
              ],
            ),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (_error == null || _bins.isNotEmpty)
              Expanded(
                child: Text(
                  'Showing ${matches.take(_limit).length} of ${matches.length} bins',
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
              ),
            Flexible(
              child: TextButton.icon(
                onPressed: _showFillLevelGuide,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                ),
                icon: const Icon(Icons.info_outline, size: 16),
                label: const Text('Fill-level guide', textAlign: TextAlign.end),
              ),
            ),
          ],
        ),
        if (widget.pickupPoint == null)
          Text(
            'Save a map location in your profile home address to see distances.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
        if (matches.isEmpty && _bins.isNotEmpty && widget.pickupPoint == null)
          const SizedBox(height: 8),
        if (matches.isEmpty && _bins.isNotEmpty)
          OutlinedButton(
            style: ecoActionOutline(context),
            onPressed: () => _clear(all: true),
            child: const Text('Clear search and filters'),
          ),
        const SizedBox(height: 6),
        for (final bin in matches.take(_limit))
          Padding(
            key: ValueKey('bin-result-${bin.id}'),
            padding: const EdgeInsets.only(bottom: 12),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: bin.id == _selectedId
                      ? context.accent
                      : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Semantics(
                button: true,
                selected: bin.id == _selectedId,
                child: SmartBinLocationCard(
                  onTap: () => _select(bin, scrollToMap: true),
                  bin: bin,
                  compact: true,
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
        if (matches.length > _limit)
          OutlinedButton.icon(
            style: ecoActionOutline(context),
            onPressed: () => setState(() => _limit += 10),
            icon: const Icon(Icons.expand_more),
            label: const Text('Load more'),
          ),
      ],
    );
  }
}

/// Match the scale's 70/20/10 segments. Stagger close labels when necessary
/// rather than shrinking text or moving the percentage boundaries.
class _FillLevelScaleLabels extends StatelessWidget {
  const _FillLevelScaleLabels({required this.width});
  final double width;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(
      context,
    ).style.copyWith(color: context.colors.muted, fontSize: 12);
    final labels = <({int percent, double left, double width, int row})>[];
    var lineHeight = 0.0;
    var rowCount = 1;
    // Keep the endpoints together; move boundary labels to a second line
    // only if the available width or larger text would make them overlap.
    for (final percent in [0, 100, 70, 90]) {
      final painter = TextPainter(
        text: TextSpan(text: '$percent%', style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final labelWidth = painter.width;
      if (painter.height > lineHeight) lineHeight = painter.height;
      painter.dispose();
      final maxLeft = (width - labelWidth).clamp(0.0, width);
      final left = (width * percent / 100 - labelWidth).clamp(0.0, maxLeft);
      var row = 0;
      while (labels.any(
        (other) =>
            other.row == row &&
            left < other.left + other.width + 6 &&
            left + labelWidth + 6 > other.left,
      )) {
        row++;
      }
      if (row + 1 > rowCount) rowCount = row + 1;
      labels.add((percent: percent, left: left, width: labelWidth, row: row));
    }
    labels.sort((a, b) => a.percent.compareTo(b.percent));
    return SizedBox(
      height: 7 + rowCount * (lineHeight + 4),
      child: Stack(
        children: [
          for (final label in labels) ...[
            Positioned(
              left: (width * label.percent / 100).clamp(0.0, width - 1),
              top: 0,
              child: Container(
                width: 1,
                height: 4,
                color: context.colors.muted,
              ),
            ),
            Positioned(
              left: label.left,
              top: 7 + label.row * (lineHeight + 4),
              width: label.width,
              child: Text('${label.percent}%', style: style),
            ),
          ],
        ],
      ),
    );
  }
}
