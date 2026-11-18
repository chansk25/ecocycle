// Render the customer shells with local stores and no production writes.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/screens/customer/redeem_rewards_page.dart';
import '../../test/support/voucher_fixtures.dart';
import 'package:ecocycle/src/screens/customer/customer_shell.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/smart_bin_road_distances.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/theme/appearance.dart';
import 'package:ecocycle/src/widgets/eco_brand_mark.dart';
import '../../test/marketplace_page_test.dart' show FakeMarketplaceStore;
import '../../test/support/fake_auth_service.dart';
import '../../test/support/reward_fixtures.dart';
import '../../test/support/road_distance_fixtures.dart';
import '../../test/support/smart_bin_fixtures.dart';
import 'preview_support.dart';
import 'screenshot_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadPreviewFonts);
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('customer subsystem screens in ${mode.name} mode', (t) async {
      final root = GlobalKey();
      final directory = Directory(
        previewDirectory('customer-refresh-2026-11-18/screenshots'),
      );
      final account = ShotAccountStore();
      final rewards = MemoryRewardStore()
        ..userId = 'user-1'
        ..account = RewardAccount.fromMap({
          ...walletRow(points: 137),
          'display_name': 'Alice',
        });
      final disposals = MemoryDisposalStore(DateTime.now())..userId = 'user-1';
      final roads = SmartBinRoadDistances(source: FixtureRoadDistances());
      final appearance = AppearanceController(initialMode: mode);
      addTearDown(rewards.close);
      addTearDown(disposals.close);
      addTearDown(appearance.dispose);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      addTearDown(t.view.reset);
      final auth = FakeAuthService()..profile = FakeAuthService().makeProfile();
      Future<void> capture(String name) async {
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: name);
        final boundary =
            root.currentContext!.findRenderObject() as RenderRepaintBoundary;
        await t.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1.5);
          try {
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await directory.create(recursive: true);
            await File(
              '${directory.path}/${mode.name}-$name.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
      }

      for (final system in [Subsystem.homeCollection, Subsystem.smartBin]) {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(
          RepaintBoundary(
            key: root,
            child: AuthScope(
              service: auth,
              child: AppearanceScope(
                controller: appearance,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: mode == ThemeMode.dark
                      ? AppTheme.dark
                      : AppTheme.light,
                  home: CustomerShell(
                    subsystem: system,
                    accountStore: account,
                    disposalStore: disposals,
                    rewardStore: rewards,
                    marketplaceStore: FakeMarketplaceStore(),
                    notificationStore: ShotNotificationStore([]),
                    roadDistances: roads,
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.runAsync(() async {
          final logo = t.widget<Image>(
            find.descendant(
              of: find.byType(EcoBrandMark).first,
              matching: find.byType(Image),
            ),
          );
          await precacheImage(logo.image, root.currentContext!);
        });
        await t.pump();
        if (system == Subsystem.homeCollection) {
          await capture('collection-home');
          await t.tap(find.text('Me'));
          await capture('profile');
          await t.ensureVisible(find.text('Home address'));
          await capture('home-address');
        } else {
          await capture('smart-bin-home');
          await t.tap(find.byKey(const Key('primary-dispose-nav')));
          await capture('dispose');
          await t.tap(find.text('Rewards').last);
          await capture('rewards');
        }
      }
      await t.pumpWidget(
        RepaintBoundary(
          key: root,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: mode == ThemeMode.dark ? AppTheme.dark : AppTheme.light,
            home: Scaffold(
              body: RedeemRewardsPage(
                rewards: rewards,
                vouchers: MemoryVoucherStore(rewards),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final offer = find.text('RM5 Marketplace voucher');
      await t.tap(offer);
      await capture('selected-voucher');
      await t.pumpWidget(const SizedBox());
      await t.pump();
    });
  }
}
