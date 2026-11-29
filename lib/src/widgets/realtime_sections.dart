import 'app_loading_indicator.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'staff_interactions.dart';

import '../models/app_models.dart';
import '../services/eco_repository.dart';
import '../services/smart_bin_distance.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'eco_map.dart';
import 'smart_bin_status.dart';
import 'smart_bin_refresh_controller.dart';
import '../screens/customer/smart_bin_details_page.dart';

class SmartBinRealtimeMap extends StatefulWidget {
  const SmartBinRealtimeMap({
    super.key,
    this.height = 230,
    this.refreshVersion = 0,
    this.loadBins,
    this.refreshController,
  });

  final double height;
  final int refreshVersion;
  final Stream<List<SmartBinRecord>> Function()? loadBins;
  final SmartBinRefreshController? refreshController;

  @override
  State<SmartBinRealtimeMap> createState() => _SmartBinRealtimeMapState();
}

class _SmartBinRealtimeMapState extends State<SmartBinRealtimeMap> {
  late Stream<List<SmartBinRecord>> _bins = _load();
  Completer<void>? _reloadDone;

  @override
  void initState() {
    super.initState();
    widget.refreshController?.register(_reload);
  }

  Future<void> _reload() {
    final done = _reloadDone = Completer<void>();
    setState(() => _bins = _trackBinReload(_load(), done));
    return done.future;
  }

  @override
  void dispose() {
    widget.refreshController?.unregister(_reload);
    if (_reloadDone?.isCompleted == false) _reloadDone!.complete();
    super.dispose();
  }

  Stream<List<SmartBinRecord>> _load() =>
      widget.loadBins?.call() ?? EcoRepository.instance.smartBinsStream();

  @override
  void didUpdateWidget(SmartBinRealtimeMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshController != widget.refreshController) {
      oldWidget.refreshController?.unregister(_reload);
      widget.refreshController?.register(_reload);
    }
    if (oldWidget.refreshVersion != widget.refreshVersion) _bins = _load();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<SmartBinRecord>>(
      stream: _bins,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const _RealtimeError();
        }

        if (!snapshot.hasData) {
          return SizedBox(
            height: widget.height,
            child: const Center(child: AppLoadingIndicator()),
          );
        }

        final bins = snapshot.data!;

        if (bins.isEmpty) {
          return SizedBox(
            height: widget.height,
            child: const Center(child: Text('No Smart Bins registered yet.')),
          );
        }

        final pins = bins.map(smartBinMapPin).toList();

        return EcoMap(
          key: ValueKey(
            '${bins.first.id}-'
            '${bins.first.latitude}-'
            '${bins.first.longitude}',
          ),
          center: bins.first.point,
          pins: pins,
          onPinTap: (pin) {
            final bin = bins[pins.indexOf(pin)];
            showSmartBinMapDetails(
              context,
              bin,
              reloadBin: () async => (await _load().first)
                  .where((b) => b.id == bin.id)
                  .firstOrNull,
            );
          },
          height: widget.height,
        );
      },
    );
  }
}

MapPinData smartBinMapPin(SmartBinRecord bin) => MapPinData(
  title: bin.locationName,
  subtitle:
      '${bin.binCode}'
      '${bin.address.trim().isEmpty ? '' : '\n${bin.address.trim()}'}'
      '\nStatus: ${smartBinStatusLabel(bin.status)}'
      '${smartBinStatusLabel(bin.status) == 'Unavailable' ? '' : '\nFill level: ${bin.fillLevel}%'}',
  point: bin.point,
  icon: bin.mapPin.icon,
  color: bin.color,
);

