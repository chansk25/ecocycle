import 'package:flutter/material.dart';
import '../../models/admin_data.dart';
import '../../services/report_insights.dart';
import '../../services/operational_report_section.dart';
import '../../models/service_flow_data.dart' show formatRm, formatRmSigned;
import '../../theme/app_theme.dart';
import '../../widgets/report_visuals.dart';
import '../../widgets/report_chart_variants.dart';

class AdminCollectionMarketReport extends StatelessWidget {
  const AdminCollectionMarketReport({
    super.key,
    required this.summary,
    required this.download,
  });
  final Widget Function(OperationalReportSection) download;
  final ReportSummary summary;
  @override
  Widget build(BuildContext context) {
    final s = summary;
    final bookings = s.bookingsByStatus.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ReportGroupHeading(
          ReportGroup.collection,
          'Home pickups, buyback payouts and marketplace payments.',
        ),
        const SizedBox(height: 16),
        ReportColumns(
          left: ReportMetric(
            label: 'Pickups completed in period',
            value: '${s.collectionsCompleted}',
            note: 'By completion date, including pickups booked earlier.',
          ),
          right: ReportMetric(
            label: 'Customer payments received',
            value: formatRm(s.revenue),
            note: 'Gross payments by payment date, before refunds.',
            color: context.colors.blue,
          ),
        ),
        const SizedBox(height: 16),
        ReportColumns(
          left: ReportPanel(
            section: OperationalReportSection.bookings,
            download: download,
            insight: bookingInsight(s),
            child: ReportDistribution(
              center: s.bookings == 0
                  ? '—'
                  : reportPercent(
                      s.bookingsByStatus['completed'] ?? 0,
                      s.bookings,
                    ),
              caption: 'completed bookings',
              rows: [
                for (final e in bookings)
                  ReportBar(
                    reportStatusLabel(e.key),
                    e.value,
                    e.key == 'completed'
                        ? context.colors.green
                        : e.key == 'cancelled' || e.key == 'rejected'
                        ? context.colors.red
                        : context.colors.blue,
                  ),
              ],
            ),
          ),
          right: ReportPanel(
            section: OperationalReportSection.payments,
            download: download,
            insight: paymentInsight(s),
            child: ReportColumnChart(
              money: true,
              rows: [
                ReportBar(
                  'Customer payments',
                  s.revenue,
                  context.colors.blue,
                  display: formatRm(s.revenue),
                ),
                ReportBar(
                  'Customer refunds',
                  s.refundsAmount,
                  context.colors.red,
                  display: formatRm(s.refundsAmount),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        ReportColumns(
          left: ReportPanel(
            section: OperationalReportSection.payouts,
            download: download,
            insight: s.payoutsPendingCount > 0
                ? '${s.payoutsPendingCount} ${s.payoutsPendingCount == 1 ? 'payout is' : 'payouts are'} currently waiting, totalling ${formatRm(s.payoutsPendingAmount)}.'
                : 'No outstanding payouts are recorded.',
            child: ReportFactTiles(
              maxColumns: 3,
              facts: [
                ReportFact(
                  'Offers accepted · period',
                  formatRm(s.buybackValue),
                  Icons.handshake_outlined,
                  context.colors.blue,
                ),
                ReportFact(
                  'Payouts paid · period',
                  formatRm(s.payoutsPaidAmount),
                  Icons.check_circle_outline,
                  context.colors.green,
                ),
                ReportFact(
                  'Payouts waiting · current',
                  formatRm(s.payoutsPendingAmount),
                  Icons.schedule_outlined,
                  context.colors.amber,
                ),
              ],
            ),
          ),
          right: ReportPanel(
            section: OperationalReportSection.resale,
            download: download,
            insight: resaleInsight(s),
            child: ReportFactTiles(
              maxColumns: 2,
              facts: [
                ReportFact(
                  'Sales · devices sold',
                  s.resale == null ? '—' : formatRm(s.resale!.sales),
                  Icons.sell_outlined,
                  context.colors.blue,
                ),
                ReportFact(
                  'Buyback cost',
                  s.resale == null ? '—' : formatRm(s.resale!.buybackCost),
                  Icons.handshake_outlined,
                  context.colors.amber,
                ),
                ReportFact(
                  'Refurbishment cost',
                  s.resale == null
                      ? '—'
                      : formatRm(s.resale!.refurbishmentCost),
                  Icons.build_outlined,
                  context.colors.amber,
                ),
                ReportFact(
                  'Gross margin',
                  s.resale == null
                      ? '—'
                      : formatRmSigned(s.resale!.grossMargin),
                  Icons.trending_up,
                  (s.resale?.grossMargin ?? 0) < 0
                      ? context.colors.red
                      : context.colors.green,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        ReportPanel(
          section: OperationalReportSection.service,
          download: download,
          child: Column(
            children: [
              ReportFactTiles(
                maxColumns: 3,
                facts: [
                  ReportFact(
                    'New customers',
                    '${s.newCustomers}',
                    Icons.person_add_alt_outlined,
                    context.colors.blue,
                  ),
                  ReportFact(
                    'Orders placed',
                    '${s.orders}',
                    Icons.shopping_bag_outlined,
                    context.colors.green,
                  ),
                  ReportFact(
                    'Visit exceptions',
                    '${s.visitExceptions}',
                    Icons.report_problem_outlined,
                    context.colors.amber,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(color: context.colors.line),
              ReportRating(
                label: 'Collection process rating',
                value: s.avgProcessRating,
              ),
              ReportRating(
                label: 'Collector rating',
                value: s.avgCollectorRating,
              ),
            ],
          ),
        ),
      ],
    );
  }
}
