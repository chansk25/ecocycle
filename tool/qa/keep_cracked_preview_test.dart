// Screenshots of the customer's choice when the photo check reports scratches
// on a screen declared as cracked. Production AppraisalPage with a test-only
// store and analyzer and a synthetic JPEG; no model runs. Output goes to the
// external artifact folder (see AGENTS.md).
//
//   flutter test tool/qa/keep_cracked_preview_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/appraisal_page_test.dart' as page;
import '../../test/appraisal_photo_flow_test.dart' as photo;
import 'preview_support.dart';

final _out = Directory(previewDirectory('keep-cracked-2026-12-05'));

Future<void> _snap(WidgetTester tester, GlobalKey key, String name) async {
  final images = tester.widgetList<Image>(find.byType(Image)).toList();
  final context = key.currentContext!;
  await tester.runAsync(() async {
    for (final widget in images) {
      await precacheImage(widget.image, context);
    }
  });
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  noteCrampedSpots(boundary, _out.path, name);
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await _out.create(recursive: true);
    await File(
      '${_out.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadPreviewFonts);

  // The longest result title, to see it wrap inside the card.
  testWidgets('crack result title on the result card', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final jpeg = photo.testPhoneJpeg();
    await photo.showPhotoAppraisal(
      tester,
      store: photo.PhotoFlowStore(),
      analyzer: photo.TestOnlyPhotoAnalyzer(),
      choosePhoto: () async => jpeg,
      textScale: 1.15,
      captureKey: key,
    );
    await page.selectDevice(tester);
    await page.answerAll(tester);
    await page.tapAfterScroll(tester, find.text('Add photo'));
    await photo.checkPhoto(tester);
    await tester.scrollUntilVisible(
      find.textContaining('Your answer:'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await _snap(tester, key, 'light-crack-result-title');
  });

  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    for (final answer in ['Cracked', 'Flawless']) {
      testWidgets('$answer against a scratch result, $mode', (tester) async {
        // The project owner's phone: 360dp wide with a larger system font.
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 780);
        addTearDown(tester.view.reset);
        final key = GlobalKey();
        final store = photo.PhotoFlowStore();
        final jpeg = photo.testPhoneJpeg(cracked: false);
        await photo.showPhotoAppraisal(
          tester,
          store: store,
          analyzer: photo.TestOnlyPhotoAnalyzer(prediction: 'scratches'),
          choosePhoto: () async => jpeg,
          dark: dark,
          textScale: 1.15,
          captureKey: key,
        );
        await page.selectDevice(tester);
        await page.answerAll(tester);
        await page.tapAfterScroll(tester, find.text('Add photo'));
        await photo.checkPhoto(tester);
        await photo.rewindQuestionnaire(tester);
        await page.tapAfterScroll(tester, photo.screenChip(answer));
        final tag = '$mode-${answer.toLowerCase()}';

        await tester.scrollUntilVisible(
          find.text('Your answer: $answer'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await _snap(tester, key, '$tag-1-photo-result');

        await page.tapSubmit(tester);
        expect(find.text('Screen grade for this estimate'), findsOneWidget);
        await _snap(tester, key, '$tag-2-choice');

        if (answer != 'Cracked') return;
        await tester.tap(find.text('Keep Cracked'));
        await tester.pumpAndSettle();
        expect(store.previews.single.answers.screenCondition, 'cracked');
        await _snap(tester, key, '$tag-3-estimate');
      });
    }
  }
}
