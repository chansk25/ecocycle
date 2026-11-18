// Real UI widgets with explicitly synthetic review data. Saves outside repo.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/screens/customer/collection_review_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import '../../test/collection_fixes_test.dart' as fixture;
import '../../test/onsite_appraisal_flow_test.dart' as actions;
import 'design_screenshots_test.dart' as fonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  for (final dark in [false, true]) {
    for (final role in ['admin', 'collector', 'customer']) {
      testWidgets('price approval layout $role dark=$dark', (t) async {
        final boundary = GlobalKey();
        t.view.physicalSize = role == 'admin'
            ? const Size(1100, 940)
            : const Size(390, 900);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final store = fixture.ApprovalReviewStore()
          ..status = role == 'collector'
              ? 'revision_required'
              : 'pending_admin';
        await t.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: dark ? AppTheme.dark : AppTheme.light,
              home: CollectionReviewPage(
                bookingId: 'b',
                store: store,
                staffView: role != 'customer',
                canApprovePrice: role == 'admin',
                canRevisePrice: role == 'collector',
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        Future<void> save(String suffix) async {
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          final render =
              boundary.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          await t.runAsync(() async {
            final image = await render.toImage(pixelRatio: 1.5);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            final dir = Directory(
              Platform.environment['ECOCYCLE_QA_SCREENSHOT_DIR'] ??
                  '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/collection-fixes-2026-11-16/screenshots',
            );
            await dir.create(recursive: true);
            await File(
              '${dir.path}/${dark ? 'dark' : 'light'}-$role-$suffix.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        await save('review');
        if (role == 'admin') {
          await actions.inspectionTap(
            t,
            find.text('Return for price revision'),
          );
          await save('decision');
        } else if (role == 'collector') {
          await actions.inspectionTap(
            t,
            find.text('Revise price and resubmit'),
          );
          await save('revision');
        }
      });
    }
  }
}
