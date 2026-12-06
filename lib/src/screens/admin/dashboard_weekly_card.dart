import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/dashboard_weekly_activity.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

class DashboardWeeklyCard extends StatefulWidget {
  const DashboardWeeklyCard({
    super.key,
    required this.revision,
    this.load = DashboardWeek.load,
  });
  final int revision;
  final Future<DashboardWeek> Function() load;

  @override
  State<DashboardWeeklyCard> createState() => _DashboardWeeklyCardState();
}

class _DashboardWeeklyCardState extends State<DashboardWeeklyCard>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  WeeklyMetric metric = WeeklyMetric.pickups;
  late Future<DashboardWeek> week = _load();
  Future<DashboardWeek> _load() async => widget.load();

  @override
  void didUpdateWidget(DashboardWeeklyCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revision != oldWidget.revision ||
        widget.load != oldWidget.load) {
      week = _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: FutureBuilder<DashboardWeek>(
        future: week,
        builder: (context, snapshot) {
          final data = snapshot.data;
          final dates = MaterialLocalizations.of(context);
          final subtitle = data == null
              ? null
              : '${dates.formatShortMonthDay(data.days.first.date)} – ${dates.formatShortMonthDay(data.days.last.date)} · Malaysia time';
          final header = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Last 7 days',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (subtitle != null)
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12, color: context.colors.muted),
                ),
            ],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              if (snapshot.hasError) ...[
                const SizedBox(height: 14),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    const Text('Weekly activity could not be loaded.'),
                    OutlinedButton(
                      onPressed: () => setState(() {
                        week = _load();
                      }),
                      child: const Text('Retry activity'),
                    ),
                  ],
                ),
              ] else if (data == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: LinearProgressIndicator(),
                )
              else ...[
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (_, bounds) {
                    final narrow =
                        bounds.maxWidth < 600 ||
                        MediaQuery.textScalerOf(context).scale(14) > 21;
                    int total(WeeklyMetric m) => data.days.fold(
                      0,
                      (sum, d) => sum + d.metrics[m]!.counted(m),
                    );
                    if (narrow) {
                      return ecoSelectField<WeeklyMetric>(
                        context,
                        key: ValueKey(metric),
                        initialValue: metric,
                        decoration: const InputDecoration(
                          labelText: 'Activity',
                        ),
                        items: [
                          for (final m in WeeklyMetric.values)
                            DropdownMenuItem(
                              value: m,
                              child: Text('${m.label} · ${total(m)}'),
                            ),
                        ],
                        onChanged: (m) {
                          if (m != null) setState(() => metric = m);
                        },
                      );
                    }
                    return Row(
                      children: [
                        for (final m in WeeklyMetric.values) ...[
                          if (m != WeeklyMetric.values.first)
                            const SizedBox(width: 10),
                          Expanded(
                            child: Semantics(
                              selected: metric == m,
                              button: true,
                              child: Material(
                                color: metric == m
                                    ? context.colors.greenSoft
                                    : context.colors.field,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: BorderSide(
                                    color: metric == m
                                        ? context.colors.green
                                        : context.colors.lineSoft,
                                  ),
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(12),
                                  onTap: () => setState(() => metric = m),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            m.label,
                                            style: TextStyle(
                                              fontWeight: FontWeight.w600,
                                              color: metric == m
                                                  ? context.colors.green
                                                  : context.colors.ink,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '${total(m)}',
                                          style: AppType.heading(
                                            size: 21,
                                            weight: FontWeight.w800,
                                            color: metric == m
                                                ? context.colors.green
                                                : context.colors.ink,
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
                      ],
                    );
                  },
                ),
                const SizedBox(height: 18),
                _WeekChart(days: data.days, metric: metric),
                if (data.days.any((d) => d.metrics[metric]!.unknown > 0))
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      '${data.days.fold<int>(0, (sum, d) => sum + d.metrics[metric]!.unknown)} with an unverified source excluded.',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.colors.muted,
                      ),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _WeekChart extends StatelessWidget {
  const _WeekChart({required this.days, required this.metric});
  final List<ActivityDay> days;
  final WeeklyMetric metric;
  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    final peak = days.fold(
      1,
      (highest, d) => math.max(highest, d.metrics[metric]!.counted(metric)),
    );
    final muted = TextStyle(color: context.colors.muted, fontSize: 12);
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth < 250 ||
            MediaQuery.textScalerOf(context).scale(14) > 21) {
          return Column(
            children: [
              for (final day in days)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(dates.formatShortMonthDay(day.date)),
                      ),
                      Text('${day.metrics[metric]!.counted(metric)}'),
                    ],
                  ),
                ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final day in days)
              Expanded(
                child: Builder(
                  builder: (context) {
                    final total = day.metrics[metric]!.counted(metric);
                    final label = '${dates.formatFullDate(day.date)} · $total';
                    return Semantics(
                      label: label,
                      child: ExcludeSemantics(
                        child: Tooltip(
                          message: label,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              SizedBox(
                                height: 110,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    Text(
                                      '$total',
                                      style: TextStyle(
                                        color: total == 0
                                            ? context.colors.muted
                                            : context.colors.ink,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    if (total > 0)
                                      ClipRRect(
                                        borderRadius:
                                            const BorderRadius.vertical(
                                              top: Radius.circular(7),
                                            ),
                                        child: SizedBox(
                                          width: math.min(
                                            46,
                                            bounds.maxWidth / 13,
                                          ),
                                          height: 78 * total / peak,
                                          child: ColoredBox(
                                            color: context.colors.green,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Divider(
                                height: 1,
                                thickness: 1,
                                color: context.colors.line,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                bounds.maxWidth < 500
                                    ? '${day.date.day}'
                                    : dates.formatShortMonthDay(day.date),
                                style: muted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
