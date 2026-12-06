import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/admin_data.dart';
import '../models/service_flow_data.dart'
    show formatDay, formatRm, formatRmSigned;
import '../models/smart_bin_report_data.dart';
import 'operational_report_section.dart';
import 'pdf_design.dart';
import 'report_insights.dart';

typedef _Section = OperationalReportSection;
typedef _Figure = (String, String);

class _Row {
  const _Row(this.label, this.value, [this.magnitude]);
  final String label, value;
  // Only comparable quantities in the same section receive a bar.
  final num? magnitude;
}

class _Breakdown {
  const _Breakdown(this.highlights, this.rows, {this.note});
  final List<_Figure> highlights;
  final List<_Row> rows;
  final String? note;
}

_Breakdown _breakdown(
  _Section section,
  ReportSummary? collection,
  SmartBinReportSummary? bins,
) {
  String rating(double? value) =>
      value == null ? 'No feedback' : '${value.toStringAsFixed(1)} / 5';
  List<_Row> counts(Map<String, int> source, Map<String, String> labels) => [
    for (final entry in labels.entries)
      _Row(
        entry.value,
        '${reportCount(source, entry.key)}',
        reportCount(source, entry.key),
      ),
  ];
  switch (section) {
    case _Section.bookings:
      final s = collection!;
      final statuses = s.bookingsByStatus.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      return _Breakdown(
        [
          ('Bookings created in period', '${s.bookings}'),
          ('Pickups completed by completion date', '${s.collectionsCompleted}'),
        ],
        [
          for (final e in statuses)
            _Row(reportStatusLabel(e.key), '${e.value}', e.value),
        ],
        note: bookingInsight(s),
      );
    case _Section.payments:
      final s = collection!;
      return _Breakdown(
        [
          ('Payments received', formatRm(s.revenue)),
          ('Refunds issued', '${s.refundsCount}'),
        ],
        [
          _Row('Customer payments', formatRm(s.revenue), s.revenue),
          _Row('Customer refunds', formatRm(s.refundsAmount), s.refundsAmount),
        ],
        note: paymentInsight(s),
      );
    case _Section.payouts:
      final s = collection!;
      return _Breakdown(
        [
          ('Payouts paid in period', '${s.payoutsPaidCount}'),
          ('Payouts waiting now', '${s.payoutsPendingCount}'),
        ],
        [
          _Row('Offers accepted in period', formatRm(s.buybackValue)),
          _Row('Paid in period', formatRm(s.payoutsPaidAmount)),
          _Row('Outstanding now', formatRm(s.payoutsPendingAmount)),
        ],
      );
    case _Section.resale:
      final r = collection!.resale;
      return _Breakdown(
        [
          ('Devices sold', r == null ? 'Not available' : '${r.devices}'),
          (
            'Gross margin',
            r == null ? 'Not available' : formatRmSigned(r.grossMargin),
          ),
        ],
        [
          if (r != null) ...[
            _Row('Sales', formatRm(r.sales), r.sales),
            _Row('Buyback cost', formatRm(r.buybackCost), r.buybackCost),
            _Row(
              'Refurbishment cost',
              formatRm(r.refurbishmentCost),
              r.refurbishmentCost,
            ),
          ],
        ],
        note: resaleInsight(collection),
      );
    case _Section.service:
      final s = collection!;
      return _Breakdown(
        [
          ('New customers', '${s.newCustomers}'),
          ('Orders placed', '${s.orders}'),
        ],
        [
          _Row('Visit exceptions', '${s.visitExceptions}'),
          _Row('Collection process rating', rating(s.avgProcessRating)),
          _Row('Collector rating', rating(s.avgCollectorRating)),
        ],
      );
    case _Section.outcomes:
      final d = bins!.disposals;
      final accepted = reportCount(d, 'accepted'),
          decided = accepted + reportCount(d, 'rejected');
      return _Breakdown(
        [
          ('Disposal records', '${reportCount(d, 'total')}'),
          (
            'Acceptance among decided records',
            decided == 0 ? 'Not available' : reportPercent(accepted, decided),
          ),
        ],
        counts(d, const {
          'accepted': 'Accepted',
          'rejected': 'Rejected',
          'pending': 'Pending',
          'reviewed': 'Reviewed',
        }),
        note: disposalInsight(bins),
      );
    case _Section.items:
      final items = bins!.items.toList()
        ..sort(
          (a, b) => reportCount(
            b.counts,
            'total',
          ).compareTo(reportCount(a.counts, 'total')),
        );
      final other = items
          .skip(8)
          .fold(0, (n, item) => n + reportCount(item.counts, 'total'));
      return _Breakdown(
        [('Item types recorded', '${items.length}')],
        [
          for (final item in items.take(8))
            _Row(
              reportItemLabel(item.itemType),
              '${reportCount(item.counts, 'total')}',
              reportCount(item.counts, 'total'),
            ),
          if (other > 0) _Row('Other item types', '$other', other),
        ],
        note: items.isEmpty
            ? 'No item types were recorded in this period.'
            : null,
      );
    case _Section.inventory:
      final b = bins!.bins;
      return _Breakdown(
        [
          ('Bins registered', '${reportCount(b, 'total')}'),
          (
            'Connected / non-archived',
            '${reportCount(b, 'connected')} / ${reportCount(b, 'total') - reportCount(b, 'archived')}',
          ),
        ],
        counts(b, const {
          'normal': 'Normal',
          'almost_full': 'Nearly full',
          'full': 'Full',
          'unavailable': 'Unavailable',
          'archived': 'Archived',
        }),
        note:
            'A disconnected bin can still display its last recorded fill level.',
      );
    case _Section.sources:
      final d = bins!.disposals;
      return _Breakdown([
        ('Disposal records', '${reportCount(d, 'total')}'),
      ], counts(d, const {'real': 'Real disposals', 'demo': 'Demo disposals'}));
    case _Section.qr:
      final q = bins!.qrActivity;
      return _Breakdown(
        [
          ('Sessions created', '${reportCount(q, 'total')}'),
          (
            'Real / demo sessions',
            '${reportCount(q, 'real')} / ${reportCount(q, 'demo')}',
          ),
        ],
        counts(q, const {
          'used': 'Used',
          'waiting': 'Waiting',
          'expired': 'Expired',
          'failed': 'Failed',
        }),
      );
    case _Section.points:
      final r = bins!.rewards;
      return _Breakdown(
        [
          ('Points earned', '${reportCount(r, 'earned')}'),
          ('Earned from Smart Bins', '${reportCount(r, 'smart_bin_earned')}'),
        ],
        counts(r, const {
          'earned': 'Points earned',
          'redeemed': 'Points redeemed',
          'reversed': 'Points reversed',
          'refunded': 'Points returned',
        }),
      );
    case _Section.wallets:
      final r = bins!.rewards;
      return _Breakdown(
        [
          ('Vouchers issued in period', '${reportCount(r, 'vouchers_issued')}'),
          ('Vouchers used in period', '${reportCount(r, 'vouchers_used')}'),
        ],
        [
          _Row('Customer wallets · current', '${reportCount(r, 'wallets')}'),
          _Row(
            'Available points · current',
            '${reportCount(r, 'wallet_balance')}',
          ),
        ],
        note: 'A voucher used this period may have been issued earlier.',
      );
  }
}

