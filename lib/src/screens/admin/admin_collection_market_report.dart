import 'package:flutter/material.dart';
import '../../models/admin_data.dart';
import '../../services/report_insights.dart';
import '../../models/service_flow_data.dart' show formatRm;
import '../../theme/app_theme.dart';
import '../../widgets/report_visuals.dart';
import '../../widgets/report_chart_variants.dart';

class AdminCollectionMarketReport extends StatelessWidget {
  const AdminCollectionMarketReport({super.key, required this.summary});
  final ReportSummary summary;
  @override
  Widget build(BuildContext context) {
    final s = summary;
    final bookings = s.bookingsByStatus.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Collection & Marketplace',
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'How much activity took place, and what needs follow-up?',
          style: TextStyle(color: context.colors.muted),
        ),
        const SizedBox(height: 16),
        ReportColumns(
          left: ReportMetric(
            label: 'Collections completed',
            value: '${s.collectionsCompleted}',
            note: 'Visits completed during the selected period.',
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
            title: 'What happened to pickup bookings?',
            subtitle:
                'Current status of bookings created in the selected period.',
            insight: bookingInsight(s),
            child: ReportDistribution(
              center: s.bookings == 0
                  ? '—'
                  : '${((s.bookingsByStatus['completed'] ?? 0) / s.bookings * 100).toStringAsFixed(0)}%',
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
            title: 'Payments and refunds',
            subtitle:
                'Money received by payment date; money refunded by refund date. These may relate to different orders.',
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
            title: 'Collection payments',
            subtitle:
                'Accepted buyback offers and payouts are different stages. Outstanding payouts are a current snapshot.',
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
            title: 'Customers and service quality',
            subtitle:
                'Activity recorded in the selected period. Ratings are shown only when feedback exists.',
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
        ),
      ],
    );
  }
}
