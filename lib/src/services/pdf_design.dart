import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Print-first document styling shared by receipts. Fonts ship with the app;
/// generating a PDF never depends on a font CDN or a device-installed font.
class EcoPdf {
  static const green = PdfColor.fromInt(0xFF087F5B);
  static const ink = PdfColor.fromInt(0xFF173B30);
  static const muted = PdfColor.fromInt(0xFF587269);
  static const line = PdfColor.fromInt(0xFFD8E6DF);
  static const mint = PdfColor.fromInt(0xFFEDF7F1);
  static const red = PdfColor.fromInt(0xFFAE3947);
  static const fontRoot = 'supabase/functions/_shared/pdf/fonts/';
  static final _bytes = <String, Future<ByteData>>{};

  static Future<pw.ThemeData> theme(Iterable<String> content) async {
    Future<pw.Font> font(String name) async => pw.Font.ttf(
      await _bytes.putIfAbsent(name, () => rootBundle.load('$fontRoot$name')),
    );
    final regular = await font('EcoDocument-Regular.ttf');
    final bold = await font('EcoDocument-Semibold.ttf');
    final cjk = content.any((s) => RegExp(r'[\u2E80-\uFFFF]').hasMatch(s));
    return pw.ThemeData.withFont(
      base: regular,
      bold: bold,
      italic: regular,
      boldItalic: bold,
      fontFallback: cjk ? [await font('EcoDocument-CJK.ttf')] : [],
    ).copyWith(defaultTextStyle: const pw.TextStyle(fontSize: 10, color: ink));
  }

  static pw.MultiPage pages({
    required pw.ThemeData theme,
    required String title,
    required String reference,
    String footerText = 'EcoCycle  /  Keep this document for your records.',
    required List<pw.Widget> Function(pw.Context) build,
  }) => pw.MultiPage(
    theme: theme,
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.fromLTRB(42, 32, 42, 30),
    maxPages: 100,
    header: (context) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Container(height: 4, color: green),
        pw.SizedBox(height: 12),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'EcoCycle',
                    style: pw.TextStyle(
                      fontSize: 25,
                      fontWeight: pw.FontWeight.bold,
                      color: green,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'SMART E-WASTE',
                    style: const pw.TextStyle(
                      fontSize: 8,
                      letterSpacing: 1.1,
                      color: muted,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 16),
            pw.SizedBox(
              width: 225,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'DOCUMENT REFERENCE',
                    style: const pw.TextStyle(
                      fontSize: 7.5,
                      color: muted,
                      letterSpacing: .5,
                    ),
                  ),
                  pw.SizedBox(height: 5),
                  pw.Text(
                    reference,
                    textAlign: pw.TextAlign.right,
                    style: const pw.TextStyle(fontSize: 8.5),
                  ),
                ],
              ),
            ),
          ],
        ),
        pw.SizedBox(height: context.pageNumber == 1 ? 16 : 12),
        pw.Text(
          title,
          style: pw.TextStyle(
            fontSize: context.pageNumber == 1 ? 23 : 14,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 14),
      ],
    ),
    footer: (context) => pw.Container(
      padding: const pw.EdgeInsets.only(top: 10),
      decoration: const pw.BoxDecoration(
        border: pw.Border(top: pw.BorderSide(color: line)),
      ),
      child: pw.Row(
        children: [
          pw.Expanded(
            child: pw.Text(
              footerText,
              style: const pw.TextStyle(fontSize: 8, color: muted),
            ),
          ),
          pw.Text(
            '${context.pageNumber} / ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: muted),
          ),
        ],
      ),
    ),
    build: build,
  );

  static pw.Widget hero(
    String label,
    String value,
    String status, {
    bool refunded = false,
  }) => pw.Container(
    width: double.infinity,
    margin: const pw.EdgeInsets.only(bottom: 16),
    padding: const pw.EdgeInsets.all(16),
    decoration: pw.BoxDecoration(
      color: mint,
      borderRadius: pw.BorderRadius.circular(10),
    ),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                label.toUpperCase(),
                style: const pw.TextStyle(
                  fontSize: 8,
                  letterSpacing: .8,
                  color: muted,
                ),
              ),
              pw.SizedBox(height: 5),
              pw.Text(
                value,
                style: pw.TextStyle(
                  fontSize: 29,
                  fontWeight: pw.FontWeight.bold,
                  color: green,
                ),
              ),
            ],
          ),
        ),
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: pw.BoxDecoration(
            color: PdfColors.white,
            borderRadius: pw.BorderRadius.circular(6),
          ),
          child: pw.Text(
            status,
            style: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: refunded ? red : green,
            ),
          ),
        ),
      ],
    ),
  );

  static pw.Widget section(String title) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 4, bottom: 9),
    child: pw.Text(
      title.toUpperCase(),
      style: pw.TextStyle(
        fontSize: 9,
        letterSpacing: .7,
        fontWeight: pw.FontWeight.bold,
        color: green,
      ),
    ),
  );

  static pw.Widget fields(List<(String, String)> values) => pw.Table(
    columnWidths: {
      0: const pw.FixedColumnWidth(130),
      1: const pw.FlexColumnWidth(),
    },
    children: [
      for (final value in values)
        pw.TableRow(
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.fromLTRB(0, 3, 16, 3),
              child: pw.Text(
                value.$1,
                style: const pw.TextStyle(fontSize: 9, color: muted),
              ),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 3),
              child: pw.Text(
                value.$2,
                style: const pw.TextStyle(fontSize: 10, lineSpacing: 2),
              ),
            ),
          ],
        ),
    ],
  );

  static pw.Widget note(String title, String text) => pw.Inseparable(
    child: pw.Container(
      width: double.infinity,
      margin: const pw.EdgeInsets.only(top: 18, bottom: 14),
      padding: const pw.EdgeInsets.all(14),
      decoration: const pw.BoxDecoration(
        color: mint,
        border: pw.Border(left: pw.BorderSide(color: green, width: 3)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            title,
            style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 5),
          pw.Text(
            text,
            style: const pw.TextStyle(
              fontSize: 9,
              color: muted,
              lineSpacing: 2,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Receipts always identify Malaysia time, regardless of the device timezone.
String pdfMalaysiaTime(DateTime value) {
  final d = value.toUtc().add(const Duration(hours: 8));
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.day} ${months[d.month - 1]} ${d.year}, ${two(d.hour)}:${two(d.minute)} MYT';
}
