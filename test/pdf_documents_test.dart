import 'package:ecocycle/src/models/booking_data.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/services/wipe_certificate_pdf.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/services/receipt_pdf.dart';
import 'package:ecocycle/src/services/buyback_receipt_pdf.dart';
import 'package:ecocycle/src/services/pdf_design.dart';
import 'buyback_accounts_test.dart' show qaReceipt;

MarketplaceOrder sampleOrder({bool refunded = false, int count = 2}) {
  final items = List.generate(
    count,
    (i) => MarketplaceOrderItem(
      productId: 'qa-item-$i',
      productName: i == 0
          ? '[DEMO] Apple iPhone 15 Pro 256GB'
          : '[DEMO] Xiaomi Pad 6 128GB - item ${i + 1}',
      quantity: 1,
      price: i == 0 ? 2499 : 699,
      subtotal: i == 0 ? 2499 : 699,
      grade: i == 0 ? 'A' : 'B',
      warrantyMonths: i == 0 ? 3 : 1,
    ),
  );
  final subtotal = items.fold<double>(0, (sum, i) => sum + i.subtotal);
  return MarketplaceOrder(
    orderId: 'deadbeef-0000-4000-8000-000000000017',
    status: refunded ? 'refunded' : 'processing',
    createdAt: DateTime.utc(2026, 11, 17, 2, 25),
    totalAmount: subtotal - 10,
    subtotalCents: (subtotal * 100).round(),
    discountCents: 1000,
    deliveryAddress:
        'QA SAMPLE - 陈小明, Unit 12-3, Block A, Jalan Universiti, Taman Universiti, 85000 Segamat, Johor, Malaysia',
    items: items,
    payment: MarketplacePayment(
      paymentId: 'cafe1234-0000-4000-8000-000000000017',
      orderId: 'deadbeef-0000-4000-8000-000000000017',
      paymentMethod: 'stripe_checkout',
      amount: subtotal - 10,
      paymentStatus: refunded ? 'refunded' : 'paid',
      paidAt: DateTime.utc(2026, 11, 17, 2, 30),
      transactionRef: 'pi_QA_SAMPLE_20261117_NotARealPayment',
    ),
    returnRequest: refunded
        ? ReturnRequest(
            returnId: 'qa-return',
            orderId: 'deadbeef-0000-4000-8000-000000000017',
            requestType: 'return',
            reasonCode: 'not_as_described',
            details: 'QA sample only',
            status: 'refunded',
            requestedAt: DateTime.utc(2026, 11, 18),
            refundAmount: subtotal - 10,
            refundRef: 're_QA_SAMPLE_NotARealRefund',
            refundedAt: DateTime.utc(2026, 11, 18, 4, 15),
          )
        : null,
  );
}

Future<void> verifyAndSave(String name, List<int> bytes) async {
  expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
  // Fonts must be subset, not copied wholesale into each receipt.
  expect(bytes.length, lessThan(300000));
  final folder = Platform.environment['PDF_QA_DIR'];
  if (folder != null) {
    await Directory(folder).create(recursive: true);
    await File('$folder/$name.pdf').writeAsBytes(bytes);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final legacy in [false, true]) {
    test('issued wipe certificate PDF, legacy=$legacy', () async {
      final booking = BookingAppointment(
        bookingId: '10000000-0000-4000-8000-000000000001',
        itemId: 'item-qa',
        customerId: 'qa',
        deviceName: 'QA sample phone 512GB',
        pickupAddress: 'QA',
        pickupDate: DateTime(2026, 11, 24),
        pickupTime: '09:00-11:00',
        bookingStatus: 'completed',
        createdAt: DateTime.utc(2026, 11, 23),
        handover: const HandoverStatus(deviceSerial: 'QA-SN-1234'),
        wipeConsent: DataWipeConsent(
          consentedAt: DateTime.utc(2026, 11, 23),
          certificateRequested: true,
          wipeStartedAt: legacy ? null : DateTime.utc(2026, 11, 24, 10),
          wipeCompletedAt: legacy ? null : DateTime.utc(2026, 11, 24, 11),
          certifiedAt: DateTime.utc(2026, 11, 24, 12),
          wipeNote: 'Factory reset checked on the demonstration device.',
        ),
      );
      await verifyAndSave(
        legacy ? 'wipe-legacy' : 'wipe-app',
        await buildWipeCertificatePdf(booking),
      );
    });
  }

  test(
    'document timestamps explicitly use Malaysia time across day boundaries',
    () {
      expect(
        pdfMalaysiaTime(DateTime.utc(2026, 11, 16, 18, 30)),
        '17 Nov 2026, 02:30 MYT',
      );
    },
  );
  test(
    'buyback receipt handles Chinese recipient and masked account',
    () async {
      await verifyAndSave(
        'buyback-app',
        await buildBuybackReceiptPdf({
          ...qaReceipt(),
          'customer_name': 'QA SAMPLE - 陈小明',
          'account_name': '陈小明',
        }),
      );
    },
  );
  test('marketplace receipt handles rewards and per-item warranty', () async {
    await verifyAndSave(
      'marketplace-receipt',
      await buildReceiptPdf(
        sampleOrder(),
        generatedAt: DateTime.utc(2026, 11, 17, 3),
      ),
    );
  });
  test('refunded receipt retains payment and refund references', () async {
    await verifyAndSave(
      'marketplace-refunded',
      await buildReceiptPdf(
        sampleOrder(refunded: true),
        generatedAt: DateTime.utc(2026, 11, 18, 5),
      ),
    );
  });
  test(
    'long orders generate multiple pages without layout exceptions',
    () async {
      await verifyAndSave(
        'qa-long-order',
        await buildReceiptPdf(
          sampleOrder(count: 32),
          generatedAt: DateTime.utc(2026, 11, 17, 3),
        ),
      );
    },
  );
}
