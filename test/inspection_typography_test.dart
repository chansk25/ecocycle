import 'dart:typed_data';

import 'package:ecocycle/src/models/onsite_collection_data.dart';
import 'package:ecocycle/src/screens/collector/onsite_inspection_page.dart';
import 'package:ecocycle/src/screens/customer/collection_review_page.dart';
import 'package:ecocycle/src/services/onsite_collection_store.dart';
import 'package:ecocycle/src/theme/app_icons.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/collection_rating.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_collection_test.dart' as collection;
import 'onsite_appraisal_flow_test.dart' as fixture;

class TypographyReviewStore implements OnsiteCollectionStore {
  int submissions = 0;

  @override
  Future<void> submitInspection(OnsiteInspectionSubmission submission) async {
    submissions++;
  }

  @override
  Future<CollectionReview?> loadReview(
    String bookingId,
  ) async => const CollectionReview(
    bookingId: 'typography-review',
    bookingStatus: 'completed',
    deviceName: 'Apple iPhone 16 256GB',
    collectorName: 'Collector A',
    conditionAnswers: {
      'unlocked': true,
      'screen_condition': 'cracked',
      'body_condition': 'minor_scratches',
      'battery': 'weak',
      'biometric_ok': true,
      'core_functions_ok': true,
      'cameras_ok': true,
      'issues': ['swollen_battery'],
      'data_removal': 'customer_removed',
    },
    inspectionReport:
        'Visible cracks along the lower right edge of the screen. '
        'The battery needs replacement. The customer agreed to the inspected offer.',
    proposedPrice: 380,
    estimatedPrice: 620,
    proofImageUrl: 'demo://typography-only',
    offerStatus: 'accepted',
    processRating: 5,
    collectorRating: 4,
    ratingComment:
        'Clear explanation of the inspection findings and final price.',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget typographyInspection(TypographyReviewStore store) =>
    OnsiteInspectionPage(
      job: collection.jobWithStatus('arrived'),
      store: store,
      chooseProof: () async => Uint8List(0),
    );

Widget typographyApp(
  Widget page, {
  required bool dark,
  required double scale,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: dark ? AppTheme.dark : AppTheme.light,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: page,
);

void main() {
  for (final dark in [false, true]) {
    for (final scale in [1.0, 1.6]) {
      testWidgets(
        'inspection errors clear and stay separate dark=$dark scale=$scale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(360, 900);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final store = fixture.PriceInspectionStore();
          await tester.pumpWidget(
            typographyApp(
              OnsiteInspectionPage(
                job: collection.jobWithStatus('arrived'),
                store: store,
                chooseProof: () async => fixture.onsitePhoto,
                photoAnalyzer: fixture.InspectionAnalyzer(),
              ),
              dark: dark,
              scale: scale,
            ),
          );
          await tester.pumpAndSettle();
          await fixture.fillInspection(tester);
          await fixture.inspectionTap(tester, find.text('Add screen photo'));
          await fixture.inspectionTap(
            tester,
            find.text('Estimate buyback price'),
          );
          final report = find.byKey(const Key('inspection-report'));
          final price = find.byKey(const Key('inspection-price'));
          await tester.ensureVisible(report);
          expect(find.text('Additional findings (optional)'), findsOneWidget);
          await tester.enterText(report, 'Tiny mark');
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextFormField>(report).controller!.text,
            'Tiny mark',
          );
          final helperBottom = tester
              .getBottomLeft(
                find.text('Add anything the checks above do not cover.'),
              )
              .dy;
          final priceLabelTop = tester
              .getTopLeft(find.text('Final buyback offer (RM)'))
              .dy;
          expect(priceLabelTop - helperBottom, greaterThanOrEqualTo(8));
          await tester.ensureVisible(price);
          await tester.enterText(price, '0');
          await tester.pumpAndSettle();
          expect(
            find.text('Enter an amount above RM 0, with up to 2 decimals.'),
            findsOneWidget,
          );
          await tester.enterText(price, '380');
          await tester.pumpAndSettle();
          expect(
            find.text('Enter an amount above RM 0, with up to 2 decimals.'),
            findsNothing,
          );
          expect(store.submissions, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'saved review shows stars and readable comments dark=$dark scale=$scale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 900);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          await tester.pumpWidget(
            typographyApp(
              CollectionReviewPage(
                bookingId: 'typography-review',
                store: TypographyReviewStore(),
              ),
              dark: dark,
              scale: scale,
            ),
          );
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(find.text('Process rating'), 250);
          await tester.ensureVisible(find.text('Your comments'));
          expect(find.byType(CollectionRating), findsNWidgets(2));
          expect(find.byIcon(AppIcons.starSolid), findsNWidgets(9));
          expect(find.byIcon(AppIcons.star), findsOneWidget);
          expect(find.text('5/5'), findsOneWidget);
          expect(find.text('4/5'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
