// Production marketplace header with isolated demo products; no cloud writes.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import 'package:ecocycle/src/theme/app_icons.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import '../../test/marketplace_page_test.dart' show FakeMarketplaceStore;
import '../../test/listing_photo_preview_test.dart' show photoListing;
import 'typography_screenshots_test.dart' as harness;
import 'design_screenshots_test.dart' as fonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final narrow in [false, true]) {
      testWidgets('Market orders entry ${mode.name} narrow=$narrow', (
        tester,
      ) async {
        await harness.mount(
          tester,
          Scaffold(
            body: MarketplacePage(
              store: FakeMarketplaceStore(listings: [photoListing]),
            ),
            bottomNavigationBar: EcoPrimaryBottomNav(
              selectedIndex: 1,
              onSelected: (_) {},
              items: const [
                EcoNavItem(
                  icon: AppIcons.home,
                  activeIcon: AppIcons.homeSolid,
                  label: 'Home',
                ),
                EcoNavItem(
                  icon: AppIcons.store,
                  activeIcon: AppIcons.storeSolid,
                  label: 'Market',
                ),
                EcoNavItem(
                  icon: AppIcons.calendar,
                  activeIcon: AppIcons.calendarSolid,
                  label: 'Book',
                ),
                EcoNavItem(
                  icon: AppIcons.history,
                  activeIcon: AppIcons.history,
                  label: 'Activity',
                ),
                EcoNavItem(
                  icon: AppIcons.user,
                  activeIcon: AppIcons.userSolid,
                  label: 'Me',
                ),
              ],
            ),
          ),
          mode,
          width: narrow ? 320 : 390,
          height: 844,
          scale: narrow ? 1.3 : 1,
          scaffold: false,
        );
        await tester.runAsync(
          () => precacheImage(
            AssetImage(photoListing.imageAsset),
            tester.element(find.byType(MarketplacePage)),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final boundary =
            harness.boundaryKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final dir = Directory(
            '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/market-orders-entry-2026-11-05',
          );
          await dir.create(recursive: true);
          await File(
            '${dir.path}/${mode.name}${narrow ? '-large-text' : ''}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      });
    }
  }
}
