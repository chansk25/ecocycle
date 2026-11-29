import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/smart_bin_distance.dart';
import 'smart_bin_navigation_page.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/app_loading_indicator.dart';
import '../../widgets/smart_bin_status.dart';

class SmartBinDetailsPage extends StatefulWidget {
  const SmartBinDetailsPage({
    super.key,
    required this.bin,
    this.navigationBuilder,
    required this.reloadBin,
    this.onDispose,
    this.distanceKm,
    this.distanceMessage = 'Route unavailable',
    this.distanceFuture,
  });

  final SmartBinRecord bin;
  final Future<SmartBinRecord?> Function() reloadBin;
  final Widget Function(SmartBinRecord)? navigationBuilder;
  final VoidCallback? onDispose;
  final double? distanceKm;
  final String distanceMessage;
  final Future<double?>? distanceFuture;

  @override
  State<SmartBinDetailsPage> createState() => _SmartBinDetailsPageState();
}

class _SmartBinDetailsPageState extends State<SmartBinDetailsPage> {
  late SmartBinRecord _bin = widget.bin;
  bool _removed = false;
  bool _refreshing = false;
  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final bin = await widget.reloadBin();
      if (!mounted) return;
      setState(() {
        _error = null;
        _removed = bin == null;
        if (bin != null) {
          if (_bin.latitude != bin.latitude ||
              _bin.longitude != bin.longitude) {
            _distanceKm = null;
            _distanceMessage = 'Route unavailable';
          }
          _bin = bin;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not refresh this Smart Bin. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  late double? _distanceKm;
  late String _distanceMessage;
  @override
  void initState() {
    super.initState();
    _distanceKm = widget.distanceKm;
    _distanceMessage = widget.distanceMessage;
    final initialBin = _bin;
    widget.distanceFuture?.then(
      (km) {
        if (!mounted ||
            _bin.latitude != initialBin.latitude ||
            _bin.longitude != initialBin.longitude) {
          return;
        }
        setState(() {
          _distanceKm = km;
          _distanceMessage = 'Route unavailable';
        });
      },
      onError: (Object _) {
        if (mounted) {
          setState(() {
            _distanceKm = null;
            _distanceMessage = 'Route unavailable';
          });
        }
      },
    );
  }

  bool _opening = false;
  String? _error;

  Future<void> _openDirections() async {
    if (_opening) return;
    if (!validMapCoordinates(_bin.latitude, _bin.longitude)) return;
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              widget.navigationBuilder?.call(_bin) ??
              SmartBinNavigationPage(
                bin: _bin,
                showMockGpsDemo:
                    kIsWeb && defaultTargetPlatform == TargetPlatform.windows,
              ),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not open navigation. Please try again.');
      }
    }
    if (!mounted) return;
    setState(() => _opening = false);
  }

  @override
  Widget build(BuildContext context) {
    final validCoordinates = validMapCoordinates(_bin.latitude, _bin.longitude);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Smart Bin details'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Tooltip(
              message: 'Refresh Smart Bin',
              child: OutlinedButton.icon(
                style: ecoActionOutline(context),
                key: const ValueKey('bin-details-refresh'),
                onPressed: _refreshing ? null : _refresh,
                icon: _refreshing
                    ? const AppLoadingIndicator(
                        size: 20,
                        semanticsLabel: 'Refreshing Smart Bin',
                      )
                    : const Icon(Icons.refresh, size: 20),
                label: const Text('Refresh'),
              ),
            ),
          ),
        ],
      ),
      body: AppPage(
        onRefresh: _refresh,
        maxWidth: 560,
        children: [
          if (_removed) ...[
            const Text('This Smart Bin is no longer available.'),
            if (_error != null) Text(_error!),
          ] else
            SurfaceCard(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _BinIdentity(
                    bin: _bin,
                    distanceKm: _distanceKm,
                    distanceMessage: _distanceMessage,
                  ),
                  const SizedBox(height: 18),
                  if (smartBinStatusLabel(_bin.status) != 'Unavailable')
                    _BinFillCard(bin: _bin)
                  else
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: context.colors.bg,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline,
                            color: context.colors.muted,
                            size: 22,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Disposals are paused at this bin. Choose another bin for your disposal.',
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      border: Border.all(color: context.colors.lineSoft),
                      borderRadius: BorderRadius.circular(AppRadii.md),
                    ),
                    key: const ValueKey('smart-bin-address-card'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.location_on_outlined,
                              color: context.accent,
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Address',
                                    style: TextStyle(
                                      color: context.colors.muted,
                                      fontSize: 12,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _bin.address.trim().isEmpty
                                        ? 'Address not provided.'
                                        : _bin.address.trim(),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Tooltip(
                            message: 'Navigate from your current location',
                            child: FilledButton.icon(
                              key: const ValueKey('bin-directions'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 40),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              onPressed: _opening || !validCoordinates
                                  ? null
                                  : _openDirections,
                              icon: const Icon(
                                Icons.directions_outlined,
                                size: 18,
                              ),
                              label: Text(
                                _opening ? 'Navigation open' : 'Get directions',
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!validCoordinates) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Directions are unavailable because this bin’s coordinates are invalid.',
                      style: TextStyle(
                        color: context.colors.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: TextStyle(color: context.colors.red)),
                  ],
                ],
              ),
            ),
        ],
      ),
      bottomNavigationBar: widget.onDispose == null
          ? null
          : SafeArea(
              top: false,
              child: Align(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () {
                          final dispose = widget.onDispose!;
                          Navigator.of(context).pop();
                          dispose();
                        },
                        icon: const Icon(Icons.qr_code_2, size: 18),
                        label: const Text('Dispose'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class _BinIdentity extends StatelessWidget {
  const _BinIdentity({
    required this.bin,
    this.distanceKm,
    required this.distanceMessage,
  });
  final String distanceMessage;
  final SmartBinRecord bin;
  final double? distanceKm;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        bin.locationName,
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 8),
      Tooltip(
        message: bin.binCode,
        child: Text(
          bin.binCode,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: context.colors.muted, fontSize: 13),
        ),
      ),
      const SizedBox(height: 10),
      LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Expanded(
              child: Tooltip(
                message: distanceKm == null
                    ? 'Save a pickup/home map pin in your profile to see the distance.'
                    : 'Driving distance from your saved pickup/home address. Live navigation starts from your current location.',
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
                        key: const ValueKey('smart-bin-details-distance'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.colors.muted,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth * .6),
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
    ],
  );
}

class _BinFillCard extends StatelessWidget {
  const _BinFillCard({required this.bin});
  final SmartBinRecord bin;

  @override
  Widget build(BuildContext context) {
    final color = context.colors.tone(bin.color);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.colors.bg,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        children: [
          ExcludeSemantics(
            child: CustomPaint(
              size: const Size(80, 96),
              painter: _BinGaugePainter(
                bin.fillRatio,
                color,
                context.colors.ink,
                context.colors.lineSoft,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Fill level',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                '${bin.fillLevel}%',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FillMeter(value: bin.fillRatio, color: color, height: 8),
        ],
      ),
    );
  }
}

/// A compact bin silhouette whose contents match the reported percentage.
class _BinGaugePainter extends CustomPainter {
  const _BinGaugePainter(this.ratio, this.color, this.outline, this.background);
  final double ratio;
  final Color color, outline, background;

  @override
  void paint(Canvas canvas, Size size) {
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(12, 15, size.width - 24, size.height - 18),
      const Radius.circular(10),
    );
    canvas.drawRRect(body, Paint()..color = background);
    canvas.save();
    canvas.clipRRect(body.deflate(3));
    final fill = Rect.fromLTRB(
      body.left,
      body.bottom - (body.height - 6) * ratio.clamp(0, 1) - 3,
      body.right,
      body.bottom - 3,
    );
    canvas.drawRect(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: .55), color],
        ).createShader(body.outerRect),
    );
    canvas.restore();
    canvas.drawRRect(
      body,
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(27, 23, size.width - 54, 5),
        const Radius.circular(3),
      ),
      Paint()..color = outline,
    );
    canvas.drawLine(
      const Offset(22, 8),
      Offset(size.width - 22, 8),
      Paint()
        ..color = outline
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_BinGaugePainter oldDelegate) =>
      ratio != oldDelegate.ratio ||
      color != oldDelegate.color ||
      outline != oldDelegate.outline ||
      background != oldDelegate.background;
}
