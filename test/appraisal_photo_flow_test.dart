import 'package:ecocycle/src/widgets/motion.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/models/screen_photo_check.dart';
import 'package:ecocycle/src/screens/customer/appraisal_page.dart';
import 'package:ecocycle/src/services/appraisal_store.dart'
    show AppraisalException;
import 'package:ecocycle/src/services/screen_photo_analyzer.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'appraisal_page_test.dart' as page;

/// Synthetic but decodable JPEGs; these are never evidence of model accuracy.
Uint8List testPhoneJpeg({bool cracked = true}) {
  final image = img.Image(width: 192, height: 256);
  img.fill(image, color: img.ColorRgb8(220, 230, 224));
  img.fillRect(
    image,
    x1: 41,
    y1: 12,
    x2: 151,
    y2: 243,
    radius: 12,
    color: img.ColorRgb8(25, 39, 34),
  );
  img.fillRect(
    image,
    x1: 47,
    y1: 20,
    x2: 145,
    y2: 235,
    radius: 8,
    color: img.ColorRgb8(175, cracked ? 201 : 225, 220),
  );
  img.drawLine(
    image,
    x1: 80,
    y1: 27,
    x2: 112,
    y2: 27,
    thickness: 3,
    color: img.ColorRgb8(25, 39, 34),
  );
  if (cracked) {
    for (final (x1, y1, x2, y2) in [
      (138, 55, 96, 105),
      (96, 105, 113, 145),
      (113, 145, 74, 197),
      (96, 105, 53, 82),
      (113, 145, 140, 171),
    ]) {
      img.drawLine(
        image,
        x1: x1,
        y1: y1,
        x2: x2,
        y2: y2,
        thickness: 2,
        color: img.ColorRgb8(42, 55, 52),
      );
    }
  }
  return Uint8List.fromList(img.encodeJpg(image, quality: 85));
}

ScreenPhotoResult testPhotoResult(
  Uint8List jpeg, {
  String prediction = 'cracked',
}) => ScreenPhotoResult(
  prediction: prediction,
  modelVersion: 'test-fixture-only-v1',
  imageSha256: sha256.convert(jpeg).toString(),
  confidence: prediction == 'inconclusive' ? null : .91,
  reason: switch (prediction) {
    'cracked' =>
      'Test-only fake result: possible cracks in this synthetic JPEG. '
          'No native ML was run.',
    'no_obvious_crack' =>
      'Test-only fake result: no obvious cracks in the replacement JPEG. '
          'No native ML was run.',
    _ =>
      'Test-only fake result: glare or framing prevents a reliable check. '
          'No native ML was run.',
  },
);

class TestPhotoCall {
  TestPhotoCall(this.jpeg, this.category);
  final Uint8List jpeg;
  final String category;
  final completion = Completer<ScreenPhotoResult>();
}

/// Only for widget tests and QA screenshots. Does not instantiate native ML.
class TestOnlyPhotoAnalyzer implements ScreenPhotoAnalyzer {
  TestOnlyPhotoAnalyzer({this.prediction = 'cracked', this.deferred = false});
  final String prediction;
  final bool deferred;
  final calls = <TestPhotoCall>[];

  @override
  Future<ScreenPhotoResult> analyze(
    Uint8List jpeg, {
    required String category,
  }) {
    final call = TestPhotoCall(Uint8List.fromList(jpeg), category);
    calls.add(call);
    if (!deferred) {
      call.completion.complete(testPhotoResult(jpeg, prediction: prediction));
    }
    return call.completion.future;
  }
}

class PhotoFlowStore extends page.FakeAppraisalStore {
  final previews = <AppraisalSubmission>[];
  int saves = 0;

  @override
  Future<AppraisalRecord> preview(AppraisalSubmission submission) {
    previews.add(submission);
    return super.preview(submission);
  }

  @override
  Future<AppraisalRecord> submit(AppraisalSubmission submission) {
    saves++;
    return super.submit(submission);
  }
}

class _DeferredPreviewStore extends PhotoFlowStore {
  final completion = Completer<AppraisalRecord>();

  @override
  Future<AppraisalRecord> preview(AppraisalSubmission submission) {
    previews.add(submission);
    return completion.future;
  }
}

class _DeferredSaveStore extends PhotoFlowStore {
  final completion = Completer<void>();
  int attempts = 0;

  @override
  Future<AppraisalRecord> submit(AppraisalSubmission submission) async {
    attempts++;
    await completion.future;
    return super.submit(submission);
  }
}

AppraisalRecord _navigationQuote({
  double amount = 449,
  String id = '',
  String? itemId,
}) => AppraisalRecord(
  appraisalId: id,
  itemId: itemId,
  deviceName: page.FakeAppraisalStore.device.displayName,
  status: 'estimated',
  estimatedPrice: amount,
  finalPrice: null,
  referencePrice: 1050,
  grade: 'C',
  factor: .43,
  ruleVersion: 1,
  appraisedAt: DateTime(2026, 11, 6),
  adminNote: null,
  conditionAnswers: const {'screen_condition': 'cracked'},
);

