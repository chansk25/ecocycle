// Native application widgets, fictional order data, external preview files only.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/marketplace_purchase_points.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../test/marketplace_purchase_wait_demo_test.dart'
    show DemoPurchaseStore;
import 'preview_support.dart';

void main() {
  testWidgets('render purchase-wait demo action and confirmation outside Git', (
    t,
  ) async {
    const root =
        'F:/StudioProjects1/EcoCycle_Local_Artifacts/purchase-wait-demo-2026-11-22';
    await t.runAsync(loadPreviewFonts);
    await t.runAsync(() => Directory(root).create(recursive: true));
    for (final dark in [false, true]) {
      final store = DemoPurchaseStore();
      t.view.physicalSize = Size(dark ? 360 : 580, 850);
      t.view.devicePixelRatio = 1;
      final key = GlobalKey();
      await t.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? AppTheme.dark : AppTheme.light,
            home: Scaffold(
              appBar: AppBar(title: const Text('Order details')),
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Demo purchase',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 16),
                    MarketplacePurchasePointsCard(
                      orderId: 'order-a',
                      store: store,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> capture(String name) => t.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final shot = await boundary.toImage(pixelRatio: 1.5);
        final png = await shot.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '$root/${dark ? 'mobile-dark' : 'light'}-$name.png',
        ).writeAsBytes(png!.buffer.asUint8List());
        shot.dispose();
      });
      await capture('action');
      await t.tap(find.text('Skip 7 days (demo)'));
      await t.pumpAndSettle();
      await capture('confirmation');
      expect(t.takeException(), isNull);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox.shrink());
      await store.close();
    }
    t.view.reset();
  });
}
