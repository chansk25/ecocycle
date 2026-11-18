// Isolated widget fixtures. All presentation screenshots stay outside the repo.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/screens/customer/dispose_page.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_demo_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import '../../test/support/smart_bin_demo_fixtures.dart';
import '../../test/support/smart_bin_fixtures.dart';

void main() {
  testWidgets('preview shared real/demo disposal design', (tester) async {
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
        'F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-demo-design-2026-11-17';
    final key = GlobalKey();
    final demoStore = MemorySmartBinDemoStore();
    final realStore = MemoryDisposalStore(DateTime.now().toUtc());
    for (final scene in [
      'real-reference',
      'demo-qr-light',
      'demo-narrow-dark',
      'demo-admin',
    ]) {
      await tester.pumpWidget(const SizedBox());
      final narrow = scene == 'demo-narrow-dark', admin = scene == 'demo-admin';
      tester.view.physicalSize = Size(
        admin
            ? 1280
            : narrow
            ? 320
            : 430,
        1100,
      );
      tester.view.devicePixelRatio = 1;
      demoStore.response = demoResponse(
        admin: admin,
        phase: narrow
            ? 3
            : admin
            ? 4
            : 1,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: narrow ? AppTheme.dark : AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(narrow ? 1.2 : 1)),
            child: child!,
          ),
          home: RepaintBoundary(
            key: key,
            child: scene == 'real-reference'
                ? Scaffold(body: DisposePage(store: realStore))
                : SmartBinDemoPage(store: demoStore),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (scene == 'real-reference') {
        await tester.scrollUntilVisible(
          find.text('Generate QR'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Generate QR'));
        await tester.pumpAndSettle();
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .jumpTo(0);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final picture = await boundary.toImage(pixelRatio: 1.5);
        final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
        await Directory(output).create(recursive: true);
        await File(
          '$output/$scene.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        picture.dispose();
      });
    }
    await tester.pumpWidget(const SizedBox());
    await demoStore.close();
    await realStore.close();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
