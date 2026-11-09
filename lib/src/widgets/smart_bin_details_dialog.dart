import 'package:flutter/material.dart';

import '../models/app_models.dart';
import '../services/smart_bin_distance.dart';
import '../screens/customer/smart_bin_navigation_page.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'smart_bin_status.dart';
import 'smart_bin_accepted_items.dart';

class SmartBinDetailsDialog extends StatefulWidget {
  const SmartBinDetailsDialog({
    super.key,
    required this.bin,
    this.navigationBuilder,
    this.onDispose,
  });

  final SmartBinRecord bin;
  final Widget Function(SmartBinRecord)? navigationBuilder;
  final VoidCallback? onDispose;

  @override
  State<SmartBinDetailsDialog> createState() => _SmartBinDetailsDialogState();
}

class _SmartBinDetailsDialogState extends State<SmartBinDetailsDialog> {
  bool _opening = false;
  String? _error;

  Future<void> _openDirections() async {
    if (_opening) return;
    if (!validMapCoordinates(widget.bin.latitude, widget.bin.longitude)) return;
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              widget.navigationBuilder?.call(widget.bin) ??
              SmartBinNavigationPage(bin: widget.bin),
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
    final validCoordinates = validMapCoordinates(
      widget.bin.latitude,
      widget.bin.longitude,
    );
    return AlertDialog(
      constraints: const BoxConstraints.tightFor(width: 560),
      title: const Text('Bin details'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _BinIdentity(bin: widget.bin),
            const SizedBox(height: 18),
            if (smartBinStatusLabel(widget.bin.status) != 'Unavailable')
              _BinFillCard(bin: widget.bin)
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
                        color: context.colors.green,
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
                              widget.bin.address.trim().isEmpty
                                  ? 'Address not provided.'
                                  : widget.bin.address.trim(),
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
                        icon: const Icon(Icons.directions_outlined, size: 18),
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
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: context.colors.red)),
            ],
            const SizedBox(height: 14),
            const SmartBinAcceptedItems(),
          ],
        ),
      ),
      actions: [
        if (widget.onDispose != null) ...[
          SizedBox(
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
          const SizedBox(height: 10),
        ],
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ),
      ],
    );
  }
}

class _BinIdentity extends StatelessWidget {
  const _BinIdentity({required this.bin});
  final SmartBinRecord bin;

  @override
  Widget build(BuildContext context) {
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          bin.locationName,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Text(
          bin.binCode,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: context.colors.muted, fontSize: 13),
        ),
      ],
    );
    final badge = Tooltip(
      message: smartBinStatusLabel(bin.status),
      child: StatusBadge(smartBinStatusLabel(bin.status), color: bin.color),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: identity),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: (constraints.maxWidth - 76).clamp(0.0, 160.0),
              ),
              child: badge,
            ),
          ],
        );
      },
    );
  }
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
