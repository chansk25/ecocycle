import 'dart:async';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:ecocycle/src/models/inspection_pricing_data.dart';
import 'package:ecocycle/src/models/onsite_collection_data.dart';
import 'package:ecocycle/src/models/screen_photo_check.dart';
import 'package:ecocycle/src/screens/collector/onsite_inspection_page.dart';
import 'package:ecocycle/src/screens/customer/collection_review_page.dart';
import 'package:ecocycle/src/services/home_collection_store.dart';
import 'package:ecocycle/src/services/onsite_collection_store.dart';
import 'package:ecocycle/src/services/screen_photo_analyzer.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'home_collection_test.dart' as jobs;
import 'support/notice_helpers.dart';

final onsitePhoto = Uint8List.fromList(
  img.encodeJpg(img.Image(width: 40, height: 60)),
);
const onsiteAnswers = <String, dynamic>{
  'unlocked': true,
  'screen_condition': 'flawless',
  'body_condition': 'flawless',
  'battery': 'healthy',
  'biometric_ok': true,
  'core_functions_ok': true,
  'cameras_ok': true,
  'issues': <String>[],
  'data_removal': 'customer_removed',
};

class PriceInspectionStore implements OnsiteCollectionStore {
  final submissions = <OnsiteInspectionSubmission>[];
  int previews = 0, staffReads = 0, customerReads = 0;
  String deviceCategory = 'Smartphone';
  @override
  Future<String> inspectionCategory(String taskId) async => deviceCategory;
  String? previewError;
  Future<InspectionPricePreview> Function(Map<String, dynamic>)? onPreview;
  InspectionPricePreview price(Map<String, dynamic> answers) =>
      InspectionPricePreview(
        recommendedPrice: answers['battery'] == 'weak' ? 750 : 1000,
        previewToken: 'token-$previews',
        category: 'Smartphone',
        originalEstimate: 1000,
        originalAnswers: onsiteAnswers,
        snapshot: const {
          'source': 'original_estimate',
          'reference_price': 1000,
        },
        breakdown: {
          'components': {'battery': answers['battery'] == 'weak' ? .75 : 1},
        },
      );
  @override
  Future<InspectionPricePreview> previewInspection(
    String taskId,
    Map<String, dynamic> answers,
  ) async {
    previews++;
    if (previewError != null) throw CollectionException(previewError!);
    return onPreview == null ? price(answers) : await onPreview!(answers);
  }

  @override
  Future<void> submitInspection(OnsiteInspectionSubmission submission) async {
    submissions.add(submission);
  }

  CollectionReview get review => const CollectionReview(
    bookingId: 'b',
    bookingStatus: 'awaiting_customer',
    deviceName: 'QA Phone 256GB',
    conditionAnswers: onsiteAnswers,
    inspectionReport:
        'Device tested in person; full findings shown to the customer.',
    proposedPrice: 950,
    estimatedPrice: 1000,
    proofImageUrl: 'demo://fixture',
    offerStatus: 'pending_customer',
    recommendedPrice: 1000,
    pricingSnapshot: {'source': 'original_estimate', 'reference_price': 1000},
    originalAnswers: onsiteAnswers,
    priceAdjustmentReason: 'Connector damage found during the physical check.',
    imageCheck: {
      'prediction': 'inconclusive',
      'consistency_status': 'inconclusive',
      'resolution_note': 'Checked the actual screen carefully in daylight.',
    },
  );
  @override
  Future<CollectionReview?> loadReview(String bookingId) async {
    customerReads++;
    return review;
  }

