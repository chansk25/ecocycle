import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/marketplace_order.dart';
import '../models/service_flow_data.dart';

/// The payment receipt (Project 1 Figure 4.24) as a one-page A4 PDF.
/// Uses the built-in Helvetica font, so text stays within Latin-1.
Future<Uint8List> buildReceiptPdf(
  MarketplaceOrder order, {
  DateTime? generatedAt,
}) {
  final payment = order.payment!;
  final refunded = payment.paymentStatus == 'refunded';
  const green = PdfColor.fromInt(0xFF079A6A);
  const muted = PdfColor.fromInt(0xFF627780);
  final document = pw.Document(
    title: 'EcoCycle receipt ${receiptRef(payment.paymentId)}',
    author: 'EcoCycle',
  );

  pw.Widget row(String label, String value, {bool bold = false}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 4),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          child: pw.Text(label, style: const pw.TextStyle(color: muted)),
        ),
        pw.SizedBox(width: 16),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          ),
        ),
      ],
    ),
  );

  final warranty = order.items.fold<int>(
    0,
    (longest, item) =>
        item.warrantyMonths > longest ? item.warrantyMonths : longest,
  );

  document.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(40),
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            children: [
              pw.Expanded(
                child: pw.Text(
                  'EcoCycle',
                  style: pw.TextStyle(
                    color: green,
                    fontSize: 26,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(
                    color: refunded ? PdfColors.red : green,
                  ),
                  borderRadius: pw.BorderRadius.circular(10),
                ),
                child: pw.Text(
                  refunded ? 'REFUNDED' : 'PAID',
                  style: pw.TextStyle(
                    color: refunded ? PdfColors.red : green,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            'Refurbished device marketplace',
            style: const pw.TextStyle(color: muted),
          ),
          pw.SizedBox(height: 24),
          pw.Text(
            'Payment receipt ${receiptRef(payment.paymentId)}',
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 12),
          row('Order', orderRef(order.orderId)),
          row('Placed', formatDayTime(order.createdAt)),
          if (payment.paidAt != null)
            row('Paid', formatDayTime(payment.paidAt!)),
          row('Method', paymentMethodLabel(payment.paymentMethod)),
          row('Payment reference', payment.transactionRef),
          row('Deliver to', order.deliveryAddress),
          pw.SizedBox(height: 16),
          pw.Divider(color: muted),
          for (final item in order.items)
            row(
              '${item.productName} x ${item.quantity}'
              '${item.grade == null ? '' : '  (Grade ${item.grade})'}',
              formatRm(item.subtotal),
            ),
          pw.Divider(color: muted),
          row('Amount paid', formatRm(payment.amount), bold: true),
          row(
            'Warranty',
            warranty == 0 ? 'Not included' : '$warranty months from delivery',
          ),
          if (order.courierName != null)
            row('Courier', '${order.courierName} ${order.trackingNo ?? ''}'),
          if (refunded && order.returnRequest?.refundRef != null)
            row(
              'Refund',
              '${formatRm(order.returnRequest!.refundAmount ?? payment.amount)}'
                  ' - ${order.returnRequest!.refundRef}',
            ),
          pw.Spacer(),
          pw.Text(
            'Generated ${formatDayTime(generatedAt ?? DateTime.now())}. '
            'Keep this receipt for your warranty claim.',
            style: const pw.TextStyle(color: muted, fontSize: 9),
          ),
        ],
      ),
    ),
  );
  return document.save();
}
