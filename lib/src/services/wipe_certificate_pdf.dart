import 'dart:typed_data';
import 'package:pdf/widgets.dart' as pw;
import '../models/booking_data.dart';
import 'pdf_design.dart';

Future<Uint8List> buildWipeCertificatePdf(BookingAppointment booking) async {
  final wipe = booking.wipeConsent;
  final issued = wipe?.certifiedAt;
  if (wipe == null || !wipe.certificateIssued || issued == null) {
    throw StateError('Certificate has not been issued.');
  }
  String recorded(DateTime? time) =>
      time == null ? 'Not recorded' : pdfMalaysiaTime(time);
  final device = [
    ('Booking', booking.reference),
    ('Booking ID', booking.bookingId),
    if (booking.deviceName case final name?) ('Device', name),
    if (booking.handover?.deviceSerial case final serial?)
      ('Serial / IMEI', serial),
  ];
  final completion = [
    ('Consent recorded', pdfMalaysiaTime(wipe.consentedAt)),
    ('Wipe started', recorded(wipe.wipeStartedAt)),
    ('Wipe completed', recorded(wipe.wipeCompletedAt)),
    ('Certificate issued', pdfMalaysiaTime(issued)),
    ('Issued by', 'EcoCycle administration'),
  ];
  final note = wipe.wipeNote?.trim();
  final theme = await EcoPdf.theme([
    for (final field in [...device, ...completion]) field.$2,
    ?note,
  ]);
  final document = pw.Document(
    title: 'EcoCycle data wipe certificate',
    author: 'EcoCycle',
  );
  document.addPage(
    EcoPdf.pages(
      theme: theme,
      title: 'Data wipe certificate',
      reference: 'WC-${booking.bookingId.toUpperCase()}',
      build: (_) => [
        EcoPdf.hero('Data handling record', 'Wipe completed', 'ISSUED'),
        pw.Text(
          'EcoCycle confirms that the requested factory reset and data erasure were completed after home collection and before refurbishment or resale.',
        ),
        pw.SizedBox(height: 16),
        EcoPdf.section('Device & collection'),
        EcoPdf.fields(device),
        pw.SizedBox(height: 16),
        EcoPdf.section('Completion record'),
        EcoPdf.fields(completion),
        if (note != null && note.isNotEmpty) ...[
          pw.SizedBox(height: 12),
          pw.Text('Wipe note: $note'),
        ],
        EcoPdf.note(
          'Scope of this certificate',
          'This document records EcoCycle administrator confirmation. It does not imply independent forensic verification or external certification.',
        ),
      ],
    ),
  );
  return document.save();
}