  @override
  Future<CollectionReview?> loadStaffReview(String bookingId) async {
    staffReads++;
    return review;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class InspectionAnalyzer implements ScreenPhotoAnalyzer {
  String? receivedCategory;
  String prediction = 'cracked';
  int calls = 0;
  @override
  Future<ScreenPhotoResult> analyze(
    Uint8List jpeg, {
    required String category,
  }) async {
    receivedCategory = category;
    calls++;
    return ScreenPhotoResult(
      prediction: prediction,
      confidence: .8,
      modelVersion: 'test-only',
      imageSha256: sha256.convert(jpeg).toString(),
      reason: 'Synthetic image result for widget QA.',
    );
  }
}

Future<void> inspectionTap(WidgetTester tester, Finder target) async {
  await dismissNotice(tester);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump();
}

Future<void> inspectionSelect(
  WidgetTester tester,
  String key,
  String label,
) async {
  if (key == 'battery' &&
      find.byKey(const Key('battery-health-percent')).evaluate().isNotEmpty) {
    final field = find.byKey(const Key('battery-health-percent'));
    await Scrollable.ensureVisible(tester.element(field), alignment: .5);
    await tester.enterText(field, label == 'Healthy' ? '95' : '75');
    await tester.pump();
    return;
  }
  await inspectionTap(
    tester,
    find.descendant(
      of: find.byKey(ValueKey('inspection-field-$key')),
      matching: find.widgetWithText(ChoiceChip, label),
    ),
  );
}

Future<void> fillInspection(WidgetTester tester) async {
  for (final pair in [
    ('unlocked', 'Unlocked'),
    ('screen', 'Flawless'),
    ('body', 'Flawless'),
    ('biometric', 'Works'),
    ('functions', 'Work'),
    ('cameras', 'Work'),
    ('battery', 'Healthy'),
    ('data_removal', 'Removed before handover'),
  ]) {
    await inspectionSelect(tester, pair.$1, pair.$2);
  }
  await inspectionTap(tester, find.widgetWithText(ChoiceChip, 'None'));
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

Future<void> mountInspection(
  WidgetTester tester,
  PriceInspectionStore store, {
  InspectionAnalyzer? analyzer,
  bool dark = true,
  String deviceName = "Apple iPhone 16 128GB",
  double scale = 1,
}) async {
  tester.view.physicalSize = const Size(390, 900);
  tester.view.devicePixelRatio = 1;
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? AppTheme.dark : AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: OnsiteInspectionPage(
        job: jobs.jobWithStatus('arrived', deviceName: deviceName),
        store: store,
        chooseProof: () async => onsitePhoto,
        photoAnalyzer: analyzer ?? InspectionAnalyzer(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'supporting photos preserve price; changing the AI photo invalidates that price',
    (t) async {
      final store = PriceInspectionStore(), analyzer = InspectionAnalyzer();
      await mountInspection(t, store, analyzer: analyzer);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await fillInspection(t);
      await inspectionTap(t, find.text('Add screen photo'));
      await inspectionTap(t, find.text('Estimate buyback price'));
      expect(
        find.text('Rule-based suggested price').hitTestable(),
        findsOneWidget,
      );
      final price = t
          .widget<TextFormField>(find.byKey(const Key('inspection-price')))
          .controller!;
      expect(price.text, isNotEmpty);
      await inspectionTap(t, find.textContaining('Add supporting photos'));
      expect(analyzer.calls, 1);
      expect(price.text, isNotEmpty);
      await inspectionTap(t, find.text('Use for screen check'));
      expect(analyzer.calls, 2);
      expect(price.text, isEmpty);
      await inspectionTap(t, find.text('Estimate buyback price'));
      expect(price.text, isNotEmpty);
    },
  );
  testWidgets(
    'collector refresh failure after adjusting the offer preserves draft and blocks submission',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = PriceInspectionStore();
      await mountInspection(tester, store);
      await fillInspection(tester);
      await inspectionTap(tester, find.text('Add screen photo'));
      await inspectionTap(tester, find.text('Estimate buyback price'));
      final price = find.byKey(const Key('inspection-price'));
      final reason = find.byKey(const Key('inspection-adjustment-reason'));
      await tester.enterText(price, '900');
      await tester.pumpAndSettle();
      await tester.enterText(reason, 'Speaker repair confirmed at collection.');
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(reason).controller!.text,
        contains('Speaker'),
      );
      final indicator = find.byType(RefreshIndicator);
      expect(indicator, findsOneWidget);
      store.previewError = 'Network unavailable';
      tester.state<RefreshIndicatorState>(indicator).show();
      await tester.pumpAndSettle();
      expect(store.previews, 2);
      expect(tester.widget<TextFormField>(price).controller!.text, '900');
      expect(
        tester.widget<TextFormField>(reason).controller!.text,
        contains('Speaker'),
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Send offer to customer'),
            )
            .onPressed,
        isNull,
      );
      store.previewError = null;
      await inspectionTap(tester, find.text('Retry suggested price'));
      expect(tester.widget<TextFormField>(price).controller!.text, '900');
      expect(
        tester.widget<TextFormField>(reason).controller!.text,
        contains('Speaker'),
      );
      await inspectionTap(tester, find.text('Use suggested price'));
      expect(tester.widget<TextFormField>(price).controller!.text, '1000.00');
    },
  );

  testWidgets('Android inspection shows qualitative condition only', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mountInspection(
      tester,
      PriceInspectionStore(),
      deviceName: 'Honor 400 Pro 256GB',
    );
    await inspectionSelect(tester, 'battery', 'Reduced capacity');
    expect(find.byKey(const Key('battery-health-percent')), findsNothing);
    expect(find.text('Battery health reading unavailable'), findsNothing);
  });
  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher.clearAllTestValues();
  });
  testWidgets(
    'suggestion, required adjustment and photo verification reach confirmed submission',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = PriceInspectionStore();
      await mountInspection(tester, store);
      await fillInspection(tester);
      expect(store.previews, 0);
      await inspectionTap(tester, find.text('Add screen photo'));
      expect(store.previews, 0);
      await inspectionTap(tester, find.text('Estimate buyback price'));
      expect(store.previews, 1);
      expect(
        tester
            .widget<TextFormField>(find.byKey(const Key('inspection-price')))
            .controller!
            .text,
        '1000.00',
      );
      await tester.enterText(
        find.byKey(const Key('inspection-report')),
        'The screen was checked and all observations are recorded.',
      );
      await tester.enterText(find.byKey(const Key('inspection-price')), '900');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('inspection-adjustment-reason')),
        findsOneWidget,
      );
      expect(find.text('Possible visible screen cracks'), findsOneWidget);
      await inspectionTap(tester, find.text('Send offer to customer'));
      expect(store.submissions, isEmpty);
      await dismissNotice(tester);
      expect(
        find.text('Price adjustment: explain in at least 10 characters.'),
        findsOneWidget,
      );
      expect(
        find.text('Physical screen check: explain in at least 10 characters.'),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('inspection-adjustment-reason')),
        'Connector damage requires an additional repair.',
      );
      await tester.enterText(
        find.byKey(const Key('inspection-photo-resolution')),
        'The protector is cracked; the underlying glass is intact.',
      );
      await inspectionTap(tester, find.text('Send offer to customer'));
      expect(store.submissions, isEmpty);
      await inspectionTap(tester, find.text('Send offer'));
      expect(store.submissions, hasLength(1));
      final s = store.submissions.single;
      expect(s.report, contains('Screen: Flawless'));
      expect(s.report, contains('Battery: Healthy (95%)'));
      expect(s.report, contains('Collector notes: The screen was checked'));
      expect(s.proposedPrice, 900);
      expect(s.previewToken, 'token-1');
      expect(s.priceAdjustmentReason, contains('Connector'));
      expect(
        s.imageCheck!.result.imageSha256,
        sha256.convert(s.proofJpeg).toString(),
      );
      expect(s.imageCheck!.consistency, 'possible_mismatch');
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'tablet inspection forwards booked device category and prices scratches',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = PriceInspectionStore()..deviceCategory = 'Tablet';
      final analyzer = InspectionAnalyzer()..prediction = 'scratches';
      await mountInspection(tester, store, analyzer: analyzer);
      await fillInspection(tester);
      await inspectionTap(tester, find.text('Add screen photo'));
      expect(analyzer.receivedCategory, 'Tablet');
      expect(
        find.text('Grade used for pricing: Light scratches'),
        findsOneWidget,
      );
      await inspectionTap(tester, find.text('Estimate buyback price'));
      await inspectionTap(tester, find.text('Send offer to customer'));
      await inspectionTap(tester, find.text('Send offer'));
      final submitted = store.submissions.single;
      expect(submitted.imageCheck!.declaredScreen, 'flawless');
      expect(submitted.imageCheck!.confirmedScreen, 'minor_scratches');
      expect(submitted.answers.screenCondition, 'minor_scratches');
      expect(submitted.report, contains('Screen: Light scratches'));
    },
  );

  testWidgets(
    'collector submits questionnaire findings without additional notes',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = PriceInspectionStore();
      await mountInspection(tester, store);
      await fillInspection(tester);
      await inspectionTap(tester, find.text('Add screen photo'));
      await inspectionTap(tester, find.text('Photo · Cracked'));
      expect(store.previews, 0);
      await inspectionTap(tester, find.text('Estimate buyback price'));
      await inspectionTap(tester, find.text('Send offer to customer'));
      await inspectionTap(tester, find.text('Send offer'));
      expect(store.submissions.single.imageCheck!.declaredScreen, 'flawless');
      expect(store.submissions.single.imageCheck!.confirmedScreen, 'cracked');
      expect(store.submissions.single.answers.screenCondition, 'cracked');
      final report = store.submissions.single.report;
      expect(report, contains('Screen: Cracked'));
      expect(report, isNot(contains('Collector notes:')));
    },
  );
  testWidgets('late price response cannot overwrite newer answers', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = PriceInspectionStore();
    await mountInspection(tester, store);
    await fillInspection(tester);
    final notes = find.byKey(const Key('inspection-report'));
    await tester.enterText(notes, 'Checked at the doorstep.');
    await inspectionSelect(tester, 'screen', 'Light scratches');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.textContaining('Screen: Light scratches'), findsOneWidget);
    expect(
      tester.widget<TextFormField>(notes).controller!.text,
      'Checked at the doorstep.',
    );
    await inspectionTap(tester, find.text('Add screen photo'));
    final slow = Completer<InspectionPricePreview>();
    store.onPreview = (a) async =>
        a['battery'] == 'weak' ? slow.future : store.price(a);
    await inspectionSelect(tester, 'battery', 'Weak');
    await inspectionTap(tester, find.text('Estimate buyback price'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await inspectionSelect(tester, 'battery', 'Healthy');
    await inspectionTap(tester, find.text('Estimate buyback price'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    slow.complete(store.price({...onsiteAnswers, 'battery': 'weak'}));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('inspection-price')))
          .controller!
          .text,
      '1000.00',
    );
    expect(store.submissions, isEmpty);
  });
  testWidgets(
    'changing the screen answer rechecks consistency and replacing photo clears acknowledgement',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = PriceInspectionStore(), analyzer = InspectionAnalyzer();
      await mountInspection(tester, store, analyzer: analyzer);
      await fillInspection(tester);
      await inspectionTap(tester, find.text('Add screen photo'));
      await tester.enterText(
        find.byKey(const Key('inspection-photo-resolution')),
        'A crack is visible in the old screen protector.',
      );
      await inspectionSelect(tester, 'screen', 'Cracked');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('inspection-photo-resolution')),
        findsNothing,
      );
      await inspectionSelect(tester, 'screen', 'Flawless');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const Key('inspection-photo-resolution')),
            )
            .controller!
            .text,
        isEmpty,
      );
      analyzer.prediction = 'inconclusive';
      await inspectionTap(tester, find.text('Change screen photo'));
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const Key('inspection-photo-resolution')),
            )
            .controller!
            .text,
        isEmpty,
      );
      expect(analyzer.calls, 2);
      expect(store.submissions, isEmpty);
    },
  );
  testWidgets(
    'no visible crack requires collector to choose the physical grade and re-estimate',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = PriceInspectionStore();
      await mountInspection(
        tester,
        store,
        analyzer: InspectionAnalyzer()..prediction = 'no_obvious_crack',
      );
      await fillInspection(tester);
      await inspectionSelect(tester, 'screen', 'Cracked');
      await inspectionTap(tester, find.text('Add screen photo'));
      await inspectionTap(tester, find.text('Photo · Light scratches'));
      await inspectionTap(tester, find.text('Estimate buyback price'));
      final price = find.byKey(const Key('inspection-price'));
      await tester.enterText(price, '930');
      await inspectionTap(tester, find.text('Questionnaire · Cracked'));
      expect(tester.widget<TextFormField>(price).controller!.text, isEmpty);
      expect(store.previews, 1);
      await inspectionTap(tester, find.text('Estimate buyback price'));
      expect(store.previews, 2);
      expect(tester.widget<TextFormField>(price).controller!.text, '1000.00');
    },
  );

  testWidgets(
    'failed pricing cannot submit and can retry without losing answers',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = PriceInspectionStore()
        ..previewError = 'Connection interrupted. Try again.';
      await mountInspection(tester, store);
      await fillInspection(tester);
      await inspectionTap(tester, find.text('Add screen photo'));
      await inspectionTap(tester, find.text('Estimate buyback price'));
      expect(find.text('Connection interrupted. Try again.'), findsOneWidget);
      await inspectionTap(tester, find.text('Send offer to customer'));
      expect(store.submissions, isEmpty);
      await dismissNotice(tester);
      store.previewError = null;
      await inspectionTap(tester, find.text('Retry suggested price'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Rule-based suggested price'), findsOneWidget);
    },
  );
  for (final dark in [false, true]) {
    testWidgets(
      'staff review is read-only with price and image evidence dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final store = PriceInspectionStore();
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.dark : AppTheme.light,
            builder: (c, w) => MediaQuery(
              data: MediaQuery.of(
                c,
              ).copyWith(textScaler: const TextScaler.linear(1.6)),
              child: w!,
            ),
            home: CollectionReviewPage(
              bookingId: 'b',
              store: store,
              staffView: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(store.staffReads, 1);
        expect(store.customerReads, 0);
        expect(find.text('Confirm collection at this price'), findsNothing);
        expect(find.text('Decline offer'), findsNothing);
        expect(find.text('Submit ratings'), findsNothing);
        await tester.scrollUntilVisible(find.text('On-site photo check'), 350);
        await tester.pumpAndSettle();
        expect(find.text('Photo check inconclusive'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
