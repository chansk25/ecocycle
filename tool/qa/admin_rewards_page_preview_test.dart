// Production page with isolated fixtures; previews are stored outside the repo.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/screens/admin/admin_rewards_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import '../../test/support/reward_fixtures.dart';
import '../../test/support/voucher_fixtures.dart';

class _PreviewStore extends MemoryRewardStore {
  @override
  Future<RewardPage<RewardAccount>> accounts({String? after}) async =>
      RewardPage([
        RewardAccount.fromMap({
          ...walletRow(points: 10),
          'display_name': 'Alex Tan',
        }),
        RewardAccount.fromMap({
          ...walletRow(id: 'wallet-b', customer: 'customer-b'),
          'display_name': 'Nur Aina',
        }),
      ], false);
}

void main() {
  testWidgets(
    'review consistent Rewards page in desktop, mobile and large text layouts',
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
                'C:/Users/user/flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
              ).readAsBytes().then(ByteData.sublistView),
            ))
            .load();
      });
      const output =
          'F:/StudioProjects1/EcoCycle_Local_Artifacts/admin-rewards-sections-2026-11-18';
      for (final (name, theme, width, height, scale) in [
        ('rewards-desktop-light', AppTheme.light, 1280.0, 1500.0, 1.0),
        ('rewards-desktop-dark', AppTheme.dark, 1280.0, 1500.0, 1.0),
        ('rewards-mobile-dark', AppTheme.dark, 390.0, 1100.0, 1.0),
        ('rewards-narrow-large-text', AppTheme.light, 320.0, 1300.0, 1.4),
      ]) {
        final store = _PreviewStore()
          ..ruleData = [
            RewardRule.fromMap({...ruleRow(), 'is_active': true}),
            RewardRule.fromMap({
              ...ruleRow(),
              'rule_id': 'rule-2',
              'rule_key': 'charger',
              'item_category': 'phone_charger',
              'base_points': 20,
              'is_active': true,
            }),
          ];
        final key = GlobalKey();
        tester.view.physicalSize = Size(width, height);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              theme: theme,
              debugShowCheckedModeBanner: false,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Scaffold(
                body: AdminRewardsPage(
                  store: store,
                  voucherStore: MemoryAdminOfferStore(store),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        Future<void> capture(String suffix) => tester.runAsync(() async {
          final screenshot = await boundary.toImage(pixelRatio: 1.3);
          final bytes = await screenshot.toByteData(
            format: ui.ImageByteFormat.png,
          );
          await Directory(output).create(recursive: true);
          await File(
            '$output/$name$suffix.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          screenshot.dispose();
        });
        await capture('');
        if (width < 600) {
          await tester.scrollUntilVisible(
            find.text('Terms').hitTestable(),
            250,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await capture('-catalogue');
        }
        // Preserve the existing whole-card history action after restyling.
        await tester.scrollUntilVisible(
          find.text('Alex Tan').hitTestable(),
          -250,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Alex Tan'));
        await tester.pumpAndSettle();
        expect(find.text('Wallet history'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await store.close();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    },
  );
}
