// Production widgets with isolated fixtures; no hosted data is read or changed.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/models/reward_voucher_data.dart';
import 'package:ecocycle/src/screens/customer/dispose_page.dart';
import 'package:ecocycle/src/screens/customer/redeem_rewards_page.dart';
import 'package:ecocycle/src/screens/admin/admin_reward_offers_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/disposal_record_card.dart';
import '../../test/support/smart_bin_fixtures.dart';
import '../../test/support/reward_fixtures.dart';
import '../../test/support/voucher_fixtures.dart';

void main() {
  testWidgets(
    'review disposal and voucher layouts in both themes and enlarged text',
    (tester) async {
      await tester.runAsync(() async {
        for (final family in ['Roboto', 'Ahem']) {
          final loader = FontLoader(family);
          for (final face in ['regular', 'medium', 'bold', 'black']) {
            loader.addFont(
              File(
                'C:/Users/user/flutter/bin/cache/artifacts/material_fonts/roboto-$face.ttf',
              ).readAsBytes().then(ByteData.sublistView),
            );
          }
          await loader.load();
        }
        await (FontLoader('MaterialIcons')..addFont(
              File(
                'C:/Users/user/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
              ).readAsBytes().then(ByteData.sublistView),
            ))
            .load();
      });
      const output =
          'F:/StudioProjects1/EcoCycle_Local_Artifacts/disposal-voucher-design-2026-11-18';
      for (final (name, theme, width, scale) in [
        ('light', AppTheme.light, 430.0, 1.0),
        ('dark', AppTheme.dark, 430.0, 1.0),
        ('large-text', AppTheme.light, 320.0, 1.4),
      ]) {
        final now = DateTime(2026, 11, 18, 13, 54);
        final disposal = MemoryDisposalStore(now);
        final rewards = MemoryRewardStore();
        final vouchers = MemoryVoucherStore(rewards)
          ..owned = [RewardVoucher.fromMap(voucherRow())];
        final offers = MemoryAdminOfferStore(rewards);
        SmartBinDisposal record(String item, String status) =>
            SmartBinDisposal.fromMap({
              ...disposalRow(now),
              'item_type': item,
              'disposal_status': status,
              'is_demo': true,
            });
        final rejected = record('wired_earphones', 'rejected');
        disposal.records = [rejected];
        final root = GlobalKey();
        tester.view.physicalSize = Size(width, 1100);
        tester.view.devicePixelRatio = 1;
        Future<void> open(Widget page) async {
          await tester.pumpWidget(
            RepaintBoundary(
              key: root,
              child: MaterialApp(
                theme: theme,
                debugShowCheckedModeBanner: false,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: child!,
                ),
                home: page,
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        Future<void> capture(String page) async {
          expect(tester.takeException(), isNull);
          final boundary =
              root.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final shot = await boundary.toImage(pixelRatio: 1.3);
            final bytes = await shot.toByteData(format: ui.ImageByteFormat.png);
            await Directory(output).create(recursive: true);
            await File(
              '$output/$page-$name.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            shot.dispose();
          });
        }

        await open(
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 24),
                  const Text(
                    'Disposal history',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                  for (final row in [
                    rejected,
                    record('usb_cable', 'accepted'),
                    record('phone_charger', 'pending'),
                  ]) ...[
                    const SizedBox(height: 14),
                    DisposalHistoryCard(
                      record: row,
                      recordedAt: '18/11/2026 13:54',
                      onTap: () {},
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
        await capture('history');
        await open(DisposalDetailPage(store: disposal, disposalId: disposalId));
        expect(find.textContaining('awaiting trusted'), findsNothing);
        await capture('details');
        await tester.ensureVisible(find.text('Reference details'));
        await tester.tap(find.text('Reference details'));
        await tester.pumpAndSettle();
        expect(find.text(disposalId), findsOneWidget);
        await open(
          Scaffold(
            body: RedeemRewardsPage(
              rewards: rewards,
              vouchers: vouchers,
              ownedOnly: true,
            ),
          ),
        );
        await capture('vouchers');
        await open(AdminRewardOffersPage(store: offers));
        await tester.tap(find.widgetWithText(FilledButton, 'Create voucher'));
        await tester.pumpAndSettle();
        await capture('create-voucher');
        expect(
          tester
              .widget<TextFormField>(
                find.byKey(const ValueKey('voucher-field-title')),
              )
              .controller!
              .text,
          isEmpty,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await rewards.close();
        await disposal.close();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    },
  );
}