Future<void> showPhotoAppraisal(
  WidgetTester tester, {
  required PhotoFlowStore store,
  required TestOnlyPhotoAnalyzer analyzer,
  required Future<Uint8List?> Function() choosePhoto,
  ValueChanged<AppraisalRecord>? onContinue,
  bool dark = false,
  double textScale = 1,
  GlobalKey? captureKey,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark : AppTheme.light,
      builder: (context, child) {
        final content = MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        );
        return captureKey == null
            ? content
            : RepaintBoundary(key: captureKey, child: content);
      },
      home: Scaffold(
        appBar: captureKey == null
            ? null
            : AppBar(
                title: const Text(
                  'QA fixture · fake analysis / no ML',
                  style: TextStyle(fontSize: 14),
                ),
              ),
        body: AppraisalPage(
          store: store,
          photoAnalyzer: analyzer,
          choosePhoto: choosePhoto,
          onContinue: onContinue ?? (_) {},
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> preparePhotoQuestionnaire(
  WidgetTester tester, {
  required PhotoFlowStore store,
  required TestOnlyPhotoAnalyzer analyzer,
  required Future<Uint8List?> Function() choosePhoto,
  ValueChanged<AppraisalRecord>? onContinue,
}) async {
  await showPhotoAppraisal(
    tester,
    store: store,
    analyzer: analyzer,
    choosePhoto: choosePhoto,
    onContinue: onContinue,
  );
  await page.selectDevice(tester);
  await page.answerAll(tester);
  await page.tapAfterScroll(tester, find.text('Add photo'));
}

Future<void> confirmFrontPhoto(WidgetTester tester) =>
    page.tapAfterScroll(tester, find.byType(CheckboxListTile));

/// Finite pumps are intentional: pumpAndSettle cannot finish during a pending
/// analysis because the progress indicator continuously schedules frames.
Future<void> tapDuringAnalysis(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    200,
    scrollable: find.byType(Scrollable).first,
    maxScrolls: 60,
  );
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(target);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> startPhotoCheck(WidgetTester tester) =>
    tapDuringAnalysis(tester, find.byKey(const Key('check-screen-photo')));

Future<void> checkPhoto(WidgetTester tester) async {
  await confirmFrontPhoto(tester);
  await startPhotoCheck(tester);
  await tester.pumpAndSettle();
}

Future<void> rewindQuestionnaire(WidgetTester tester) async {
  await tester.drag(find.byType(ListView).first, const Offset(0, 8000));
  await tester.pump(const Duration(milliseconds: 500));
}

Finder screenChip(String label) => find.descendant(
  of: find.byKey(const Key('question-screen')),
  matching: find.widgetWithText(ChoiceChip, label),
);

Future<void> expectDeclaredAnswer(WidgetTester tester, String label) async {
  await rewindQuestionnaire(tester);
  await tester.scrollUntilVisible(
    screenChip(label),
    180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  expect(tester.widget<ChoiceChip>(screenChip(label)).selected, isTrue);
}

void expectUnsaved(PhotoFlowStore store) {
  expect(store.saves, 0);
  expect(store.submitted, isNull);
  expect(store.history, isEmpty);
}

void main() {
  late Uint8List original;
  late Uint8List replacement;
  setUpAll(() {
    original = testPhoneJpeg();
    replacement = testPhoneJpeg(cracked: false);
    expect(img.decodeJpg(original)?.width, 192);
    expect(img.decodeJpg(replacement)?.height, 256);
    expect(original, isNot(orderedEquals(replacement)));
  });

  test(
    'large photo preparation blends resized detail and bounds dimensions',
    () {
      // A near-2x reduction of alternating columns exposes nearest-neighbour
      // aliasing: the centre would be almost black instead of blended grey.
      final source = img.Image(width: 2561, height: 256);
      for (final pixel in source) {
        final shade = pixel.x.isEven ? 0 : 255;
        pixel.setRgb(shade, shade, shade);
      }
      final jpeg = prepareAppraisalScreenPhoto(
        Uint8List.fromList(img.encodePng(source)),
      );
      final prepared = img.decodeJpg(jpeg)!;
      expect(prepared.width, 1280);
      expect(prepared.height, lessThanOrEqualTo(1280));
      expect(
        prepared.getPixel(prepared.width ~/ 2, prepared.height ~/ 2).r,
        inInclusiveRange(100, 155),
      );
    },
  );

  testWidgets(
    'scratch estimate records the declared and confirmed grades separately',
    (tester) async {
      final store = PhotoFlowStore();
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: TestOnlyPhotoAnalyzer(prediction: 'scratches'),
        choosePhoto: () async => original,
      );
      await checkPhoto(tester);
      await rewindQuestionnaire(tester);
      await page.tapAfterScroll(tester, screenChip('Cracked'));
      await page.tapSubmit(tester);
      expect(find.text('Screen grade for this estimate'), findsOneWidget);
      await tester.tap(find.text('Use Heavy scratches'));
      await tester.pumpAndSettle();
      final quote = store.previews.single;
      expect(quote.answers.screenCondition, 'heavy_scratches');
      expect(quote.imageCheck?.declaredScreenCondition, 'cracked');
      expect(quote.imageCheck?.confirmedScreenCondition, 'heavy_scratches');
      expect(quote.imageCheck?.userDecision, 'changed_answer');
    },
  );

  testWidgets('a declared crack can stand against a scratch result', (
    tester,
  ) async {
    final store = PhotoFlowStore();
    await preparePhotoQuestionnaire(
      tester,
      store: store,
      analyzer: TestOnlyPhotoAnalyzer(prediction: 'scratches'),
      choosePhoto: () async => original,
    );
    await checkPhoto(tester);
    await rewindQuestionnaire(tester);
    await page.tapAfterScroll(tester, screenChip('Cracked'));
    await tester.scrollUntilVisible(
      find.textContaining('You choose the grade when you continue'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Grade used for pricing'), findsNothing);
    await page.tapSubmit(tester);
    await tester.tap(find.text('Keep Cracked'));
    await tester.pumpAndSettle();
    final quote = store.previews.single;
    expect(quote.answers.screenCondition, 'cracked');
    expect(quote.imageCheck?.declaredScreenCondition, 'cracked');
    expect(quote.imageCheck?.confirmedScreenCondition, 'cracked');
    expect(quote.imageCheck?.userDecision, 'kept_answer');
    expect(
      quote.imageCheck?.toJson()['consistency_status'],
      'possible_mismatch',
    );
  });

  testWidgets('a scratch result still lowers a Flawless answer', (
    tester,
  ) async {
    final store = PhotoFlowStore();
    await preparePhotoQuestionnaire(
      tester,
      store: store,
      analyzer: TestOnlyPhotoAnalyzer(prediction: 'scratches'),
      choosePhoto: () async => original,
    );
    await checkPhoto(tester);
    await rewindQuestionnaire(tester);
    await page.tapAfterScroll(tester, screenChip('Flawless'));
    await page.tapSubmit(tester);
    expect(find.text('Keep Flawless'), findsNothing);
    await tester.tap(find.text('Use Light scratches'));
    await tester.pumpAndSettle();
    expect(store.previews.single.answers.screenCondition, 'minor_scratches');
  });

  testWidgets(
    'mismatch stays advisory; Keep preserves answer and saves only on Continue',
    (tester) async {
      final store = PhotoFlowStore();
      final analyzer = TestOnlyPhotoAnalyzer();
      final continued = <AppraisalRecord>[];
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: analyzer,
        choosePhoto: () async => original,
        onContinue: continued.add,
      );
      await tester.runAsync(
        () => precacheImage(
          MemoryImage(original),
          tester.element(find.byType(AppraisalPage)),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<RawImage>(find.byType(RawImage))
            .where((widget) => widget.image?.width == 192),
        isNotEmpty,
      );
      await checkPhoto(tester);
      expect(analyzer.calls.single.category, 'Smartphone');
      expect(analyzer.calls.single.jpeg, orderedEquals(original));
      await tester.ensureVisible(find.text('Possible visible screen cracks'));
      await tester.pumpAndSettle();
      expect(
        find.text('Possible visible screen cracks').hitTestable(),
        findsOneWidget,
      );
      expect(find.textContaining('Possible mismatch.'), findsOneWidget);
      expect(find.text('Your answer: Light scratches'), findsOneWidget);
      expect(store.previews, isEmpty);
      expectUnsaved(store);
      await expectDeclaredAnswer(tester, 'Light scratches');
      await page.tapSubmit(tester);
      expect(find.text('Check your screen answer'), findsOneWidget);
      expect(
        find.textContaining('Your answer: Light scratches.'),
        findsOneWidget,
      );
      expect(store.previews, isEmpty);
      expectUnsaved(store);
      await tester.tap(find.text('Use my answer'));
      await tester.pumpAndSettle();
      final submittedPreview = store.previews.single;
      expect(submittedPreview.answers.screenCondition, 'minor_scratches');
      expect(submittedPreview.photoJpeg, orderedEquals(original));
      expect(
        submittedPreview.imageCheck?.declaredScreenCondition,
        'minor_scratches',
      );
      expect(
        submittedPreview.imageCheck?.confirmedScreenCondition,
        'minor_scratches',
      );
      expect(submittedPreview.imageCheck?.userDecision, 'kept_answer');
      expect(
        submittedPreview.imageCheck?.result.imageSha256,
        sha256.convert(original).toString(),
      );
      expect(find.text('RM 893'), findsOneWidget);
      expectUnsaved(store);
      expect(continued, isEmpty);
      await page.tapAfterScroll(
        tester,
        find.byKey(const Key('continue-booking')),
      );
      expect(store.saves, 1);
      expect(store.submitted, same(submittedPreview));
      expect(store.history, hasLength(1));
      expect(continued.single.itemId, 'item-1');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'explicit Change to Cracked updates the preview and retains original declaration',
    (tester) async {
      final store = PhotoFlowStore();
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: TestOnlyPhotoAnalyzer(),
        choosePhoto: () async => original,
      );
      await checkPhoto(tester);
      await page.tapSubmit(tester);
      expect(store.previews, isEmpty);
      await tester.tap(find.text('Select Cracked'));
      await tester.pumpAndSettle();
      final preview = store.previews.single;
      expect(preview.answers.screenCondition, 'cracked');
      expect(preview.answers.bodyCondition, 'flawless');
      expect(preview.imageCheck?.declaredScreenCondition, 'minor_scratches');
      expect(preview.imageCheck?.confirmedScreenCondition, 'cracked');
      expect(preview.imageCheck?.userDecision, 'changed_answer');
      expectUnsaved(store);
      expect(tester.takeException(), isNull);
    },
  );

  for (final close in [false, true]) {
    testWidgets('dismiss mismatch without preview or save: close=$close', (
      tester,
    ) async {
      final store = PhotoFlowStore();
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: TestOnlyPhotoAnalyzer(),
        choosePhoto: () async => original,
      );
      await checkPhoto(tester);
      await page.tapSubmit(tester);
      await tester.tap(
        close
            ? find.byTooltip('Close dialog')
            : find.text('Edit answers or retake'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(EcoDialog), findsNothing);
      expect(store.previews, isEmpty);
      expectUnsaved(store);
      await expectDeclaredAnswer(tester, 'Light scratches');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'removing a checked photo clears evidence and still permits a questionnaire quote',
    (tester) async {
      final store = PhotoFlowStore();
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: TestOnlyPhotoAnalyzer(),
        choosePhoto: () async => original,
      );
      await checkPhoto(tester);
      await rewindQuestionnaire(tester);
      await page.tapAfterScroll(tester, find.byTooltip('Remove photo'));
      expect(find.text('Possible visible screen cracks'), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.byKey(const Key('check-screen-photo')), findsNothing);
      await page.tapSubmit(tester);
      expect(find.byType(EcoDialog), findsNothing);
      expect(store.previews.single.photoJpeg, isNull);
      expect(store.previews.single.imageCheck, isNull);
      expect(store.previews.single.answers.screenCondition, 'minor_scratches');
      expectUnsaved(store);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'replacement clears old result and requires fresh front confirmation',
    (tester) async {
      final store = PhotoFlowStore();
      final analyzer = TestOnlyPhotoAnalyzer(deferred: true);
      var picks = 0;
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: analyzer,
        choosePhoto: () async => picks++ == 0 ? original : replacement,
      );
      await confirmFrontPhoto(tester);
      await startPhotoCheck(tester);
      analyzer.calls.single.completion.complete(testPhotoResult(original));
      await tester.pumpAndSettle();
      await rewindQuestionnaire(tester);
      await page.tapAfterScroll(tester, find.text('Replace photo'));
      expect(find.text('Possible visible screen cracks'), findsNothing);
      await tester.scrollUntilVisible(
        find.byType(CheckboxListTile),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await tester.ensureVisible(find.byKey(const Key('check-screen-photo')));
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('check-screen-photo')))
            .onPressed,
        isNull,
      );
      expect(analyzer.calls, hasLength(1));
      await confirmFrontPhoto(tester);
      // Submit also runs a check if the replacement has not yet been checked.
      await tapDuringAnalysis(
        tester,
        find.byKey(const Key('get-buyback-estimate')),
      );
      expect(analyzer.calls, hasLength(2));
      expect(analyzer.calls.last.jpeg, orderedEquals(replacement));
      analyzer.calls.last.completion.complete(
        testPhotoResult(replacement, prediction: 'no_obvious_crack'),
      );
      await tester.pumpAndSettle();
      final preview = store.previews.single;
      expect(preview.photoJpeg, orderedEquals(replacement));
      expect(
        preview.imageCheck?.result.imageSha256,
        sha256.convert(replacement).toString(),
      );
      expect(preview.imageCheck?.userDecision, 'not_needed');
      expectUnsaved(store);
      expect(tester.takeException(), isNull);
    },
  );

  for (final leavePage in [false, true]) {
    testWidgets('late photo picker cannot restore a cancelled draft: '
        'leavePage=$leavePage', (tester) async {
      final store = PhotoFlowStore();
      final pending = Completer<Uint8List?>();
      var picks = 0;
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: TestOnlyPhotoAnalyzer(),
        choosePhoto: () =>
            picks++ == 0 ? Future.value(original) : pending.future,
      );
      await tapDuringAnalysis(tester, find.text('Replace photo'));
      if (leavePage) {
        await rewindQuestionnaire(tester);
        await tester.tap(find.byTooltip('Back to device'));
        await tester.pump(const Duration(milliseconds: 300));
      } else {
        await tapDuringAnalysis(tester, find.byTooltip('Remove photo'));
      }
      pending.complete(replacement);
      await tester.pumpAndSettle();
      if (leavePage) {
        await page.tapAfterScroll(tester, find.text('Continue to condition'));
        // Leaving does not delete the original photo, but must not replace it.
        await page.tapSubmit(tester);
        expect(store.previews.single.photoJpeg, orderedEquals(original));
      } else {
        expect(find.byType(CheckboxListTile), findsNothing);
        await page.tapSubmit(tester);
        expect(store.previews.single.photoJpeg, isNull);
      }
      expectUnsaved(store);
      expect(tester.takeException(), isNull);
    });
  }

  for (final change in [
    'back to device',
    'change device',
    'back and return',
    'replace photo',
    'remove photo',
  ]) {
    testWidgets('automatic photo submit is cancelled after $change', (
      tester,
    ) async {
      final store = PhotoFlowStore();
      final analyzer = TestOnlyPhotoAnalyzer(deferred: true);
      var picks = 0;
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: analyzer,
        choosePhoto: () async => picks++ == 0 ? original : replacement,
      );
      await confirmFrontPhoto(tester);
      await tapDuringAnalysis(
        tester,
        find.byKey(const Key('get-buyback-estimate')),
      );
      expect(analyzer.calls, hasLength(1));
      expect(store.previews, isEmpty);
      await rewindQuestionnaire(tester);
      if (change == 'replace photo') {
        await tapDuringAnalysis(tester, find.text('Replace photo'));
      } else if (change == 'remove photo') {
        await tapDuringAnalysis(tester, find.byTooltip('Remove photo'));
      } else {
        await tapDuringAnalysis(tester, find.byTooltip('Back to device'));
        if (change == 'change device') {
          await tapDuringAnalysis(tester, find.text('Tablet'));
        } else if (change == 'back and return') {
          await tapDuringAnalysis(
            tester,
            find.byKey(const Key('continue-condition')),
          );
        }
      }

      analyzer.calls.single.completion.complete(
        testPhotoResult(original, prediction: 'no_obvious_crack'),
      );
      await tester.pumpAndSettle();
      expect(store.previews, isEmpty);
      expectUnsaved(store);
      expect(find.text('Your buyback estimate'), findsNothing);
      expect(find.byType(EcoDialog), findsNothing);
      await rewindQuestionnaire(tester);
      await tester.pumpAndSettle();
      expect(
        find.text(
          change == 'back to device' || change == 'change device'
              ? 'Choose your device'
              : 'Device condition',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      if (change == 'replace photo') {
        // The abandoned submit must release its busy state. A new explicit
        // attempt checks and previews only the replacement photo.
        await confirmFrontPhoto(tester);
        await tapDuringAnalysis(
          tester,
          find.byKey(const Key('get-buyback-estimate')),
        );
        expect(analyzer.calls, hasLength(2));
        analyzer.calls.last.completion.complete(
          testPhotoResult(replacement, prediction: 'no_obvious_crack'),
        );
        await tester.pumpAndSettle();
        expect(store.previews.single.photoJpeg, orderedEquals(replacement));
        expect(
          store.previews.single.imageCheck?.result.imageSha256,
          sha256.convert(replacement).toString(),
        );
        expectUnsaved(store);
      }
    });
  }

  testWidgets('leaving condition during quote preview does not restore it', (
    tester,
  ) async {
    final store = _DeferredPreviewStore();
    await preparePhotoQuestionnaire(
      tester,
      store: store,
      analyzer: TestOnlyPhotoAnalyzer(),
      choosePhoto: () async => original,
    );
    await tapDuringAnalysis(
      tester,
      find.byKey(const Key('get-buyback-estimate')),
    );
    expect(store.previews, hasLength(1));
    await rewindQuestionnaire(tester);
    await tapDuringAnalysis(tester, find.byTooltip('Back to device'));
    store.completion.complete(
      await page.FakeAppraisalStore().preview(store.previews.single),
    );
    await tester.pumpAndSettle();
    expect(find.text('Choose your device'), findsOneWidget);
    expect(find.text('Your buyback estimate'), findsNothing);
    expectUnsaved(store);
    expect(tester.takeException(), isNull);
  });

  for (final fails in [false, true]) {
    testWidgets(
      'removed photo ignores a late ${fails ? 'failure' : 'result'}',
      (tester) async {
        final store = PhotoFlowStore();
        final analyzer = TestOnlyPhotoAnalyzer(deferred: true);
        await preparePhotoQuestionnaire(
          tester,
          store: store,
          analyzer: analyzer,
          choosePhoto: () async => original,
        );
        await confirmFrontPhoto(tester);
        await startPhotoCheck(tester);
        expect(analyzer.calls, hasLength(1));
        await rewindQuestionnaire(tester);
        await tapDuringAnalysis(tester, find.byTooltip('Remove photo'));
        if (fails) {
          analyzer.calls.single.completion.completeError(
            StateError('old photo failure'),
          );
        } else {
          analyzer.calls.single.completion.complete(testPhotoResult(original));
        }
        await tester.pumpAndSettle();
        expect(find.text('Possible visible screen cracks'), findsNothing);
        expect(find.textContaining('could not finish'), findsNothing);
        await page.tapSubmit(tester);
        expect(store.previews.single.photoJpeg, isNull);
        expect(store.previews.single.imageCheck, isNull);
        expectUnsaved(store);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final olderFirst in [true, false]) {
    testWidgets(
      'replacement rejects stale completion: olderFirst=$olderFirst',
      (tester) async {
        final store = PhotoFlowStore();
        final analyzer = TestOnlyPhotoAnalyzer(deferred: true);
        var picks = 0;
        await preparePhotoQuestionnaire(
          tester,
          store: store,
          analyzer: analyzer,
          choosePhoto: () async => picks++ == 0 ? original : replacement,
        );
        await confirmFrontPhoto(tester);
        await startPhotoCheck(tester);
        await rewindQuestionnaire(tester);
        await tapDuringAnalysis(tester, find.text('Replace photo'));
        await confirmFrontPhoto(tester);
        await startPhotoCheck(tester);
        expect(analyzer.calls, hasLength(2));
        final old = analyzer.calls.first;
        final current = analyzer.calls.last;
        if (olderFirst) {
          old.completion.complete(testPhotoResult(original));
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Possible visible screen cracks'), findsNothing);
          expect(find.text('Checking on this device...'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.byKey(const Key('get-buyback-estimate')),
            100,
            scrollable: find.byType(Scrollable).first,
          );
          expect(
            tester
                .widget<FilledButton>(
                  find.byKey(const Key('get-buyback-estimate')),
                )
                .onPressed,
            isNull,
          );
        }
        current.completion.complete(
          testPhotoResult(replacement, prediction: 'no_obvious_crack'),
        );
        await tester.pumpAndSettle();
        if (!olderFirst) {
          old.completion.complete(testPhotoResult(original));
          await tester.pumpAndSettle();
        }
        expect(find.text('No obvious crack detected'), findsOneWidget);
        expect(find.text('Possible visible screen cracks'), findsNothing);
        await page.tapSubmit(tester);
        expect(store.previews.single.photoJpeg, orderedEquals(replacement));
        expect(
          store.previews.single.imageCheck?.result.imageSha256,
          sha256.convert(replacement).toString(),
        );
        expect(
          store.previews.single.answers.screenCondition,
          'minor_scratches',
        );
        expectUnsaved(store);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('inconclusive check allows a confirmed provisional quote', (
    tester,
  ) async {
    final store = PhotoFlowStore();
    await preparePhotoQuestionnaire(
      tester,
      store: store,
      analyzer: TestOnlyPhotoAnalyzer(prediction: 'inconclusive'),
      choosePhoto: () async => original,
    );
    await checkPhoto(tester);
    expect(find.text('Photo check inconclusive'), findsOneWidget);
    expect(
      find.text('Your answers will be used for a provisional estimate.'),
      findsOneWidget,
    );
    await page.tapSubmit(tester);
    expect(find.text('Continue with your answers?'), findsOneWidget);
    expect(find.text('Select Cracked'), findsNothing);
    expect(store.previews, isEmpty);
    await tester.tap(find.text('Use my answer'));
    await tester.pumpAndSettle();
    expect(store.previews.single.answers.screenCondition, 'minor_scratches');
    expect(store.previews.single.imageCheck?.userDecision, 'acknowledged');
    expect(store.previews.single.imageCheck?.result.confidence, isNull);
    expect(find.text('RM 893'), findsOneWidget);
    expectUnsaved(store);
  });

  for (final missing in ['screen', 'battery', 'issues']) {
    testWidgets(
      'photo result cannot bypass missing questionnaire field: $missing',
      (tester) async {
        final store = PhotoFlowStore();
        final analyzer = TestOnlyPhotoAnalyzer(prediction: 'no_obvious_crack');
        await showPhotoAppraisal(
          tester,
          store: store,
          analyzer: analyzer,
          choosePhoto: () async => original,
        );
        await page.selectDevice(tester);
        await page.tapAfterScroll(tester, find.text('Add photo'));
        await checkPhoto(tester);
        await page.tapSubmit(tester);
        expect(
          find.text('Complete all eight condition questions.'),
          findsOneWidget,
        );
        expect(store.previews, isEmpty);
        await rewindQuestionnaire(tester);
        for (final (key, choice) in [
          ('unlocked', 'Yes'),
          ('screen', 'Light scratches'),
          ('body', 'Flawless'),
          ('biometric', 'Yes'),
          ('functions', 'Yes'),
          ('cameras', 'Yes'),
          ('battery', 'Healthy'),
        ]) {
          if (key != missing) await page.answerQuestion(tester, key, choice);
        }
        if (missing != 'issues') {
          await page.tapAfterScroll(
            tester,
            find.widgetWithText(ChoiceChip, 'None of these'),
          );
        }
        await page.tapSubmit(tester);
        expect(
          find.text('Complete all eight condition questions.'),
          findsOneWidget,
        );
        expect(find.byType(EcoDialog), findsNothing);
        expect(store.previews, isEmpty);
        expectUnsaved(store);
        // Completing the one missing field is sufficient; the photo did not
        // silently fill it and the user's other answers survive validation.
        await rewindQuestionnaire(tester);
        if (missing == 'issues') {
          await page.tapAfterScroll(
            tester,
            find.widgetWithText(ChoiceChip, 'None of these'),
          );
        } else {
          await page.answerQuestion(
            tester,
            missing,
            missing == 'screen' ? 'Light scratches' : 'Healthy',
          );
        }
        await page.tapSubmit(tester);
        expect(
          store.previews.single.answers.screenCondition,
          'minor_scratches',
        );
        expect(analyzer.calls, hasLength(1));
        expectUnsaved(store);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'unconfirmed front photo is not analyzed or used as checked evidence',
    (tester) async {
      final store = PhotoFlowStore();
      final analyzer = TestOnlyPhotoAnalyzer();
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: analyzer,
        choosePhoto: () async => original,
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('check-screen-photo')),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('check-screen-photo')))
            .onPressed,
        isNull,
      );
      await page.tapSubmit(tester);
      expect(analyzer.calls, isEmpty);
      expect(store.previews.single.photoJpeg, orderedEquals(original));
      expect(store.previews.single.imageCheck, isNull);
      await tester.scrollUntilVisible(
        find.text(
          'Photo not verified. This estimate is based on your answers.',
        ),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text(
          'Photo not verified. This estimate is based on your answers.',
        ),
        findsOneWidget,
      );
      expectUnsaved(store);
    },
  );

  testWidgets('device selection is required before the photo questionnaire', (
    tester,
  ) async {
    final store = PhotoFlowStore();
    var picks = 0;
    await showPhotoAppraisal(
      tester,
      store: store,
      analyzer: TestOnlyPhotoAnalyzer(),
      choosePhoto: () async {
        picks++;
        return original;
      },
    );
    await page.tapAfterScroll(
      tester,
      find.byKey(const Key('continue-condition')),
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('continue-condition')))
          .onPressed,
      isNull,
    );
    expect(find.byKey(const Key('get-buyback-estimate')), findsNothing);
    expect(picks, 0);
    expect(store.previews, isEmpty);
    expectUnsaved(store);
  });

  for (final dark in [false, true]) {
    for (final route in ['back button', 'condition step', 'device step']) {
      testWidgets(
        'draft quote back navigation preserves inputs: $route dark=$dark',
        (tester) async {
          final store = PhotoFlowStore();
          final analyzer = TestOnlyPhotoAnalyzer(
            prediction: 'no_obvious_crack',
          );
          await showPhotoAppraisal(
            tester,
            store: store,
            analyzer: analyzer,
            choosePhoto: () async => original,
            dark: dark,
          );
          await page.selectDevice(tester);
          await page.answerAll(tester);
          await page.tapAfterScroll(tester, find.text('Add photo'));
          await checkPhoto(tester);
          await page.tapSubmit(tester);
          final oldPreview = store.previews.single;
          expect(oldPreview.answers.bodyCondition, 'flawless');
          await tester.scrollUntilVisible(
            find.byKey(const Key('continue-booking')),
            180,
            scrollable: find.byType(Scrollable).first,
          );
          final staleSave = tester
              .widget<FilledButton>(find.byKey(const Key('continue-booking')))
              .onPressed!;
          await rewindQuestionnaire(tester);
          await page.tapAfterScroll(
            tester,
            route == 'back button'
                ? find.byKey(const Key('back-to-condition'))
                : find.byKey(
                    Key(
                      route == 'device step'
                          ? 'appraisal-step-0'
                          : 'appraisal-step-1',
                    ),
                  ),
          );
          if (route == 'device step') {
            expect(find.text('Choose your device'), findsOneWidget);
            await page.tapAfterScroll(
              tester,
              find.byKey(const Key('continue-condition')),
            );
          }
          expect(find.text('Device condition'), findsOneWidget);
          expect(find.text('8 of 8 answered'), findsOneWidget);
          expect(find.byKey(const Key('continue-booking')), findsNothing);
          expect(
            tester
                .widget<OverlayInkAction>(
                  find.byKey(const Key('appraisal-step-2')),
                )
                .onTap,
            isNull,
          );
          staleSave(); // A callback retained from the old quote must not save it.
          await tester.pumpAndSettle();
          expectUnsaved(store);
          await expectDeclaredAnswer(tester, 'Light scratches');
          await page.answerQuestion(tester, 'body', 'Dented');
          await tester.scrollUntilVisible(
            find.byType(CheckboxListTile),
            180,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<CheckboxListTile>(find.byType(CheckboxListTile))
                .value,
            isTrue,
          );
          // The photo sits above the confirmation in a lazily built list.
          await tester.scrollUntilVisible(
            find.byType(Image),
            -120,
            scrollable: find.byType(Scrollable).first,
          );
          final photos = tester.widgetList<Image>(find.byType(Image));
          expect(photos, isNotEmpty);
          expect(
            (photos.first.image as MemoryImage).bytes,
            orderedEquals(original),
          );
          store.response = _navigationQuote();
          await page.tapSubmit(tester);
          expect(store.previews, hasLength(2));
          final updated = store.previews.last;
          expect(updated, isNot(same(oldPreview)));
          expect(updated.device.referenceId, oldPreview.device.referenceId);
          expect(updated.answers.bodyCondition, 'dented');
          expect(updated.answers.screenCondition, 'minor_scratches');
          expect(updated.answers.unlocked, oldPreview.answers.unlocked);
          expect(updated.answers.battery, oldPreview.answers.battery);
          expect(updated.answers.biometricOk, oldPreview.answers.biometricOk);
          expect(
            updated.answers.coreFunctionsOk,
            oldPreview.answers.coreFunctionsOk,
          );
          expect(updated.answers.camerasOk, oldPreview.answers.camerasOk);
          expect(updated.answers.issues, oldPreview.answers.issues);
          expect(updated.photoJpeg, orderedEquals(original));
          expect(
            updated.imageCheck?.result,
            same(oldPreview.imageCheck?.result),
          );
          expect(
            analyzer.calls,
            hasLength(1),
          ); // Same photo, valid evidence retained.
          expect(find.text('RM 449'), findsOneWidget);
          expect(find.text('RM 893'), findsNothing);
          expectUnsaved(store);
          await page.tapAfterScroll(
            tester,
            find.byKey(const Key('continue-booking')),
          );
          expect(store.submitted, same(updated));
          expect(store.saves, 1);
          expect(store.history, hasLength(1));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'quote save blocks back navigation and cannot be duplicated by stale actions',
    (tester) async {
      final store = _DeferredSaveStore();
      final continued = <AppraisalRecord>[];
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: TestOnlyPhotoAnalyzer(prediction: 'no_obvious_crack'),
        choosePhoto: () async => original,
        onContinue: continued.add,
      );
      await checkPhoto(tester);
      await page.tapSubmit(tester);
      final oldBack = tester
          .widget<OutlinedButton>(find.byKey(const Key('back-to-condition')))
          .onPressed!;
      final oldStep = tester
          .widget<OverlayInkAction>(find.byKey(const Key('appraisal-step-1')))
          .onTap!;
      await tester.scrollUntilVisible(
        find.text('Appraise another device'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      final oldRestart = tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Appraise another device'),
          )
          .onPressed!;
      final save = tester
          .widget<FilledButton>(find.byKey(const Key('continue-booking')))
          .onPressed!;
      save();
      save();
      oldBack();
      oldStep();
      oldRestart();
      await tester.pump(const Duration(milliseconds: 300));
      expect(store.attempts, 1);
      expect(continued, isEmpty);
      await rewindQuestionnaire(tester);
      expect(find.text('Your buyback estimate'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('back-to-condition')))
            .onPressed,
        isNull,
      );
      for (final step in [0, 1]) {
        expect(
          tester
              .widget<OverlayInkAction>(find.byKey(Key('appraisal-step-$step')))
              .onTap,
          isNull,
        );
      }
      store.completion.complete();
      await tester.pumpAndSettle();
      expect(store.saves, 1);
      expect(store.history, hasLength(1));
      expect(continued.single.itemId, 'item-1');
      expect(find.byKey(const Key('back-to-condition')), findsNothing);
      expect(find.byKey(const Key('back-to-estimates')), findsOneWidget);
      oldBack();
      oldStep();
      await tester.pumpAndSettle();
      expect(find.text('Your buyback estimate'), findsOneWidget);
      await page.tapAfterScroll(
        tester,
        find.byKey(const Key('continue-booking')),
      );
      expect(store.attempts, 1);
      expect(store.history, hasLength(1));
      expect(continued.last, same(continued.first));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'history quote stays read-only even with another draft in memory',
    (tester) async {
      final saved = _navigationQuote(
        amount: 321,
        id: 'saved-quote',
        itemId: 'saved-item',
      );
      final store = PhotoFlowStore()..history = [saved];
      final continued = <AppraisalRecord>[];
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: TestOnlyPhotoAnalyzer(),
        choosePhoto: () async => original,
        onContinue: continued.add,
      );
      await rewindQuestionnaire(tester);
      await page.tapAfterScroll(tester, find.byTooltip('Back to device'));
      await page.tapAfterScroll(tester, find.text('RM 321'));
      expect(find.byKey(const Key('back-to-condition')), findsNothing);
      for (final step in [0, 1]) {
        expect(
          tester
              .widget<OverlayInkAction>(find.byKey(Key('appraisal-step-$step')))
              .onTap,
          isNull,
        );
      }
      await page.tapAfterScroll(
        tester,
        find.byKey(const Key('continue-booking')),
      );
      await page.tapAfterScroll(
        tester,
        find.byKey(const Key('continue-booking')),
      );
      expect(store.saves, 0);
      expect(store.previews, isEmpty);
      expect(continued, [saved, saved]);
      expect(saved.conditionAnswers, {'screen_condition': 'cracked'});
      await rewindQuestionnaire(tester);
      await page.tapAfterScroll(
        tester,
        find.byKey(const Key('back-to-estimates')),
      );
      expect(find.text('Choose your device'), findsOneWidget);
      await page.selectDevice(tester);
      expect(find.text('0 of 8 answered'), findsOneWidget);
      await page.tapAfterScroll(tester, find.text('Add photo'));
      // The supplied chooser is a new deliberate attachment, never old evidence.
      expect(store.history.single, same(saved));
      expect(store.saves, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed save can return to draft and saves only the fresh estimate',
    (tester) async {
      final store = PhotoFlowStore()
        ..submitError = const AppraisalException('Save failed. Try again.');
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: TestOnlyPhotoAnalyzer(),
        choosePhoto: () async => original,
      );
      await page.tapSubmit(tester); // Unchecked photo is still a valid draft.
      final originalPreview = store.previews.single;
      await page.tapAfterScroll(
        tester,
        find.byKey(const Key('continue-booking')),
      );
      expect(store.saves, 1);
      expect(store.history, isEmpty);
      await rewindQuestionnaire(tester);
      await page.tapAfterScroll(
        tester,
        find.byKey(const Key('back-to-condition')),
      );
      await page.answerQuestion(tester, 'screen', 'Cracked');
      store.submitError = null;
      await page.tapSubmit(tester);
      final updatedPreview = store.previews.last;
      expect(updatedPreview.answers.screenCondition, 'cracked');
      expect(updatedPreview.photoJpeg, orderedEquals(original));
      expect(originalPreview.answers.screenCondition, 'minor_scratches');
      await page.tapAfterScroll(
        tester,
        find.byKey(const Key('continue-booking')),
      );
      expect(store.saves, 2); // One failed attempt and one successful save.
      expect(store.history, hasLength(1));
      expect(store.submitted, same(updatedPreview));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'stepper only navigates backwards and cancels a pending preview',
    (tester) async {
      final store = _DeferredPreviewStore();
      await preparePhotoQuestionnaire(
        tester,
        store: store,
        analyzer: TestOnlyPhotoAnalyzer(),
        choosePhoto: () async => original,
      );
      await rewindQuestionnaire(tester);
      expect(
        tester
            .widget<OverlayInkAction>(find.byKey(const Key('appraisal-step-1')))
            .onTap,
        isNull,
      );
      expect(
        tester
            .widget<OverlayInkAction>(find.byKey(const Key('appraisal-step-2')))
            .onTap,
        isNull,
      );
      await tapDuringAnalysis(
        tester,
        find.byKey(const Key('get-buyback-estimate')),
      );
      await rewindQuestionnaire(tester);
      await tapDuringAnalysis(
        tester,
        find.byKey(const Key('appraisal-step-0')),
      );
      await tapDuringAnalysis(
        tester,
        find.byKey(const Key('continue-condition')),
      );
      store.completion.complete(
        await page.FakeAppraisalStore().preview(store.previews.single),
      );
      await tester.pumpAndSettle();
      expect(find.text('Device condition'), findsOneWidget);
      expect(find.text('Your buyback estimate'), findsNothing);
      expect(find.byKey(const Key('continue-booking')), findsNothing);
      expectUnsaved(store);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('leaving the page ignores an outstanding photo check', (
    tester,
  ) async {
    final store = PhotoFlowStore();
    final analyzer = TestOnlyPhotoAnalyzer(deferred: true);
    await preparePhotoQuestionnaire(
      tester,
      store: store,
      analyzer: analyzer,
      choosePhoto: () async => original,
    );
    await confirmFrontPhoto(tester);
    await startPhotoCheck(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    analyzer.calls.single.completion.complete(testPhotoResult(original));
    await tester.pumpAndSettle();
    expect(store.previews, isEmpty);
    expectUnsaved(store);
    expect(tester.takeException(), isNull);
  });
}
