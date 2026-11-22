import 'dart:typed_data';
import 'dart:math' as math;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../models/admin_data.dart';
import '../models/smart_bin_report_data.dart';
import '../models/service_flow_data.dart' show formatDay, formatRm;
import 'pdf_design.dart';
import 'report_insights.dart';

/// Uses the same dated summaries as the on-screen report; no extra data reads.
Future<Uint8List> buildOperationalReportPdf({
  required ReportSummary collection,
  required SmartBinReportSummary smartBins,
  required DateTime from,
  required DateTime to,
  required DateTime generatedAt,
}) async {
  final s = collection,
      d = smartBins.disposals,
      b = smartBins.bins,
      r = smartBins.rewards;
  final items = smartBins.items.toList()
    ..sort(
      (a, b) => reportCount(
        b.counts,
        'total',
      ).compareTo(reportCount(a.counts, 'total')),
    );
  final blue = PdfColor.fromInt(0xFF2367A2),
      amber = PdfColor.fromInt(0xFFAA7900);
  final theme = await EcoPdf.theme(
    items.map((i) => reportItemLabel(i.itemType)),
  );
  final pdf = pw.Document(
    title: 'EcoCycle operational report',
    author: 'EcoCycle',
  );
  final period = '${formatDay(from)} - ${formatDay(to)} (Malaysia time)';
  String n(Map<String, int> m, String key) => '${reportCount(m, key)}';
  pw.Widget heading(String text) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 13, bottom: 8),
    child: pw.Text(
      text,
      style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
    ),
  );
  pw.Widget note(String text) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 6, bottom: 8),
    child: pw.Text(
      text,
      style: const pw.TextStyle(
        fontSize: 9,
        color: EcoPdf.muted,
        lineSpacing: 3,
      ),
    ),
  );
  pw.Widget insight(String text) => pw.Container(
    width: double.infinity,
    margin: const pw.EdgeInsets.only(top: 8, bottom: 8),
    padding: const pw.EdgeInsets.all(11),
    color: EcoPdf.mint,
    child: pw.Text(
      text,
      style: const pw.TextStyle(fontSize: 10, lineSpacing: 3),
    ),
  );
  pw.Widget figures(List<(String, String)> values) => pw.Row(
    children: [
      for (final pair in values)
        pw.Expanded(
          child: pw.Container(
            padding: const pw.EdgeInsets.all(10),
            margin: const pw.EdgeInsets.only(right: 6),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: EcoPdf.line),
              borderRadius: pw.BorderRadius.circular(7),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  pair.$1,
                  style: const pw.TextStyle(fontSize: 8, color: EcoPdf.muted),
                ),
                pw.SizedBox(height: 5),
                pw.Text(
                  pair.$2,
                  style: pw.TextStyle(
                    fontSize: 17,
                    fontWeight: pw.FontWeight.bold,
                    color: EcoPdf.green,
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
  List<pw.Widget> bars(List<(String, num, PdfColor, String)> values) {
    final maximum = values.fold<double>(
      0,
      (v, r) => math.max(v, r.$2.toDouble()),
    );
    if (maximum <= 0) return [note('No activity recorded in this period.')];
    return [
      for (final row in values)
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 9),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Row(
                children: [
                  pw.Expanded(
                    child: pw.Text(
                      row.$1,
                      style: const pw.TextStyle(fontSize: 9),
                    ),
                  ),
                  pw.SizedBox(width: 10),
                  pw.Text(
                    row.$4,
                    style: pw.TextStyle(
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 4),
              pw.LayoutBuilder(
                builder: (context, c) => pw.Stack(
                  children: [
                    pw.Container(
                      width: c!.maxWidth,
                      height: 7,
                      color: EcoPdf.line,
                    ),
                    pw.Container(
                      width: c.maxWidth * (row.$2 / maximum).clamp(0, 1),
                      height: 7,
                      color: row.$3,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ];
  }

  void page(String title, List<pw.Widget> content) {
    pdf.addPage(
      EcoPdf.pages(
        theme: theme,
        title: title,
        reference: period,
        footerText:
            'Generated ${formatDay(generatedAt)} / Aggregate report / Demo activity is identified',
        build: (_) => content,
      ),
    );
  }

  final statuses = s.bookingsByStatus.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  page('Collection & Marketplace', [
    note(
      'Selected period: $period. Status and inventory snapshots are identified separately.',
    ),
    figures([
      ('Collections completed', '${s.collectionsCompleted}'),
      ('Payments received', formatRm(s.revenue)),
      ('Orders placed', '${s.orders}'),
    ]),
    heading('What happened to pickup bookings?'),
    note('Current status of bookings created in the selected period.'),
    ...bars([
      for (final e in statuses)
        (
          reportStatusLabel(e.key),
          e.value,
          e.key == 'completed' ? EcoPdf.green : blue,
          '${e.value}',
        ),
    ]),
    insight(bookingInsight(s)),
    heading('Payments and refunds'),
    ...bars([
      ('Customer payments', s.revenue, blue, formatRm(s.revenue)),
      (
        'Customer refunds',
        s.refundsAmount,
        EcoPdf.red,
        formatRm(s.refundsAmount),
      ),
    ]),
    insight(paymentInsight(s)),
    note(
      'Payments use payment date; refunds use refund date and may concern older orders. This is not profit.',
    ),
    heading('Collection payments and service'),
    figures([
      ('Payouts paid in period', formatRm(s.payoutsPaidAmount)),
      ('Payouts waiting now', formatRm(s.payoutsPendingAmount)),
      ('Visit exceptions', '${s.visitExceptions}'),
    ]),
    note(
      'Accepted buyback offers: ${formatRm(s.buybackValue)}. ${s.payoutsPendingCount} payouts currently waiting. '
      'New customers: ${s.newCustomers}. Process rating: ${s.avgProcessRating?.toStringAsFixed(1) ?? 'No feedback'}. Collector rating: ${s.avgCollectorRating?.toStringAsFixed(1) ?? 'No feedback'}.',
    ),
  ]);
  final remainder = items
      .skip(8)
      .fold<int>(0, (v, i) => v + reportCount(i.counts, 'total'));
  page('Smart Bin disposal results', [
    figures([
      ('Disposal records', n(d, 'total')),
      ('Real records', n(d, 'real')),
      ('Demo records', n(d, 'demo')),
    ]),
    note(
      'Demo records support testing. They do not establish real recycling impact. No recycled weight or carbon saving is inferred.',
    ),
    heading('Disposal outcomes'),
    ...bars([
      ('Accepted', reportCount(d, 'accepted'), EcoPdf.green, n(d, 'accepted')),
      ('Rejected', reportCount(d, 'rejected'), EcoPdf.red, n(d, 'rejected')),
      ('Pending', reportCount(d, 'pending'), amber, n(d, 'pending')),
      ('Reviewed', reportCount(d, 'reviewed'), blue, n(d, 'reviewed')),
    ]),
    insight(disposalInsight(smartBins)),
    heading('Most frequently recorded item types'),
    note(
      'All recorded outcomes, including demo attempts. Top eight types, with the remainder grouped as Other.',
    ),
    ...bars([
      for (final item in items.take(8))
        (
          reportItemLabel(item.itemType),
          reportCount(item.counts, 'total'),
          blue,
          '${reportCount(item.counts, 'total')}',
        ),
      if (remainder > 0)
        ('Other item types', remainder, EcoPdf.muted, '$remainder'),
    ]),
  ]);
  page('Rewards and current bin status', [
    heading('How points moved during the period'),
    ...bars([
      ('Points earned', reportCount(r, 'earned'), EcoPdf.green, n(r, 'earned')),
      ('Points redeemed', reportCount(r, 'redeemed'), blue, n(r, 'redeemed')),
      (
        'Points reversed',
        reportCount(r, 'reversed'),
        EcoPdf.red,
        n(r, 'reversed'),
      ),
      ('Points returned', reportCount(r, 'refunded'), amber, n(r, 'refunded')),
    ]),
    note(
      'Includes eligible demo awards. ${n(r, 'smart_bin_earned')} points were earned from Smart Bin disposals. Points represent activity in the period, not a redemption percentage.',
    ),
    figures([
      ('Vouchers issued', n(r, 'vouchers_issued')),
      ('Vouchers used', n(r, 'vouchers_used')),
      ('Wallet points now', n(r, 'wallet_balance')),
    ]),
    note(
      'Issued vouchers use issue date; used vouchers use usage date and may be from an earlier period. Current balances cover the full wallet history.',
    ),
    heading('Bin inventory - current snapshot'),
    ...bars([
      ('Normal', reportCount(b, 'normal'), EcoPdf.green, n(b, 'normal')),
      (
        'Nearly full',
        reportCount(b, 'almost_full'),
        amber,
        n(b, 'almost_full'),
      ),
      ('Full', reportCount(b, 'full'), EcoPdf.red, n(b, 'full')),
      (
        'Unavailable',
        reportCount(b, 'unavailable'),
        EcoPdf.muted,
        n(b, 'unavailable'),
      ),
      ('Archived', reportCount(b, 'archived'), EcoPdf.line, n(b, 'archived')),
    ]),
    insight(
      '${n(b, 'full')} full and ${n(b, 'almost_full')} nearly full bins are recorded. Review their clearance status before assigning another collection.',
    ),
    note(
      '${n(b, 'connected')} connected bins out of ${reportCount(b, 'total') - reportCount(b, 'archived')} non-archived bins. Inventory and wallet snapshots are current, independent of the selected report period.',
    ),
  ]);
  return pdf.save();
}
