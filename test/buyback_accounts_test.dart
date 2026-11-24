import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/buyback_payment.dart';
import 'package:ecocycle/src/services/buyback_payment_store.dart';
import 'package:ecocycle/src/services/collector_account_store.dart';
import 'package:ecocycle/src/services/buyback_receipt_pdf.dart';
import 'package:ecocycle/src/screens/shared/buyback_payment_page.dart';
import 'package:ecocycle/src/widgets/collector_invitation_panel.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:ecocycle/src/theme/app_theme.dart';

const qaBooking = '579c0106-0000-4000-a000-000000000017';
Map<String, dynamic> qaReceipt() => {
  'receipt_number': 'BR-QA202611170001',
  'booking_id': qaBooking,
  'customer_name': 'QA Customer',
  'device_name': 'Apple iPhone 15 256GB',
  'amount': 450.0,
  'method': 'bank_transfer',
  'account_name': 'QA Customer',
  'bank_name': 'Maybank',
  'account_masked': '**** 9012',
  'reference': 'QA-TRANSFER-001',
  'paid_at': '2026-11-17T02:31:00Z',
  'transferred_at': '2026-11-17T02:30:00Z',
  'statement':
      'Payment recorded by EcoCycle. This receipt is not independent bank verification.',
};

class MemoryPayoutStore implements BuybackPaymentStore {
  Map<String, dynamic> data = {
    'booking_id': qaBooking,
    'payout_id': 'qa-payout',
    'customer_name': 'QA Customer',
    'device_name': 'Apple iPhone 15 256GB',
    'collection_status': 'completed',
    'status': 'pending',
    'method': 'bank_transfer',
    'amount': 450.0,
    'account_name': 'QA Customer',
    'bank_name': 'Maybank',
    'account_ref': '123456789012',
    'issue_status': 'none',
    'events': <Map<String, dynamic>>[],
  };
  int uploads = 0, records = 0;
  bool failRecord = false;
  void paid() {
    data = {
      ...data,
      'status': 'paid',
      'receipt': qaReceipt(),
      'proof_path': 'qa/proof.jpg',
    };
  }

  @override
  Future<List<BuybackPayment>> load({String? bookingId}) async => [
    BuybackPayment({...data}),
  ];
  @override
  Future<String> uploadProof(String b, Uint8List bytes) async {
    uploads++;
    return 'qa/proof.jpg';
  }

  @override
  Future<String> proofUrl(String p) async => 'https://example.invalid/qa-proof';
  @override
  Future<void> recordTransfer(
    String b,
    String ref,
    DateTime when,
    String path,
  ) async {
    records++;
    if (failRecord) {
      throw StateError(
        'Connection lost. Check payment status before trying again.',
      );
    }
    paid();
  }

  @override
  Future<void> noteFailure(String b, String note) async {
    data['events'] = [
      {'action': 'transfer_failed', 'note': note, 'at': '2026-11-17T02:00:00Z'},
    ];
  }

  @override
  Future<void> respond(String b, String action, {String? note}) async {
    if (action == 'received') {
      data['received_at'] = '2026-11-17T02:40:00Z';
    } else {
      data.addAll({'issue_status': 'open', 'issue_note': note});
    }
  }

  @override
  Future<void> resolve(String b, String note) async {
    data.addAll({'issue_status': 'resolved', 'resolution_note': note});
  }
}

class MemoryCollectorAccounts implements CollectorAccountStore {
  bool created = false, fail = false;
  Map<String, dynamic>? submitted;
  @override
  Future<List<Map<String, dynamic>>> invitations() async => created
      ? [
          {
            'email': 'collector.demo@example.invalid',
            'display_name': 'QA Segamat Collector',
            'activated_at': null,
            'delivery_status': 'sent',
          },
        ]
      : [];
  @override
  Future<String> invite(
    Map<String, dynamic> details, {
    bool resend = false,
  }) async {
    if (fail) {
      throw StateError('Email already registered. Review Users & Roles.');
    }
    created = true;
    submitted = details;
    return 'Invitation sent. The collector must activate their account.';
  }

  @override
  Future<void> activate(String e, String c, String p) async {}
}

Uint8List qaTinyImage() => base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
);
Future<void> tapVisible(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      f,
      300,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await Scrollable.ensureVisible(t.element(f), alignment: 0.5);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  test(
    'payout PDF includes header and does not include full account number',
    () async {
      final r = qaReceipt();
      final bytes = await buildBuybackReceiptPdf(r);
      expect(ascii.decode(bytes.take(4).toList()), '%PDF');
      expect(
        buybackReceiptLines(r).map((e) => e.$2).join(' '),
        isNot(contains('123456789012')),
      );
    },
  );
  testWidgets(
    'new collector form validates then submits Collector details without password',
    (t) async {
      final store = MemoryCollectorAccounts();
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(
                onPressed: () => showEcoDialog<void>(
                  context: c,
                  builder: (_) => CreateCollectorDialog(store: store),
                ),
                child: const Text('Create'),
              ),
            ),
          ),
        ),
      );
      await tapVisible(t, find.text('Create'));
      await tapVisible(t, find.text('Create & send invitation'));
      expect(store.created, false);
      await t.enterText(find.byType(TextFormField).at(0), 'QA Collector');
      await t.enterText(
        find.byType(TextFormField).at(1),
        'new@example.invalid',
      );
      await t.enterText(find.byType(TextFormField).at(2), '0123456789');
      await tapVisible(t, find.text('Create & send invitation'));
      expect(store.created, true);
      expect(store.submitted!.containsKey('password'), false);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'transfer requires proof and confirmation; retry reuses uploaded evidence',
    (t) async {
      final store = MemoryPayoutStore()..failRecord = true;
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(
                onPressed: () => showEcoDialog<void>(
                  context: c,
                  builder: (_) => RecordBuybackTransferDialog(
                    payment: BuybackPayment(store.data),
                    store: store,
                    pickProof: () async => qaTinyImage(),
                  ),
                ),
                child: const Text('Record'),
              ),
            ),
          ),
        ),
      );
      await tapVisible(t, find.text('Record'));
      await tapVisible(t, find.text('Record payment & issue receipt'));
      expect(store.records, 0);
      await t.enterText(find.byType(TextField).first, 'QA-TRANSFER-001');
      await tapVisible(t, find.text('Upload transfer proof'));
      await tapVisible(t, find.byType(CheckboxListTile));
      await tapVisible(t, find.text('Record payment & issue receipt'));
      expect(store.uploads, 1);
      expect(store.records, 1);
      store.failRecord = false;
      await tapVisible(t, find.text('Record payment & issue receipt'));
      expect(store.uploads, 1);
      expect(store.records, 2);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'customer issue is recorded and no receive action before payment',
    (t) async {
      final store = MemoryPayoutStore();
      await t.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: BuybackPaymentPage(bookingId: qaBooking, store: store),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Confirm received'), findsNothing);
      await tapVisible(t, find.text('Report payment issue'));
      await t.enterText(
        find.byType(TextField),
        'I have not received the transfer yet.',
      );
      await tapVisible(t, find.text('Submit'));
      expect(store.data['issue_status'], 'open');
      expect(t.takeException(), isNull);
    },
  );
}