Future<void> showSmartBinMapDetails(
  BuildContext context,
  SmartBinRecord bin, {
  Widget Function(SmartBinRecord)? navigationBuilder,
  VoidCallback? onDispose,
  double? distanceKm,
  String distanceMessage = 'Route unavailable',
  Future<double?>? distanceFuture,
  required Future<SmartBinRecord?> Function() reloadBin,
}) => Navigator.of(context).push<void>(
  StaffAppearance.route<void>(
    context,
    builder: (_) => SmartBinDetailsPage(
      bin: bin,
      navigationBuilder: navigationBuilder,
      reloadBin: reloadBin,
      onDispose: onDispose,
      distanceKm: distanceKm,
      distanceMessage: distanceMessage,
      distanceFuture: distanceFuture,
    ),
  ),
);

class SmartBinRealtimeList extends StatefulWidget {
  const SmartBinRealtimeList({
    super.key,
    this.binsStream,
    this.refreshVersion = 0,
    this.loadBins,
    this.refreshController,
  });

  final Stream<List<SmartBinRecord>>? binsStream;
  final int refreshVersion;
  final Stream<List<SmartBinRecord>> Function()? loadBins;
  final SmartBinRefreshController? refreshController;

  @override
  State<SmartBinRealtimeList> createState() => _SmartBinRealtimeListState();
}

class _SmartBinRealtimeListState extends State<SmartBinRealtimeList>
    with AutomaticKeepAliveClientMixin {
  late Stream<List<SmartBinRecord>> _bins = _load();
  Completer<void>? _reloadDone;

  @override
  void initState() {
    super.initState();
    widget.refreshController?.register(_reload);
  }

  Future<void> _reload() {
    final done = _reloadDone = Completer<void>();
    setState(() => _bins = _trackBinReload(_load(), done));
    return done.future;
  }

  Stream<List<SmartBinRecord>> _load() =>
      widget.loadBins?.call() ??
      widget.binsStream ??
      EcoRepository.instance.smartBinsStream();

  @override
  void didUpdateWidget(SmartBinRealtimeList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshController != widget.refreshController) {
      oldWidget.refreshController?.unregister(_reload);
      widget.refreshController?.register(_reload);
    }
    if (oldWidget.refreshVersion != widget.refreshVersion ||
        oldWidget.binsStream != widget.binsStream) {
      _bins = _load();
    }
  }

  final _search = TextEditingController();
  String _query = '';
  _BinFilter _filter = _BinFilter.all;
  int _visibleLimit = 10;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    widget.refreshController?.unregister(_reload);
    if (_reloadDone?.isCompleted == false) _reloadDone!.complete();
    _search.dispose();
    super.dispose();
  }

  void _resetFilters() {
    _search.clear();
    setState(() {
      _query = '';
      _filter = _BinFilter.all;
      _visibleLimit = 10;
    });
  }

  bool _matches(SmartBinRecord bin) {
    final available =
        ['normal', 'almost_full'].contains(bin.status) && bin.fillLevel < 90;
    final matchesStatus = switch (_filter) {
      _BinFilter.all => true,
      _BinFilter.normal => available && bin.status == 'normal',
      _BinFilter.almostFull => available && bin.status == 'almost_full',
      _BinFilter.unavailable => !available,
    };
    return matchesStatus &&
        [
          bin.binCode,
          bin.locationName,
          bin.address,
          bin.name,
        ].any((value) => value.toLowerCase().contains(_query));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _search,
          decoration: InputDecoration(
            labelText: 'Search bin code, location name or address',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _search.clear();
                      setState(() {
                        _query = '';
                        _visibleLimit = 10;
                      });
                    },
                  ),
          ),
          onChanged: (value) => setState(() {
            _query = value.trim().toLowerCase();
            _visibleLimit = 10;
          }),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            for (final filter in _BinFilter.values)
              ChoiceChip(
                label: Text(filter.label),
                selected: _filter == filter,
                onSelected: (_) => setState(() {
                  _filter = filter;
                  _visibleLimit = 10;
                }),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Filters apply to this list. Connection is checked when generating a QR.',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        const SizedBox(height: 16),
        StreamBuilder<List<SmartBinRecord>>(
          stream: _bins,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const _RealtimeError();
            }

            if (!snapshot.hasData) {
              return const Center(child: AppLoadingIndicator());
            }

            final bins = snapshot.data!;

            if (bins.isEmpty) {
              return const Center(child: Text('No Smart Bins registered yet.'));
            }

            final matches = bins.where(_matches).toList()
              ..sort((a, b) {
                final byCode = a.binCode.compareTo(b.binCode);
                return byCode != 0 ? byCode : a.id.compareTo(b.id);
              });
            final visible = matches.take(_visibleLimit).toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Showing ${visible.length} of ${matches.length} bins',
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
                const SizedBox(height: 12),
                if (matches.isEmpty)
                  SurfaceCard(
                    child: Column(
                      children: [
                        Icon(Icons.search_off, color: context.colors.muted),
                        const SizedBox(height: 8),
                        const Text(
                          'No bins match your search or filter.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          style: ecoActionOutline(context),
                          onPressed: _resetFilters,
                          child: const Text('Clear search and filters'),
                        ),
                      ],
                    ),
                  ),
                for (final bin in visible)
                  Padding(
                    key: ValueKey(bin.id),
                    padding: const EdgeInsets.only(bottom: 12),
                    child: SmartBinLocationCard(bin: bin),
                  ),
                if (visible.length < matches.length)
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _visibleLimit += 10),
                    icon: const Icon(Icons.expand_more),
                    label: const Text('Load more'),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

