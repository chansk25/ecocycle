// Actual AppraisalPage with test-only store/analyzer and a synthetic JPEG.
// Run from the repo root:
// flutter test --no-pub tool/qa/appraisal_photo_flow_screenshots_test.dart
// Navigation fixtures only: append --plain-name "navigation fixture"
// Screenshots are written outside the repository, as required by AGENTS.md.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/appraisal_page_test.dart' as page;
import '../../test/appraisal_photo_flow_test.dart' as photo;

Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? 'F:/flutter';
  final fonts = '$flutterRoot/bin/cache/artifacts/material_fonts';
  for (final family in ['Roboto', 'Ahem']) {
    final loader = FontLoader(family);
    for (final face in ['regular', 'medium', 'bold', 'black']) {
      loader.addFont(
        File(
          '$fonts/roboto-$face.ttf',
        ).readAsBytes().then(ByteData.sublistView),
      );
    }
    await loader.load();
  }
  await (FontLoader('MaterialIcons')..addFont(
        File(
          '$fonts/materialicons-regular.otf',
        ).readAsBytes().then(ByteData.sublistView),
      ))
      .load();
  await (FontLoader('packages/flutter_boxicons/Boxicons')..addFont(
        rootBundle.load('packages/flutter_boxicons/fonts/Boxicons.ttf'),
      ))
      .load();
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey key,
  String name, {
  String artifactFolder = 'appraisal-photo-flow-2026-11-06',
}) async {
  // Codec work runs outside the widget-test fake clock. Settle the actual JPEG
  // before capturing, otherwise an Image widget can still have a blank frame.
  final imageWidgets = tester.widgetList<Image>(find.byType(Image)).toList();
  final context = key.currentContext!;
  await tester.runAsync(() async {
    for (final widget in imageWidgets) {
      await precacheImage(widget.image, context);
    }
  });
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.5);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory = Directory(
        '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/$artifactFolder',
      );
      await directory.create(recursive: true);
      await File(
        '${directory.path}/$name.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  for (final dark in [false, true]) {
    testWidgets(
      'navigation fixture: unsaved quote and retained photo dark=$dark',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 960);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const folder = 'appraisal-cloud-check-2026-11-06/navigation';
        final key = GlobalKey();
        final store = photo.PhotoFlowStore();
        final analyzer = photo.TestOnlyPhotoAnalyzer();
        final jpeg = photo.testPhoneJpeg();
        await photo.showPhotoAppraisal(
          tester,
          store: store,
          analyzer: analyzer,
          choosePhoto: () async => jpeg,
          dark: dark,
          captureKey: key,
        );
        await page.selectDevice(tester);
        await page.answerAll(tester);
        await page.tapAfterScroll(tester, find.text('Add photo'));
        await photo.checkPhoto(tester);
        await page.tapSubmit(tester);
        await tester.tap(find.text('Keep my answer and estimate'));
        await tester.pumpAndSettle();
        await photo.rewindQuestionnaire(tester);
        expect(
          find.byKey(const Key('back-to-condition')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('appraisal-step-1')).hitTestable(),
          findsOneWidget,
        );
        expect(
          store.previews.single.answers.screenCondition,
          'minor_scratches',
        );
        photo.expectUnsaved(store);
        await _capture(
          tester,
          key,
          '${dark ? 'dark' : 'light'}-quote-back-navigation',
          artifactFolder: folder,
        );

        // Use both public back paths; neither changes answers or the attachment.
        await tester.tap(
          dark
              ? find.byKey(const Key('appraisal-step-1'))
              : find.byKey(const Key('back-to-condition')),
        );
        await tester.pumpAndSettle();
        expect(find.text('8 of 8 answered'), findsOneWidget);
        await photo.expectDeclaredAnswer(tester, 'Light scratches');
        await tester.scrollUntilVisible(
          find.text('Screen photo check'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('Screen photo check'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
          isTrue,
        );
        expect(find.text('Your answer: Light scratches'), findsOneWidget);
        final image = tester.widgetList<Image>(find.byType(Image)).first;
        expect((image.image as MemoryImage).bytes, orderedEquals(jpeg));
        expect(analyzer.calls, hasLength(1));
        expect(store.previews, hasLength(1));
        expect(find.byKey(const Key('continue-booking')), findsNothing);
        photo.expectUnsaved(store);
        if (dark) {
          await _capture(
            tester,
            key,
            'dark-condition-preserved-photo',
            artifactFolder: folder,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('actual photo result and mismatch modal: dark=$dark', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final captureKey = GlobalKey();
      final store = photo.PhotoFlowStore();
      final jpeg = photo.testPhoneJpeg();
      await photo.showPhotoAppraisal(
        tester,
        store: store,
        analyzer: photo.TestOnlyPhotoAnalyzer(),
        choosePhoto: () async => jpeg,
        dark: dark,
        captureKey: captureKey,
      );
      await page.selectDevice(tester);
      await page.answerAll(tester);
      await page.tapAfterScroll(tester, find.text('Add photo'));
      await photo.checkPhoto(tester);
      await photo.rewindQuestionnaire(tester);
      await tester.scrollUntilVisible(
        find.text('Screen photo check'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('Screen photo check'));
      await tester.pumpAndSettle();
      expect(find.text('Possible visible screen cracks'), findsOneWidget);
      final mode = dark ? 'dark' : 'light';
      await _capture(tester, captureKey, '$mode-photo-result');
      await page.tapSubmit(tester);
      expect(find.text('Check your screen answer'), findsOneWidget);
      await _capture(tester, captureKey, '$mode-mismatch-modal');
      expect(store.previews, isEmpty);
      photo.expectUnsaved(store);
    });
  }
}
