// Real widgets with synthetic price/model responses. Not AI accuracy evidence.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/screens/collector/onsite_inspection_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import '../../test/onsite_appraisal_flow_test.dart' as fixture;
import '../../test/home_collection_test.dart' as jobs;
import 'design_screenshots_test.dart' as fonts;

final boundary = GlobalKey();
final output = Directory(
  Platform.environment['ECOCYCLE_QA_SCREENSHOT_DIR'] ??
      '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/system-review-2026-11-16/screenshots',
);
Future<void> snap(WidgetTester t, String name) async {
  await t.pumpAndSettle();
  expect(t.takeException(), isNull, reason: name);
  final box =
      boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await t.runAsync(() async {
    final image = await box.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await output.create(recursive: true);
    await File(
      '${output.path}/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> show(WidgetTester t, Finder finder) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await t.pump();
  await Scrollable.ensureVisible(t.element(finder), alignment: .1);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  for (final dark in [false, true]) {
    testWidgets('inspection recommendation and photo layout dark=$dark', (
      t,
    ) async {
      t.view.physicalSize = const Size(390, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final mode = dark ? 'dark' : 'light';
      await t.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? AppTheme.dark : AppTheme.light,
            home: OnsiteInspectionPage(
              job: jobs.jobWithStatus('arrived'),
              store: fixture.PriceInspectionStore(),
              chooseProof: () async => fixture.onsitePhoto,
              photoAnalyzer: fixture.InspectionAnalyzer(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await show(t, find.text('Send offer to customer'));
      await snap(t, '$mode-offer-before-estimate');
      await fixture.fillInspection(t);
      await show(t, find.byKey(const ValueKey('inspection-field-screen')));
      await snap(t, '$mode-inspection-choices');
      await show(t, find.text('Inspection report'));
      await snap(t, '$mode-inspection-summary');
      await fixture.inspectionSelect(t, 'battery', 'Weak');
      await t.pumpAndSettle();
      await fixture.inspectionTap(t, find.text('Add screen photo'));
      await show(t, find.text('Screen condition for pricing'));
      await snap(t, '$mode-estimate-action');
      await fixture.inspectionTap(t, find.text('Estimate buyback price'));
      await fixture.inspectionTap(t, find.text('Price explanation'));
      await show(t, find.text('Rule-based suggested price'));
      await snap(t, '$mode-30-onsite-recommendation');
      await t.enterText(
        find.byKey(const Key('inspection-report')),
        'Battery tested with reduced capacity. Connector needs an additional repair.',
      );
      await t.enterText(find.byKey(const Key('inspection-price')), '700');
      await t.pumpAndSettle();
      await show(t, find.byKey(const Key('inspection-report')));
      await snap(t, '$mode-31-onsite-adjustment');
      await show(t, find.text('On-site photo check'));
      await snap(t, '$mode-32-onsite-photo-mismatch');
      await t.enterText(
        find.byKey(const Key('inspection-photo-resolution')),
        'Protective glass is cracked; the actual display was checked physically.',
      );
      await t.enterText(
        find.byKey(const Key('inspection-adjustment-reason')),
        'Connector repair reduces the proposed offer by RM 50.',
      );
      await show(t, find.text('Send offer to customer'));
      await fixture.inspectionTap(t, find.text('Send offer to customer'));
      await snap(t, '$mode-33-onsite-offer-confirmation');
    });
  }
}
