import 'package:flutter/material.dart';
import '../../models/smart_bin_report_data.dart';
import '../../services/report_insights.dart';
import '../../theme/app_theme.dart';
import '../../widgets/report_visuals.dart';
import '../../widgets/report_chart_variants.dart';

class AdminSmartBinReport extends StatelessWidget {
  const AdminSmartBinReport({super.key, required this.summary});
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
        const Text(
          'Smart Bins & disposals',
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'What was recorded, which items were most common, and which bins need attention?',
          style: TextStyle(color: context.colors.muted),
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
            title: 'Disposal outcomes',
            subtitle:
                'Current outcomes of disposals recorded in the selected period. Real and demo records are included.',
            insight: disposalInsight(summary),
            child: ReportDistribution(
              rows: outcomes,
              center: '${dc('total')}',
              caption: 'disposal records',
            ),
          ),
          right: ReportPanel(
            title: 'Disposals by item type',
            subtitle:
                'Most frequently recorded item types. Counts include accepted, rejected, pending and reviewed attempts.',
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
            title: 'Bin inventory · current',
            subtitle:
                'Snapshot now, independent of the report period. Connection and fill status are separate checks.',
            insight:
                '${bc('full')} full and ${bc('almost_full')} nearly full bins are recorded. Review their collection status before assigning another clearance.',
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
            title: 'Real records and demo activity',
            subtitle:
                'Demo records are useful for testing but do not establish real recycling impact.',
            insight:
                '${bc('connected')} ${bc('connected') == 1 ? 'bin is' : 'bins are'} currently connected out of ${bc('total') - bc('archived')} non-archived bins. A displayed fill level can be an older reading.',
            child: ReportSourceSplit(
              rows: [
                ReportBar('Real disposals', dc('real'), context.colors.green),
                ReportBar('Demo disposals', dc('demo'), context.colors.blue),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('QR activity details'),
          subtitle: const Text(
            'A QR authorization is not a confirmed deposit.',
          ),
          children: [
            ReportBars(
              rows: [
                ReportBar(
                  'Created',
                  reportCount(q, 'total'),
                  context.colors.blue,
                ),
                ReportBar('Used', reportCount(q, 'used'), context.colors.green),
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
        const SizedBox(height: 28),
        Divider(color: context.colors.line),
        const SizedBox(height: 20),
        const Text(
          'Rewards & vouchers',
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'Shared wallet activity in the selected period, including eligible demo awards.',
          style: TextStyle(color: context.colors.muted),
        ),
        const SizedBox(height: 16),
        ReportColumns(
          left: ReportPanel(
            title: 'How points moved',
            subtitle:
                'Credits and redemptions recorded in the selected period. These are amounts, not a redemption percentage.',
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
            title: 'Vouchers and wallet balances',
            subtitle:
                'Vouchers issued use issue date; vouchers used use usage date. They can belong to different groups.',
            insight:
                'Current wallet balances are a snapshot. They are not limited to earnings within this report period.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _line('Vouchers issued · period', '${rc('vouchers_issued')}'),
                _line('Vouchers used · period', '${rc('vouchers_used')}'),
                _line('Customer wallets · current', '${rc('wallets')}'),
                _line('Available points · current', '${rc('wallet_balance')}'),
              ],
            ),
          ),
        ),
      ],
    );
  }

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
