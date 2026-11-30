import 'support/notice_helpers.dart';
import 'dart:typed_data';

import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/models/onsite_collection_data.dart';
import 'package:ecocycle/src/screens/customer/collection_review_page.dart';
import 'package:ecocycle/src/services/onsite_collection_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeOnsiteStore implements OnsiteCollectionStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  CollectionReview review = const CollectionReview(
    bookingId: 'booking-1',
    bookingStatus: 'awaiting_customer',
    deviceName: 'Apple iPhone 16 256GB',
    conditionAnswers: {
      'unlocked': true,
      'screen_condition': 'minor_scratches',
      'body_condition': 'flawless',
      'battery': 'healthy',
      'biometric_ok': true,
      'core_functions_ok': true,
      'cameras_ok': true,
      'issues': <String>[],
    },
    inspectionReport: 'Screen has light scratches; all functions pass.',
    proposedPrice: 620,
    proofImageUrl: 'proof.jpg',
    offerStatus: 'pending_customer',
    collectorName: 'Collector A',
    estimatedPrice: 680,
  );
  int submitCount = 0;

  @override
  Future<CollectionReview?> loadReview(String bookingId) async => review;

  @override
  Future<void> respond(
    String bookingId, {
    required bool accept,
    String? reason,
  }) async {
    review = CollectionReview(
      bookingId: review.bookingId,
      bookingStatus: accept ? 'completed' : 'cancelled',
      deviceName: review.deviceName,
      conditionAnswers: review.conditionAnswers,
      inspectionReport: review.inspectionReport,
      proposedPrice: review.proposedPrice,
      proofImageUrl: review.proofImageUrl,
      offerStatus: accept ? 'accepted' : 'declined',
      declineReason: reason,
    );
  }

  @override
  Future<void> rate(
    String bookingId, {
    required int processRating,
    required int collectorRating,
    String? comment,
  }) async {
    submitCount++;
    review = CollectionReview(
      bookingId: review.bookingId,
      bookingStatus: review.bookingStatus,
      deviceName: review.deviceName,
      conditionAnswers: review.conditionAnswers,
      inspectionReport: review.inspectionReport,
      proposedPrice: review.proposedPrice,
      proofImageUrl: review.proofImageUrl,
      offerStatus: review.offerStatus,
      processRating: processRating,
      collectorRating: collectorRating,
      ratingComment: comment,
    );
  }

  @override
  Future<String> signedProofUrl(String path) async =>
      'https://invalid.test/proof';

  @override
  Future<void> submitInspection(OnsiteInspectionSubmission submission) async {}
}

class _CashHandoverStore extends _FakeOnsiteStore {
  bool paid = false;
  bool confirmed = false;
  @override
  Future<void> confirmCashReceived(String bookingId) async {
    confirmed = true;
  }

  @override
  Future<CollectionReview?> loadReview(String bookingId) async =>
      CollectionReview.fromMap({
        'booking_id': bookingId,
        'booking_status': confirmed ? 'completed' : 'awaiting_customer',
        'offer_status': 'accepted',
        'payout_method': 'cash',
        'payout_status': paid ? 'paid' : 'pending',
        'proposed_price': 620,
        'cash_received': confirmed,
        'proof_image_url': 'demo://cash-test',
      });
}

void main() {
  test('On-site report uses every guided estimate condition field', () {
    final draft = OnsiteInspectionSubmission(
      taskId: 'task-1',
      answers: const AppraisalAnswers(
        unlocked: true,
        screenCondition: 'cracked',
        bodyCondition: 'dented',
        battery: 'weak',
        biometricOk: false,
        coreFunctionsOk: true,
        camerasOk: false,
        issues: ['liquid_damage'],
      ),
      report: 'The screen is cracked and needs repair.',
      proposedPrice: 180,
      proofJpeg: Uint8List.fromList([1, 2, 3]),
      dataRemoval: 'reset_at_facility',
    );
    expect(
      draft.conditionAnswers.keys,
      containsAll([
        'unlocked',
        'screen_condition',
        'body_condition',
        'battery',
        'biometric_ok',
        'core_functions_ok',
        'cameras_ok',
        'issues',
        'data_removal',
      ]),
    );
    expect(draft.conditionAnswers['issues'], ['liquid_damage']);
    expect(draft.conditionAnswers['data_removal'], 'reset_at_facility');
  });

  testWidgets('Customer accepts inspected offer then rates both dimensions', (
    tester,
  ) async {
    final fake = _FakeOnsiteStore();
    await tester.binding.setSurfaceSize(const Size(390, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: CollectionReviewPage(bookingId: 'booking-1', store: fake),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('RM 620.00'), findsOneWidget);
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.text('Confirm collection at this price'),
      250,
    );
    await tapAfterNotice(tester, find.text('Confirm collection at this price'));
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('Accept offer'));
    await tester.pumpAndSettle();
    expect(fake.review.offerStatus, 'accepted');

    await tester.ensureVisible(find.byTooltip('Collection process: 5 stars'));
    await tapAfterNotice(tester, find.byTooltip('Collection process: 5 stars'));
    await tester.ensureVisible(find.byTooltip('Collector: 4 stars'));
    await tapAfterNotice(tester, find.byTooltip('Collector: 4 stars'));
    await tester.ensureVisible(find.text('Submit ratings'));
    await tapAfterNotice(tester, find.text('Submit ratings').first);
    await tester.pumpAndSettle();
    expect(fake.submitCount, 1);
    expect(fake.review.processRating, 5);
    expect(fake.review.collectorRating, 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cash handover exposes ratings only after customer confirms received cash',
    (tester) async {
      final fake = _CashHandoverStore();
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: CollectionReviewPage(bookingId: 'booking-1', store: fake),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Refresh payment status'), 250);
      expect(find.text('Rate your visit'), findsNothing);
      expect(find.text('Cash received · Complete collection'), findsNothing);
      fake.paid = true;
      await tester.tap(find.text('Refresh payment status'));
      await tester.pumpAndSettle();
      expect(find.text('Rate your visit'), findsNothing);
      await tester.ensureVisible(
        find.text('Cash received · Complete collection'),
      );
      await tester.tap(find.text('Cash received · Complete collection'));
      await tester.pumpAndSettle();
      expect(fake.confirmed, false);
      await tester.tap(find.text('I received the cash'));
      await tester.pumpAndSettle();
      expect(fake.confirmed, true);
      expect(find.text('Rate your visit'), findsOneWidget);
    },
  );
  testWidgets('Customer can decline with a recorded reason without a sale', (
    tester,
  ) async {
    final fake = _FakeOnsiteStore();
    await tester.binding.setSurfaceSize(const Size(390, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: CollectionReviewPage(bookingId: 'booking-1', store: fake),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Decline offer'),
      320,
      scrollable: find.byType(Scrollable).first,
    );
    // The list builds the button just past the viewport edge; bring it fully
    // on screen before tapping.
    await tester.ensureVisible(find.text('Decline offer'));
    await tester.pumpAndSettle();
    await tapAfterNotice(tester, find.text('Decline offer'));
    await tester.pumpAndSettle();
    await enterAfterNotice(
      tester,
      find.byType(TextField).last,
      'The inspected amount is lower than expected.',
    );
    await tapAfterNotice(tester, find.text('Decline offer').last);
    await tester.pumpAndSettle();
    expect(fake.review.bookingStatus, 'cancelled');
    expect(fake.review.offerStatus, 'declined');
    expect(fake.review.declineReason, contains('lower than expected'));
    expect(fake.review.proposedPrice, 620);
    expect(tester.takeException(), isNull);
  });
}
