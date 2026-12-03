import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../services/operational_report_section.dart';
import 'app_widgets.dart';

class ReportBar {
  const ReportBar(this.label, this.value, this.color, {this.display});
  final String label;
  final num value;
  final Color color;
  final String? display;
}

/// Direct labels keep the report readable without relying on colour or hover.
class ReportBars extends StatelessWidget {
  const ReportBars({
    super.key,
    required this.rows,
    this.emptyText = 'No activity in this period.',
  });
  final List<ReportBar> rows;
  final String emptyText;
  @override
  Widget build(BuildContext context) {
    final maximum = rows.fold<double>(
      0,
      (n, r) => math.max(n, r.value.toDouble()),
    );
    if (maximum <= 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Text(emptyText, style: TextStyle(color: context.colors.muted)),
      );
    }
    return Column(
      children: [
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Semantics(
              container: true,
              label: '${row.label}: ${row.display ?? row.value}',
              excludeSemantics: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          row.label,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        row.display ?? '${row.value}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: LinearProgressIndicator(
                      value: (row.value / maximum).clamp(0, 1).toDouble(),
                      minHeight: 10,
                      color: row.color,
                      backgroundColor: context.colors.lineSoft,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class ReportGroupHeading extends StatelessWidget {
  const ReportGroupHeading(this.group, this.description, {super.key});
  final ReportGroup group;
  final String description;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (group) {
      ReportGroup.collection => (
        Icons.local_shipping_outlined,
        context.colors.green,
      ),
      ReportGroup.bins => (Icons.delete_outline_rounded, context.colors.blue),
      ReportGroup.rewards => (
        Icons.card_giftcard_outlined,
        context.colors.green,
      ),
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SoftIcon(icon: icon, color: color, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  group.title,
                  style: AppType.heading(
                    size: 22,
                    weight: FontWeight.w800,
                    color: context.colors.ink,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: TextStyle(color: context.colors.muted, height: 1.45),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class ReportPanel extends StatelessWidget {
  const ReportPanel({
    super.key,
    required this.section,
    required this.download,
    required this.child,
    this.insight,
  });
  final OperationalReportSection section;
  final Widget Function(OperationalReportSection) download;
  final Widget child;
  final String? insight;
  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  section.title,
                  style: AppType.heading(
                    size: 17.5,
                    weight: FontWeight.w800,
                    color: context.colors.ink,
                    height: 1.25,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            download(section),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          section.description,
          style: TextStyle(
            fontSize: 12,
            color: context.colors.muted,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 16),
        child,
        if (insight != null) ...[
          const SizedBox(height: 16),
          // The takeaway, marked so it is not read as another caption.
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
            decoration: BoxDecoration(
              color: context.colors.green.withValues(alpha: .07),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.lightbulb_outline_rounded,
                    size: 17,
                    color: context.colors.green,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    insight!,
                    style: TextStyle(
                      fontSize: 13,
                      color: context.colors.ink,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    ),
  );
}

class ReportColumns extends StatelessWidget {
  const ReportColumns({super.key, required this.left, required this.right});
  final Widget left, right;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) =>
        c.maxWidth >= 760 && MediaQuery.textScalerOf(context).scale(1) <= 1.3
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: left),
              const SizedBox(width: 16),
              Expanded(child: right),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [left, const SizedBox(height: 16), right],
          ),
  );
}

class ReportMetric extends StatelessWidget {
  const ReportMetric({
    super.key,
    required this.label,
    required this.value,
    required this.note,
    this.color,
  });
  final String label, value, note;
  final Color? color;
  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppType.label(context, size: 12.5)),
        const SizedBox(height: 10),
        Text(
          value,
          style: AppType.heading(
            size: 31,
            weight: FontWeight.w800,
            color: color ?? context.colors.green,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          note,
          style: TextStyle(
            fontSize: 12,
            color: context.colors.muted,
            height: 1.4,
          ),
        ),
      ],
    ),
  );
}

class ReportRing extends StatelessWidget {
  const ReportRing({
    super.key,
    required this.rows,
    required this.center,
    required this.caption,
  });
  final List<ReportBar> rows;
  final String center, caption;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '$caption: $center',
    child: Column(
      children: [
        Center(
          child: SizedBox(
            width: 160,
            height: 160,
            child: CustomPaint(
              painter: _RingPainter(rows, context.colors.lineSoft),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(30),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      center,
                      style: AppType.heading(
                        size: 27,
                        weight: FontWeight.w800,
                        color: context.colors.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          caption,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: context.colors.muted),
        ),
      ],
    ),
  );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.rows, this.track);
  final List<ReportBar> rows;
  final Color track;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(10, 10, size.width - 20, size.height - 20);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16;
    canvas.drawOval(rect, paint..color = track);
    final total = rows.fold<double>(
      0,
      (n, r) => n + math.max(0, r.value.toDouble()),
    );
    if (total == 0) return;
    var start = -math.pi / 2;
    for (final row in rows) {
      final sweep = math.max(0, row.value.toDouble()) / total * 2 * math.pi;
      canvas.drawArc(rect, start, sweep, false, paint..color = row.color);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) => true;
}
