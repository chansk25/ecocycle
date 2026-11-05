// Production listing dialogs, isolated fixture data. No database writes.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/screens/admin/marketplace_admin_page.dart';
import '../../test/listing_photo_preview_test.dart' as photos;
import 'typography_screenshots_test.dart' as harness;
import 'design_screenshots_test.dart' as fonts;

Future<void> snap(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final boundary =
      harness.boundaryKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(
      '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/login-input-2026-11-05/screenshots',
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
  for (final theme in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('Listing photo UI ${theme.name}', (tester) async {
      final store = photos.PhotoStore()
        ..listings = [photos.photoListing]
        ..draft = const MarketplaceListingDraft(
          product: photos.photoListing,
          conditionAfter: 'Good restored condition',
          repairNote: 'Cleaned and fully inspected',
          refurbishmentCost: 20,
        );
      await harness.mount(
        tester,
        AdminMarketplacePage(store: store),
        theme,
        width: 1200,
        height: 1100,
      );
      await tester.runAsync(
        () => precacheImage(
          AssetImage(photos.photoListing.imageAsset),
          tester.element(find.byType(AdminMarketplacePage)),
        ),
      );
      await tester.tap(find.byTooltip('Edit listing'));
      await snap(tester, '${theme.name}-edit-photo');
      await tester.tap(find.byTooltip('View product photo'));
      await snap(tester, '${theme.name}-enlarged-photo');
      await tester.tap(find.byTooltip('Close dialog'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dialog-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ready to refurbish'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('List'));
      await snap(tester, '${theme.name}-relist-photo');
      await tester.tap(find.byKey(const Key('dialog-cancel')));
      await tester.pumpAndSettle();
      await harness.mount(
        tester,
        AdminMarketplacePage(store: store),
        theme,
        width: 390,
        height: 844,
      );
      await tester.tap(find.byTooltip('Edit listing'));
      await snap(tester, '${theme.name}-mobile-photo');
    });
  }
}
