import 'dart:typed_data';
import 'package:pdf/widgets.dart' as pw;
import '../models/marketplace_order.dart';
import '../models/service_flow_data.dart';
import 'pdf_design.dart';

/// Multi-page marketplace receipt with item-level warranty and voucher totals.
Future<Uint8List> buildReceiptPdf(
  MarketplaceOrder order, {
  DateTime? generatedAt,
}) async {
  final payment = order.payment!;
  final refunded = payment.paymentStatus == 'refunded';
  final theme = await EcoPdf.theme([
    order.deliveryAddress,
    payment.transactionRef,
    ...order.items.map((e) => e.productName),
    order.courierName ?? '',
    order.trackingNo ?? '',
  ]);
  final doc = pw.Document(
    title: 'EcoCycle receipt ${receiptRef(payment.paymentId)}',
    author: 'EcoCycle',
  );
  pw.Widget cell(String text, {bool header = false, bool right = false}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: pw.Text(
          text,
          textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
          style: pw.TextStyle(
            fontSize: header ? 8 : 9.5,
            color: header ? EcoPdf.muted : EcoPdf.ink,
            fontWeight: header ? pw.FontWeight.bold : pw.FontWeight.normal,
            lineSpacing: 2,
          ),
        ),
      );
  final subtotal = order.subtotalCents != null
      ? order.subtotalCents! / 100
      : order.items.fold<double>(0, (n, e) => n + e.subtotal);
  doc.addPage(
    EcoPdf.pages(
      theme: theme,
      title: 'Marketplace receipt',
      reference: receiptRef(payment.paymentId),
      footerText:
          'EcoCycle  /  Generated ${pdfMalaysiaTime(generatedAt ?? DateTime.now())}',
      build: (_) => [
        EcoPdf.hero(
          'Amount paid',
          formatRm(payment.amount),
          refunded ? 'REFUNDED' : 'PAID',
          refunded: refunded,
        ),
        EcoPdf.section('Order details'),
        EcoPdf.fields([
          ('Order', orderRef(order.orderId)),
          ('Placed', pdfMalaysiaTime(order.createdAt)),
          if (payment.paidAt != null)
            ('Paid', pdfMalaysiaTime(payment.paidAt!)),
          ('Payment method', paymentMethodLabel(payment.paymentMethod)),
          ('Payment reference', payment.transactionRef),
          ('Delivery address', order.deliveryAddress),
          if (order.courierName != null)
            (
              'Courier / tracking',
              '${order.courierName} ${order.trackingNo ?? ''}'.trim(),
            ),
        ]),
        pw.SizedBox(height: 16),
        EcoPdf.section('Purchased items'),
        pw.Table(
          columnWidths: {
            0: const pw.FlexColumnWidth(),
            1: const pw.FixedColumnWidth(42),
            2: const pw.FixedColumnWidth(92),
          },
          border: const pw.TableBorder(
            horizontalInside: pw.BorderSide(color: EcoPdf.line, width: .5),
          ),
          children: [
            pw.TableRow(
              repeat: true,
              decoration: const pw.BoxDecoration(color: EcoPdf.mint),
              children: [
                cell('ITEM', header: true),
                cell('QTY', header: true, right: true),
                cell('AMOUNT', header: true, right: true),
              ],
            ),
            for (final item in order.items)
              pw.TableRow(
                children: [
                  cell(
                    '${item.productName}\n${item.grade == null ? '' : 'Grade ${item.grade}  /  '}${item.warrantyMonths == 0 ? 'No warranty' : '${item.warrantyMonths} month${item.warrantyMonths == 1 ? '' : 's'} warranty'}',
                  ),
                  cell('${item.quantity}', right: true),
                  cell(formatRm(item.subtotal), right: true),
                ],
              ),
          ],
        ),
        pw.Inseparable(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.SizedBox(height: 15),
              EcoPdf.fields([
                ('Items subtotal', formatRm(subtotal)),
                if (order.discountCents > 0)
                  (
                    'Rewards discount',
                    '- ${formatRm(order.discountCents / 100)}',
                  ),
                ('Amount paid', formatRm(payment.amount)),
              ]),
              if (refunded)
                pw.Inseparable(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.SizedBox(height: 16),
                      EcoPdf.section('Refund details'),
                      EcoPdf.fields([
                        (
                          'Amount refunded',
                          formatRm(
                            order.returnRequest?.refundAmount ?? payment.amount,
                          ),
                        ),
                        if (order.returnRequest?.refundRef case final ref?)
                          ('Refund reference', ref),
                        if (order.returnRequest?.refundedAt case final time?)
                          ('Refunded at', pdfMalaysiaTime(time)),
                      ]),
                      pw.SizedBox(height: 8),
                      pw.Text(
                        'Refund recorded. Track its status in EcoCycle > My orders.',
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: EcoPdf.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              if (!refunded)
                EcoPdf.note(
                  'Warranty & support',
                  'Keep this receipt for your warranty claim. Warranty coverage is shown for each item and starts on delivery. View order updates in EcoCycle > My orders.',
                ),
            ],
          ),
        ),
      ],
    ),
  );
  return doc.save();
}