Stream<List<SmartBinRecord>> _trackBinReload(
  Stream<List<SmartBinRecord>> source,
  Completer<void> done,
) => source
    .timeout(
      const Duration(seconds: 15),
      onTimeout: (sink) {
        if (!done.isCompleted) {
          done.complete();
          sink.addError(TimeoutException('Smart Bin refresh timed out.'));
        }
      },
    )
    .transform(
      StreamTransformer.fromHandlers(
        handleData: (data, sink) {
          if (!done.isCompleted) done.complete();
          sink.add(data);
        },
        handleError: (Object error, StackTrace stack, sink) {
          if (!done.isCompleted) done.complete();
          sink.addError(error, stack);
        },
        handleDone: (sink) {
          if (!done.isCompleted) done.complete();
          sink.close();
        },
      ),
    );

enum _BinFilter {
  all('All'),
  normal('Normal'),
  almostFull('Almost full'),
  unavailable('Unavailable/Full');

  const _BinFilter(this.label);
  final String label;
}

/// A presentation of the stored monitoring values, not a connectivity check.
class SmartBinLocationCard extends StatelessWidget {
  const SmartBinLocationCard({
    super.key,
    required this.bin,
    this.distanceKm,
    this.showDistance = false,
    this.compact = false,
    this.distanceMessage = 'Distance unavailable',
    this.onTap,
  });
  final SmartBinRecord bin;
  final double? distanceKm;
  final bool showDistance;
  final bool compact;
  final String distanceMessage;
  final VoidCallback? onTap;

