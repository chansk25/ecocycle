// Actual app widgets with local fixtures; screenshots stay outside the repo.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/customer/profile_page.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import '../../test/order_photos_profile_test.dart' as fixtures;
import '../../test/marketplace_page_test.dart' show FakeMarketplaceStore;
import '../../test/profile_page_test.dart' show MemoryAccountStore;
import 'typography_screenshots_test.dart' as harness;
import 'design_screenshots_test.dart' as fonts;

Future<void> snap(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final boundary =
      harness.boundaryKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(
      '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/order-profile-2026-11-05/screenshots',
    );
    await dir.create(recursive: true);
    await File(
      '${dir.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('Profile and orders ${mode.name}', (tester) async {
      final store = FakeMarketplaceStore(orders: [fixtures.photoOrder()]);
      Widget profile() => ProfilePage(
        subsystem: Subsystem.homeCollection,
        store: MemoryAccountStore(fixtures.pointsAccount()),
        marketplaceStore: store,
      );
      await harness.mount(tester, profile(), mode, width: 390, height: 844);
      await snap(tester, '${mode.name}-profile');
      await tester.runAsync(
        () => precacheImage(
          const AssetImage('assets/marketplace/tablet_graphite.png'),
          tester.element(find.byType(ProfilePage)),
        ),
      );
      await tester.tap(find.byKey(const Key('profile-orders')));
      await snap(tester, '${mode.name}-orders');
      await tester.tap(find.text('Details & receipt'));
      await snap(tester, '${mode.name}-order-detail');

      await harness.mount(
        tester,
        profile(),
        mode,
        width: 320,
        height: 844,
        scale: 1.3,
      );
      await snap(tester, '${mode.name}-profile-large-text');
      await tester.tap(find.byKey(const Key('profile-orders')));
      await snap(tester, '${mode.name}-orders-large-text');
      await tester.ensureVisible(find.text('Details & receipt'));
      await tester.tap(find.text('Details & receipt'));
      await snap(tester, '${mode.name}-order-detail-large-text');

      await harness.mount(
        tester,
        MarketplacePage(store: store),
        mode,
        width: 390,
        height: 844,
      );
      await tester.tap(find.byTooltip('My orders'));
      await snap(tester, '${mode.name}-market-orders');
    });
  }
}
