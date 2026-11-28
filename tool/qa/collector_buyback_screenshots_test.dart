// Production widgets, synthetic labelled QA scenarios. No real transfers/emails.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/screens/admin/buyback_payouts_page.dart';
import 'package:ecocycle/src/screens/auth/collector_activation_page.dart';
import 'package:ecocycle/src/screens/shared/buyback_payment_page.dart';
import 'package:ecocycle/src/widgets/collector_invitation_panel.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:ecocycle/src/models/buyback_payment.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import '../../test/buyback_accounts_test.dart' as f;
import 'design_screenshots_test.dart' as fonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  for (final dark in [false, true]) {
    for (final step in [
      '01-create-collector',
      '02-invitation-pending',
      '03-activate-collector',
      '04-payout-queue',
      '05-record-transfer',
      '06-customer-receipt',
      '07-confirm-received',
      '08-report-issue',
      '09-admin-resolve',
      '10-receipt-actions',
      '11-confirmed-receipt',
      '12-failed-attempt',
    ]) {
      testWidgets('$step dark=$dark', (t) async {
        final mobile = [
          '03-activate-collector',
          '06-customer-receipt',
          '07-confirm-received',
          '08-report-issue',
          '10-receipt-actions',
          '11-confirmed-receipt',
        ].contains(step);
        t.view.physicalSize = mobile
            ? const Size(390, 900)
            : const Size(1100, 950);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final accounts = f.MemoryCollectorAccounts();
        final payouts = f.MemoryPayoutStore();
        if ([
          '06-customer-receipt',
          '07-confirm-received',
          '08-report-issue',
          '09-admin-resolve',
          '10-receipt-actions',
          '11-confirmed-receipt',
        ].contains(step)) {
          payouts.paid();
        }
        if (step == '11-confirmed-receipt') {
          payouts.data['received_at'] = '2026-11-17T02:40:00Z';
        }
        if (step == '09-admin-resolve') {
          payouts.data.addAll({
            'issue_status': 'open',
            'issue_note':
                'QA scenario: bank account has not received this transfer. Please check the reference.',
          });
        }
        accounts.created = step == '02-invitation-pending';
        final boundary = GlobalKey();
        final page = switch (step) {
          '01-create-collector' || '02-invitation-pending' => Scaffold(
            appBar: AppBar(title: const Text('Collectors')),
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: CollectorInvitationPanel(store: accounts),
            ),
          ),
          '03-activate-collector' => CollectorActivationPage(store: accounts),
          '04-payout-queue' => Scaffold(
            body: BuybackPayoutsPage(store: payouts),
          ),
          '05-record-transfer' => Scaffold(
            body: Builder(
              builder: (c) => Center(
                child: FilledButton(
                  onPressed: () => showEcoDialog<void>(
                    context: c,
                    builder: (_) => RecordBuybackTransferDialog(
                      payment: BuybackPayment(payouts.data),
                      store: payouts,
                      pickProof: () async => f.qaTinyImage(),
                    ),
                  ),
                  child: const Text('Open transfer form'),
                ),
              ),
            ),
          ),
          _ => BuybackPaymentPage(
            bookingId: f.qaBooking,
            admin: ['09-admin-resolve', '12-failed-attempt'].contains(step),
            store: payouts,
          ),
        };
        await t.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: dark ? AppTheme.dark : AppTheme.light,
              home: page,
            ),
          ),
        );
        await t.pumpAndSettle();
        if (step == '01-create-collector') {
          await f.tapVisible(t, find.text('Create collector'));
          await t.enterText(
            find.byType(TextFormField).at(0),
            'QA Segamat Collector',
          );
          await t.enterText(
            find.byType(TextFormField).at(1),
            'collector.demo@example.invalid',
          );
          await t.enterText(find.byType(TextFormField).at(2), '0123456789');
          await t.enterText(find.byType(TextFormField).at(3), 'QA 2026');
          await t.enterText(find.byType(TextFormField).at(4), 'Segamat');
        }
        if (step == '05-record-transfer') {
          await f.tapVisible(t, find.text('Open transfer form'));
          await t.enterText(find.byType(TextField).first, 'QA-TRANSFER-001');
        }
        if (step == '07-confirm-received') {
          await f.tapVisible(t, find.text('Confirm received'));
        }
        if (step == '08-report-issue') {
          await f.tapVisible(t, find.text('I haven’t received the payment'));
          await t.enterText(
            find.byType(TextField),
            'I checked my bank account but have not received this transfer. Please help check.',
          );
        }
        if (step == '09-admin-resolve') {
          await f.tapVisible(t, find.text('Record resolution'));
          await t.enterText(
            find.byType(TextField),
            'QA scenario: checked the transaction with the bank and explained the result to the customer.',
          );
        }
        if (step == '10-receipt-actions') {
          await t.scrollUntilVisible(
            find.text('I haven’t received the payment'),
            260,
            scrollable: find.byType(Scrollable).first,
          );
        }
        if (step == '12-failed-attempt') {
          await f.tapVisible(t, find.text('Record failed attempt'));
          await t.enterText(
            find.byType(TextField),
            'QA scenario: bank transfer failed. No money was sent; retry after checking the bank.',
          );
        }
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await t.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final dir = Directory(
            Platform.environment['ECOCYCLE_QA_SCREENSHOT_DIR'] ??
                '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/collector-buyback-2026-11-17/screenshots',
          );
          await dir.create(recursive: true);
          await File(
            '${dir.path}/${dark ? 'dark' : 'light'}-$step.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      });
    }
  }
}
