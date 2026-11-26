import '../services/report_insights.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'report_visuals.dart';

/// A part-to-whole chart with direct values; never used for unrelated cohorts.
class ReportDistribution extends StatelessWidget {
  const ReportDistribution({
    super.key,
    required this.rows,
    required this.center,
    required this.caption,
  });
  final List<ReportBar> rows;
  final String center, caption;

  @override
  Widget build(BuildContext context) {
    final total = rows.fold<double>(
      0,
      (sum, row) => sum + math.max(0, row.value.toDouble()),
    );
    final legend = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (total == 0)
          Text(
            'No activity in this period.',
            style: TextStyle(color: context.colors.muted),
          ),
        for (final row in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: row.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    row.label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      row.display ?? '${row.value}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                      ),
                    ),
                    if (total > 0)
                      Text(
                        reportPercent(math.max(0, row.value.toDouble()), total),
                        style: TextStyle(
                          fontSize: 12,
                          color: context.colors.muted,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
    final ring = ReportRing(rows: rows, center: center, caption: caption);
    return LayoutBuilder(
      builder: (context, constraints) =>
          constraints.maxWidth >= 400 &&
              MediaQuery.textScalerOf(context).scale(1) <= 1.3
          ? Row(
              children: [
                SizedBox(width: 180, child: ring),
                const SizedBox(width: 24),
                Expanded(child: legend),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [ring, const SizedBox(height: 12), legend],
            ),
    );
  }
}

String reportAxisNumber(num value) {
  if (value.abs() >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}m';
  if (value.abs() >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
  return value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(1);
}

/// Comparisons on a shared zero baseline. No interpolated time trend is invented.
class ReportColumnChart extends StatelessWidget {
  const ReportColumnChart({super.key, required this.rows, this.money = false});
  final List<ReportBar> rows;
  final bool money;

  @override
  Widget build(BuildContext context) {
    final maximum = rows.fold<double>(
      0,
      (value, row) => math.max(value, row.value.toDouble()),
    );
    if (maximum <= 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(
          'No activity in this period.',
          style: TextStyle(color: context.colors.muted),
        ),
      );
    }
    // Round the common axis upward so a tick never truncates the largest value.
    final rawStep = maximum / 4;
    final magnitude = math
        .pow(10, (math.log(rawStep) / math.ln10).floor())
        .toDouble();
    final fraction = rawStep / magnitude;
    final nice = const [
      1.0,
      1.5,
      2.0,
      2.5,
      5.0,
      10.0,
    ].firstWhere((n) => n >= fraction);
    final tickStep = money
        ? math.max(.01, nice * magnitude)
        : math.max(1, (nice * magnitude).ceil());
    final ceiling = tickStep * 4;
    const axisWidth = 52.0;
    const plotHeight = 172.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final labelWidth = (constraints.maxWidth - axisWidth) / rows.length;
        if (rows.length >= 3 &&
            labelWidth < MediaQuery.textScalerOf(context).scale(82)) {
          return ReportBars(rows: rows);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: axisWidth),
              child: Row(
                children: [
                  for (final row in rows)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            row.display ?? '${row.value}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: row.color,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: axisWidth,
                  height: plotHeight,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var tick = 4; tick >= 0; tick--)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '${money ? 'RM ' : ''}${money && ceiling < 4 ? (ceiling * tick / 4).toStringAsFixed(2) : reportAxisNumber(ceiling * tick / 4)}',
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              fontSize: 10,
                              color: context.colors.muted,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: SizedBox(
                    height: plotHeight,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              for (var tick = 0; tick < 5; tick++)
                                Container(
                                  height: 1,
                                  color: context.colors.line,
                                ),
                            ],
                          ),
                        ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (final row in rows)
                              Expanded(
                                child: Semantics(
                                  label:
                                      '${row.label}: ${row.display ?? row.value}',
                                  child: Tooltip(
                                    message:
                                        '${row.label}: ${row.display ?? row.value}',
                                    child: Align(
                                      alignment: Alignment.bottomCenter,
                                      child: FractionallySizedBox(
                                        widthFactor: .52,
                                        child: Container(
                                          key: ValueKey(
                                            'report-column-${row.label}',
                                          ),
                                          height:
                                              plotHeight *
                                              (row.value / ceiling).clamp(0, 1),
                                          constraints: const BoxConstraints(
                                            maxWidth: 68,
                                          ),
                                          decoration: BoxDecoration(
                                            color: row.color,
                                            borderRadius:
                                                const BorderRadius.vertical(
                                                  top: Radius.circular(9),
                                                ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: axisWidth),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final row in rows)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          row.label,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class ReportFact {
  const ReportFact(this.label, this.value, this.icon, this.color);
  final String label, value;
  final IconData icon;
  final Color color;
}

class ReportFactTiles extends StatelessWidget {
  const ReportFactTiles({super.key, required this.facts, this.maxColumns = 2});
  final List<ReportFact> facts;
  final int maxColumns;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
      final columns = largeText
          ? 1
          : constraints.maxWidth >= 480
          ? math.min(maxColumns, 3)
          : constraints.maxWidth >= 300
          ? math.min(maxColumns, 2)
          : 1;
      final width = (constraints.maxWidth - 10 * (columns - 1)) / columns;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final fact in facts)
            SizedBox(
              width: width,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: fact.color.withValues(alpha: .06),
                  border: Border.all(color: fact.color.withValues(alpha: .18)),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(fact.icon, color: fact.color, size: 21),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          fact.value,
                          style: TextStyle(
                            fontSize: 23,
                            color: fact.color,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      fact.label,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.colors.muted,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class ReportRating extends StatelessWidget {
  const ReportRating({super.key, required this.label, required this.value});
  final String label;
  final double? value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var star = 0; star < 5; star++)
                    SizedBox(
                      width: 24,
                      height: 24,
                      child: Stack(
                        children: [
                          Icon(
                            Icons.star_border_rounded,
                            color: context.colors.line,
                            size: 24,
                          ),
                          ClipRect(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              widthFactor: ((value ?? 0) - star).clamp(0, 1),
                              child: Icon(
                                Icons.star_rounded,
                                color: context.colors.amber,
                                size: 24,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Text(
              value == null
                  ? 'No feedback'
                  : '${value!.toStringAsFixed(1)} / 5',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                color: context.colors.ink,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

/// A single 100% strip only for two parts of the same population.
class ReportSourceSplit extends StatelessWidget {
  const ReportSourceSplit({super.key, required this.rows});
  final List<ReportBar> rows;

  @override
  Widget build(BuildContext context) {
    final total = rows.fold<int>(
      0,
      (sum, row) => sum + math.max(0, row.value.toInt()),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ReportFactTiles(
          facts: [
            for (var i = 0; i < rows.length; i++)
              ReportFact(
                rows[i].label,
                '${rows[i].value}',
                i == 0 ? Icons.recycling_outlined : Icons.science_outlined,
                rows[i].color,
              ),
          ],
        ),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: SizedBox(
            height: 20,
            child: total == 0
                ? ColoredBox(color: context.colors.lineSoft)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final row in rows)
                        if (row.value > 0)
                          Expanded(
                            flex: row.value.toInt(),
                            child: Tooltip(
                              message: '${row.label}: ${row.value}',
                              child: ColoredBox(
                                key: ValueKey('report-split-${row.label}'),
                                color: row.color,
                              ),
                            ),
                          ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          total == 0
              ? 'No disposal records in this period.'
              : rows
                    .map(
                      (row) =>
                          '${row.label}: ${reportPercent(row.value, total)}',
                    )
                    .join(' · '),
          style: TextStyle(
            fontSize: 12,
            color: context.colors.muted,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}
