// Production widgets, isolated fixtures; generated previews stay outside the repo.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/screens/admin/admin_reward_offers_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import '../../test/support/reward_fixtures.dart';
import '../../test/support/voucher_fixtures.dart';

void main() {
  testWidgets(
    'review voucher cards, editor, menu and confirmation in responsive themes',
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
          'F:/StudioProjects1/EcoCycle_Local_Artifacts/reward-offer-actions-2026-11-18';
      for (final (name, theme, width, height, scale) in [
        ('voucher-light', AppTheme.light, 1280.0, 610.0, 1.0),
        ('voucher-dark', AppTheme.dark, 1280.0, 610.0, 1.0),
        ('voucher-mobile', AppTheme.dark, 390.0, 950.0, 1.0),
        ('voucher-large-text', AppTheme.light, 320.0, 1150.0, 1.4),
      ]) {
        final rewards = MemoryRewardStore();
        final store = MemoryAdminOfferStore(rewards);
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
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: AdminRewardOffersPage(embedded: true, store: store),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Future<void> capture(String suffix) async {
          expect(tester.takeException(), isNull);
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final shot = await boundary.toImage(pixelRatio: 1.3);
            final bytes = await shot.toByteData(format: ui.ImageByteFormat.png);
            await Directory(output).create(recursive: true);
            await File(
              '$output/$name$suffix.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            shot.dispose();
          });
        }

        await capture('');
        await tester.tap(find.byTooltip('Edit voucher'));
        await tester.pumpAndSettle();
        await capture('-edit');
        final state = find.text('Deactivate voucher');
        await tester.scrollUntilVisible(
          state,
          150,
          scrollable: find
              .ancestor(of: state, matching: find.byType(Scrollable))
              .first,
        );
        await tester.pumpAndSettle();
        await capture('-status');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('More voucher actions'));
        await tester.pumpAndSettle();
        await capture('-menu');
        await tester.tap(find.text('Delete voucher'));
        await tester.pumpAndSettle();
        await capture('-delete');
        await tester.tap(find.text('Confirm delete'));
        await tester.pumpAndSettle();
        await capture('-success');
        await tester.pumpWidget(const SizedBox());
        await rewards.close();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    },
  );
}
