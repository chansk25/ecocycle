// Production marketplace header with isolated demo products; no cloud writes.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import 'package:ecocycle/src/theme/app_icons.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import '../../test/marketplace_page_test.dart' show FakeMarketplaceStore;
import '../../test/listing_photo_preview_test.dart' show photoListing;
import 'typography_screenshots_test.dart' as harness;
import 'design_screenshots_test.dart' as fonts;

const phoneListing = MarketplaceProduct(
  productId: 'phone-preview',
  itemId: 'phone-item',
  refurbishmentId: 'phone-refurb',
  productName: '[DEMO] Apple iPhone 15 Pro 256GB',
  price: 2499,
  productStatus: 'available',
  stockQuantity: 1,
  category: 'Smartphone',
  brand: 'Apple',
  grade: 'A',
  capacity: '256GB',
  warrantyMonths: 3,
  batteryHealth: 95,
  diagnostics: 'Inspected demo device',
  imageAsset: 'assets/marketplace/phone_graphite.png',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final (width, scale) in [
      (320.0, 1.0),
      (360.0, 1.0),
      (390.0, 1.0),
      (360.0, 1.2),
      (320.0, 1.3),
    ]) {
      testWidgets('Market orders entry ${mode.name} width=$width scale=$scale', (
        tester,
      ) async {
        await harness.mount(
          tester,
          Scaffold(
            body: MarketplacePage(
              store: FakeMarketplaceStore(
                listings: [phoneListing, photoListing],
              ),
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
          width: width,
          height: 844,
          scale: scale,
          scaffold: false,
        );
        await tester.runAsync(() async {
          await precacheImage(
            AssetImage(photoListing.imageAsset),
            tester.element(find.byType(MarketplacePage)),
          );
          await precacheImage(
            AssetImage(phoneListing.imageAsset),
            tester.element(find.byType(MarketplacePage)),
          );
        });
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // Real-font rendering catches the width/text-scale regression that
        // previously put actions above the title on ordinary Android widths.
        final title = tester.getRect(find.text('Refurbished Market'));
        final cart = tester.getRect(find.byKey(const Key('market-open-cart')));
        expect(cart.center.dy, inInclusiveRange(title.top, title.bottom));
        final description = tester.getRect(
          find.text('Inspected devices ready for a new home'),
        );
        final orders = tester.getRect(find.byKey(const Key('market-orders')));
        expect(
          orders.center.dy,
          inInclusiveRange(description.top, description.bottom),
        );
        final boundary =
            harness.boundaryKey.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1.5);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final dir = Directory(
            '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/market-header-alignment-2026-11-05',
          );
          await dir.create(recursive: true);
          await File(
            '${dir.path}/${mode.name}-${width.toInt()}-${scale.toStringAsFixed(1)}.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      });
    }
  }
}
