import 'package:flutter/material.dart';
import '../../models/smart_bin_report_data.dart';
import '../../services/report_insights.dart';
import '../../services/operational_report_section.dart';
import '../../theme/app_theme.dart';
import '../../widgets/report_visuals.dart';
import '../../widgets/report_chart_variants.dart';

class AdminSmartBinReport extends StatelessWidget {
  const AdminSmartBinReport({
    super.key,
    required this.summary,
    required this.download,
  });
  final Widget Function(OperationalReportSection) download;
  final SmartBinReportSummary summary;
  @override
  Widget build(BuildContext context) {
    final b = summary.bins,
        d = summary.disposals,
        r = summary.rewards,
        q = summary.qrActivity;
    int dc(String key) => reportCount(d, key);
    int bc(String key) => reportCount(b, key);
    int rc(String key) => reportCount(r, key);
    final outcomes = [
      ReportBar('Accepted', dc('accepted'), context.colors.green),
      ReportBar('Rejected', dc('rejected'), context.colors.red),
      ReportBar('Pending', dc('pending'), context.colors.amber),
      ReportBar('Reviewed', dc('reviewed'), context.colors.blue),
    ];
    final decided = dc('accepted') + dc('rejected');
    final items = summary.items.toList()
      ..sort(
        (a, b) => reportCount(
          b.counts,
          'total',
        ).compareTo(reportCount(a.counts, 'total')),
      );
    final top = items.take(8).toList();
    final other = items
        .skip(8)
        .fold<int>(0, (n, i) => n + reportCount(i.counts, 'total'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ReportGroupHeading(
          ReportGroup.bins,
          'Disposal outcomes, bin readiness and QR usage.',
        ),
        const SizedBox(height: 16),
        ReportColumns(
          left: ReportMetric(
            label: 'Disposal records',
            value: '${dc('total')}',
            note:
                '${dc('real')} real / ${dc('demo')} demo records in this period.',
          ),
          right: ReportMetric(
            label: 'Acceptance among decided records',
            value: decided == 0
                ? 'Not available'
                : '${(dc('accepted') / decided * 100).toStringAsFixed(0)}%',
            note: 'Accepted / (accepted + rejected). Includes demo records.',
            color: context.colors.blue,
          ),
        ),
        const SizedBox(height: 16),
        ReportColumns(
          left: ReportPanel(
            section: OperationalReportSection.outcomes,
            download: download,
            insight: disposalInsight(summary),
            child: ReportDistribution(
              rows: outcomes,
              center: '${dc('total')}',
              caption: 'disposal records',
            ),
          ),
          right: ReportPanel(
            section: OperationalReportSection.items,
            download: download,
            insight: items.isEmpty
                ? 'No item types were recorded in this period.'
                : '${reportItemLabel(items.first.itemType)} was the most frequently recorded item type, with ${reportCount(items.first.counts, 'total')} records.',
            child: ReportBars(
              rows: [
                for (final item in top)
                  ReportBar(
                    reportItemLabel(item.itemType),
                    reportCount(item.counts, 'total'),
                    context.colors.blue,
                  ),
                if (other > 0)
                  ReportBar('Other item types', other, context.colors.muted),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        ReportColumns(
          left: ReportPanel(
            section: OperationalReportSection.inventory,
            download: download,
            insight:
                '${bc('full')} full and ${bc('almost_full')} nearly full bins are recorded. ${bc('connected')} of ${bc('total') - bc('archived')} non-archived bins are connected.',
            child: ReportFactTiles(
              facts: [
                ReportFact(
                  'Normal',
                  '${bc('normal')}',
                  Icons.check_circle_outline,
                  context.colors.green,
                ),
                ReportFact(
                  'Nearly full',
                  '${bc('almost_full')}',
                  Icons.warning_amber_rounded,
                  context.colors.amber,
                ),
                ReportFact(
                  'Full',
                  '${bc('full')}',
                  Icons.delete_outline,
                  context.colors.red,
                ),
                ReportFact(
                  'Unavailable',
                  '${bc('unavailable')}',
                  Icons.block_outlined,
                  context.colors.muted,
                ),
                ReportFact(
                  'Archived',
                  '${bc('archived')}',
                  Icons.inventory_2_outlined,
                  context.colors.blue,
                ),
              ],
            ),
          ),
          right: ReportPanel(
            section: OperationalReportSection.sources,
            download: download,
            child: ReportSourceSplit(
              rows: [
                ReportBar('Real disposals', dc('real'), context.colors.green),
                ReportBar('Demo disposals', dc('demo'), context.colors.blue),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        ReportPanel(
          section: OperationalReportSection.qr,
          download: download,
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            childrenPadding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            collapsedShape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            backgroundColor: context.colors.field,
            collapsedBackgroundColor: context.colors.field,
            title: const Text('Session breakdown'),
            subtitle: Text(
              "${reportCount(q, 'total')} created · ${reportCount(q, 'real')} real / ${reportCount(q, 'demo')} demo",
            ),
            children: [
              ReportBars(
                rows: [
                  ReportBar(
                    'Used',
                    reportCount(q, 'used'),
                    context.colors.green,
                  ),
                  ReportBar(
                    'Waiting',
                    reportCount(q, 'waiting'),
                    context.colors.amber,
                  ),
                  ReportBar(
                    'Expired',
                    reportCount(q, 'expired'),
                    context.colors.muted,
                  ),
                  ReportBar(
                    'Failed',
                    reportCount(q, 'failed'),
                    context.colors.red,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 28),
        Divider(color: context.colors.line),
        const SizedBox(height: 20),
        const ReportGroupHeading(
          ReportGroup.rewards,
          'Points activity, voucher usage and current wallet balances.',
        ),
        const SizedBox(height: 16),
        ReportColumns(
          left: ReportPanel(
            section: OperationalReportSection.points,
            download: download,
            insight:
                '${rc('smart_bin_earned')} points were earned from Smart Bin disposals. Other sources include Marketplace purchase points when credited.',
            child: ReportColumnChart(
              rows: [
                ReportBar('Points earned', rc('earned'), context.colors.green),
                ReportBar(
                  'Points redeemed',
                  rc('redeemed'),
                  context.colors.blue,
                ),
                ReportBar(
                  'Points reversed',
                  rc('reversed'),
                  context.colors.red,
                ),
                ReportBar(
                  'Points returned',
                  rc('refunded'),
                  context.colors.amber,
                ),
              ],
            ),
          ),
          right: ReportPanel(
            section: OperationalReportSection.wallets,
            download: download,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _groupLabel(context, 'Selected period'),
                _line('Vouchers issued', '${rc('vouchers_issued')}'),
                _line('Vouchers used', '${rc('vouchers_used')}'),
                Divider(color: context.colors.line),
                _groupLabel(context, 'Current snapshot'),
                _line('Customer wallets', '${rc('wallets')}'),
                _line('Available points', '${rc('wallet_balance')}'),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _groupLabel(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 4),
    child: Text(
      label,
      style: TextStyle(
        color: context.colors.green,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _line(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        const SizedBox(width: 12),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
      ],
    ),
  );
}