const _pine = PdfColor.fromInt(0xff173c32);
const _blue = PdfColor.fromInt(0xff295c87);
const _plum = PdfColor.fromInt(0xff704b73);

/// Both exports format the same captured summaries. A single section needs only
/// its own data source, even when the other subsystem is unavailable.
Future<Uint8List> buildOperationalReportPdf({
  OperationalReportSection? section,
  bool includeDemo = false,
  required ReportSummary? collection,
  required SmartBinReportSummary? smartBins,
  required DateTime from,
  required DateTime to,
  required DateTime generatedAt,
}) async {
  final sheets = section != null
      ? [
          [section],
        ]
      : const [
          [_Section.bookings, _Section.payments],
          [_Section.payouts, _Section.resale, _Section.service],
          [_Section.outcomes, _Section.items],
          [_Section.inventory, _Section.sources, _Section.qr],
          [_Section.points, _Section.wallets],
        ];
  final entries = {
    for (final sheet in sheets)
      for (final report in sheet)
        report: _breakdown(report, collection, smartBins),
  };
  final theme = await EcoPdf.theme(
    entries.values.expand((e) => e.rows.map((r) => r.label)),
  );
  final pdf = pw.Document(
    title: section?.title ?? 'EcoCycle operational report',
    author: 'EcoCycle',
  );
  final period = '${formatDay(from)} – ${formatDay(to)}';
  for (final sheet in sheets) {
    final group = sheet.first.group;
    final accent = switch (group) {
      ReportGroup.collection => EcoPdf.green,
      ReportGroup.bins => _blue,
      ReportGroup.rewards => _plum,
    };
    final sheetTitle =
        section?.title ??
        switch (sheet.first) {
          _Section.bookings => 'Pickups and marketplace payments',
          _Section.payouts => 'Buybacks and customer service',
          _Section.outcomes => 'Disposal activity',
          _Section.inventory => 'Bin inventory and QR usage',
          _ => group.title,
        };
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        theme: theme,
        margin: const pw.EdgeInsets.fromLTRB(40, 32, 40, 30),
        header: (_) => pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 18),
          padding: const pw.EdgeInsets.only(bottom: 10),
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: EcoPdf.line)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('EcoCycle', style: _type(18, _pine, bold: true)),
              pw.Text(
                'Operations  /  ${group.title}',
                style: _type(9, accent, bold: true),
              ),
            ],
          ),
        ),
        footer: (c) => pw.Container(
          padding: const pw.EdgeInsets.only(top: 8),
          decoration: const pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: EcoPdf.line)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Generated ${formatDay(generatedAt)}  ·  Malaysia time',
                style: _type(8, EcoPdf.muted),
              ),
              pw.Text(
                '${c.pageNumber} / ${c.pagesCount}',
                style: _type(9, _pine, bold: true),
              ),
            ],
          ),
        ),
        build: (_) => [
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.fromLTRB(16, 12, 16, 14),
            decoration: pw.BoxDecoration(
              color: EcoPdf.mint,
              border: pw.Border(left: pw.BorderSide(color: accent, width: 3)),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      section == null
                          ? 'Operational report'
                          : 'Individual report',
                      style: _type(9, EcoPdf.muted, bold: true),
                    ),
                    pw.Text(period, style: _type(9, _pine, bold: true)),
                  ],
                ),
                pw.SizedBox(height: 6),
                pw.Text(sheetTitle, style: _type(23, _pine, bold: true)),
                if (sheet.contains(_Section.payments) ||
                    sheet.contains(_Section.service))
                  pw.Text(
                    includeDemo
                        ? 'Marketplace scope: Live and Sandbox'
                        : 'Marketplace scope: Verified live transactions only',
                    style: _type(9, EcoPdf.muted),
                  ),
              ],
            ),
          ),
          for (final report in sheet)
            ..._sectionWidgets(
              report,
              entries[report]!,
              accent,
              single: section != null,
              compact: sheet.length > 2,
            ),
        ],
      ),
    );
  }
  return pdf.save();
}

