import 'dart:typed_data';
import 'package:pdf/widgets.dart' as pw;
import '../models/service_flow_data.dart';
import 'pdf_design.dart';

List<(String, String)> buybackReceiptLines(Map<String, dynamic> r) => [
  ('Receipt', '${r['receipt_number']}'),
  ('Booking', bookingRef('${r['booking_id']}')),
  ('Customer', '${r['customer_name']}'),
  ('Device', savedDeviceTitle(r['device_name'] as String?)),
  ('Accepted final amount', formatRm((r['amount'] as num).toDouble())),
  (
    'Payment method',
    PayoutMethod.fromDb('${r['method']}')?.label ?? '${r['method']}',
  ),
  if (r['account_name'] != null) ('Recipient', '${r['account_name']}'),
  if (r['bank_name'] != null) ('Bank', '${r['bank_name']}'),
  if (r['account_masked'] != null)
    ('Account / DuitNow ID', '${r['account_masked']}'),
  ('Transaction reference', '${r['reference']}'),
  ('Recorded at', formatMalaysiaDayTime(DateTime.parse('${r['paid_at']}'))),
  if (r['transferred_at'] != null)
    (
      'Transferred at',
      formatMalaysiaDayTime(DateTime.parse('${r['transferred_at']}')),
    ),
];

Future<Uint8List> buildBuybackReceiptPdf(Map<String, dynamic> receipt) async {
  final lines = buybackReceiptLines(receipt);
  final theme = await EcoPdf.theme(lines.map((e) => e.$2));
  final document = pw.Document(
    title: 'EcoCycle buyback receipt ${receipt['receipt_number']}',
    author: 'EcoCycle',
  );
  document.addPage(
    EcoPdf.pages(
      theme: theme,
      title: 'Buyback payout receipt',
      reference: '${receipt['receipt_number']}',
      build: (_) => [
        EcoPdf.hero(
          'Accepted final amount',
          formatRm((receipt['amount'] as num).toDouble()),
          receipt['method'] == 'cash' ? 'CASH RECORDED' : 'TRANSFER RECORDED',
        ),
        EcoPdf.section('Collection details'),
        EcoPdf.fields(
          lines
              .where((e) => ['Booking', 'Customer', 'Device'].contains(e.$1))
              .toList(),
        ),
        pw.SizedBox(height: 16),
        EcoPdf.section('Payment details'),
        EcoPdf.fields([
          ...lines.where(
            (e) => [
              'Payment method',
              'Recipient',
              'Bank',
              'Account / DuitNow ID',
              'Transaction reference',
            ].contains(e.$1),
          ),
          (
            'Recorded at',
            pdfMalaysiaTime(DateTime.parse('${receipt['paid_at']}')),
          ),
          if (receipt['transferred_at'] != null)
            (
              'Transferred at',
              pdfMalaysiaTime(DateTime.parse('${receipt['transferred_at']}')),
            ),
        ]),
        if (receipt['method'] == 'cash' ||
            receipt['auto_received_at'] != null ||
            receipt['received_at'] != null)
          EcoPdf.fields([
            (
              receipt['auto_received_at'] != null
                  ? 'Automatic confirmation (72 hours)'
                  : 'Customer confirmation',
              receipt['auto_received_at'] != null
                  ? pdfMalaysiaTime(
                      DateTime.parse(receipt['auto_received_at'] as String),
                    )
                  : receipt['received_at'] == null
                  ? 'Awaiting confirmation when generated'
                  : pdfMalaysiaTime(
                      DateTime.parse(receipt['received_at'] as String),
                    ),
            ),
          ]),
        EcoPdf.note(
          'About this receipt',
          receipt['method'] == 'cash'
              ? 'The collector recorded a cash handover. The customer confirms receipt separately in Activity.'
              : '${receipt['statement']}',
        ),
        pw.Text(
          'View this payment in EcoCycle > Activity. Confirm receipt only after receiving the money.',
          style: const pw.TextStyle(fontSize: 9, color: EcoPdf.muted),
        ),
      ],
    ),
  );
  return document.save();
}