  Widget _buildCompact(BuildContext context) {
    final colors = context.colors;
    final status = smartBinStatusLabel(bin.status);
    final showFillLevel = status != 'Unavailable';
    final address = bin.address.trim();
    final detail = TextStyle(color: colors.muted, fontSize: 12);
    final distance = Text(
      distanceKm == null
          ? distanceMessage
          : '${formatSmartBinDistance(distanceKm!)} away',
      textAlign: TextAlign.end,
      style: detail.copyWith(fontWeight: FontWeight.w700),
    );
    return SurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: colors.greenSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.location_on_outlined,
              size: 20,
              color: colors.greenDeep,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        bin.locationName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (onTap != null) ...[
                      const SizedBox(width: 8),
                      Icon(Icons.chevron_right, size: 18, color: colors.muted),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: detail,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: StatusBadge(status, color: bin.color),
                      ),
                    ),
                  ],
                ),
                if (showFillLevel) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: Row(
                          children: [
                            Flexible(child: Text('Fill level', style: detail)),
                            const SizedBox(width: 6),
                            Text(
                              '${bin.fillLevel}%',
                              style: detail.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (showDistance) ...[
                        const SizedBox(width: 8),
                        Expanded(flex: 2, child: distance),
                      ],
                    ],
                  ),
                  const SizedBox(height: 5),
                  FillMeter(value: bin.fillRatio, color: bin.color, height: 5),
                ] else if (showDistance) ...[
                  const SizedBox(height: 12),
                  distance,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (compact) return _buildCompact(context);
    const titleStyle = TextStyle(
      fontSize: 17,
      height: 1.3,
      fontWeight: FontWeight.w800,
    );
    final detailStyle = TextStyle(
      color: context.colors.muted,
      fontSize: 12,
      height: 1.3,
    );
    final codeStyle = detailStyle.copyWith(fontWeight: FontWeight.w600);
    const fillStyle = TextStyle(
      fontSize: 15,
      height: 1.3,
      fontWeight: FontWeight.w800,
    );
    // Reserve identical line slots for every card, measured using the actual
    // font and accessibility scale. Full text remains in tooltips/details.
    double lineHeight(TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(
          text: 'Ag',
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final titleHeight = lineHeight(titleStyle) * 2;
    final codeHeight = lineHeight(codeStyle);
    final detailHeight = lineHeight(detailStyle) * 2;
    final fillValueHeight = lineHeight(fillStyle);
    final fillRowHeight = detailHeight > fillValueHeight
        ? detailHeight
        : fillValueHeight;
    final description = [
      if (bin.name != bin.binCode && bin.name != bin.locationName) bin.name,
      if (bin.address.trim().isNotEmpty) bin.address.trim(),
    ].join(' · ');
    final unavailable = smartBinStatusLabel(bin.status) == 'Unavailable';
    return SurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.location_on_outlined, color: context.accent, size: 23),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: titleHeight,
                  child: Tooltip(
                    message: bin.locationName,
                    child: Text(
                      bin.locationName,
                      style: titleStyle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: codeHeight,
            child: Tooltip(
              message: bin.binCode,
              child: Text(
                bin.binCode,
                style: codeStyle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: detailHeight,
            width: double.infinity,
            child: Tooltip(
              message: description.isEmpty
                  ? 'Address not provided.'
                  : description,
              child: Text(
                description.isEmpty ? 'Address not provided.' : description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: detailStyle,
              ),
            ),
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                if (showDistance)
                  Expanded(
                    child: Row(
                      children: [
                        Icon(
                          Icons.near_me_outlined,
                          size: 16,
                          color: context.accent,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            distanceKm == null
                                ? distanceMessage
                                : '${formatSmartBinDistance(distanceKm!)} away',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: codeStyle,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  const Spacer(),
                const SizedBox(width: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * .6,
                  ),
                  child: Tooltip(
                    message: smartBinStatusLabel(bin.status),
                    child: StatusBadge(
                      smartBinStatusLabel(bin.status),
                      color: bin.color,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            height: fillRowHeight + 34,
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: context.colors.bg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: unavailable
                ? Row(
                    children: [
                      Icon(
                        Icons.sensors_off_outlined,
                        size: 18,
                        color: context.colors.muted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Fill reading unavailable',
                          style: detailStyle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  )
                : Column(
                    children: [
                      SizedBox(
                        height: fillRowHeight,
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Fill level',
                                style: detailStyle,
                                maxLines: 2,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text('${bin.fillLevel}%', style: fillStyle),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      FillMeter(
                        value: bin.fillRatio,
                        color: bin.color,
                        height: 6,
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _RealtimeError extends StatelessWidget {
  const _RealtimeError();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.colors.amberSoft,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: AppColors.amber.withValues(alpha: 0.35)),
      ),
      child: Text(
        'Unable to load Smart Bin data from Supabase.',
        style: TextStyle(
          color: context.colors.amber,
          fontSize: 12,
          height: 1.35,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