pw.TextStyle _type(double size, PdfColor color, {bool bold = false}) =>
    pw.TextStyle(
      fontSize: size,
      color: color,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );

List<pw.Widget> _sectionWidgets(
  _Section section,
  _Breakdown data,
  PdfColor accent, {
  required bool single,
  required bool compact,
}) {
  final maximum = data.rows.fold<double>(
    0,
    (m, r) => math.max(m, r.magnitude?.toDouble() ?? 0),
  );
  // Keep the title, measurement context and first data row together on page breaks.
  return [
    pw.NewPage(freeSpace: 155),
    pw.SizedBox(
      height: single
          ? 26
          : compact
          ? 10
          : 16,
    ),
    if (!single) pw.Text(section.title, style: _type(17, _pine, bold: true)),
    pw.SizedBox(height: 4),
    pw.Text(section.description, style: _type(single ? 12 : 10, EcoPdf.muted)),
    pw.SizedBox(height: 9),
    pw.Row(
      children: [
        for (final f in data.highlights)
          pw.Expanded(
            child: pw.Container(
              margin: const pw.EdgeInsets.only(right: 5),
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 7,
              ),
              decoration: pw.BoxDecoration(
                color: const PdfColor.fromInt(0xfff5f7f6),
                borderRadius: pw.BorderRadius.circular(4),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(f.$1, style: _type(9, EcoPdf.muted)),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    f.$2,
                    style: _type(single ? 26 : 18, accent, bold: true),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
    pw.SizedBox(height: 5),
    for (final row in data.rows)
      pw.Container(
        padding: pw.EdgeInsets.symmetric(
          horizontal: 7,
          vertical: single
              ? 10
              : compact
              ? 2.5
              : 5,
        ),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: EcoPdf.line, width: .5),
          ),
        ),
        child: pw.Row(
          children: [
            pw.Expanded(
              flex: 4,
              child: pw.Text(row.label, style: _type(single ? 12 : 10, _pine)),
            ),
            if (row.magnitude != null)
              pw.Expanded(
                flex: 2,
                child: pw.LayoutBuilder(
                  builder: (_, c) => pw.Stack(
                    children: [
                      pw.Container(
                        width: c!.maxWidth,
                        height: 4,
                        color: EcoPdf.line,
                      ),
                      if (maximum > 0 && row.magnitude! > 0)
                        pw.Container(
                          width: c.maxWidth * row.magnitude! / maximum,
                          height: 4,
                          color: accent,
                        ),
                    ],
                  ),
                ),
              ),
            pw.SizedBox(width: 12),
            pw.SizedBox(
              width: 100,
              child: pw.Text(
                row.value,
                textAlign: pw.TextAlign.right,
                style: _type(single ? 12 : 10, _pine, bold: true),
              ),
            ),
          ],
        ),
      ),
    if (data.note != null)
      pw.Container(
        width: double.infinity,
        margin: const pw.EdgeInsets.only(top: 7),
        padding: const pw.EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: pw.BoxDecoration(
          border: pw.Border(left: pw.BorderSide(width: 1.5, color: accent)),
        ),
        child: pw.Text(data.note!, style: _type(single ? 11 : 9, EcoPdf.muted)),
      ),
  ];
}
