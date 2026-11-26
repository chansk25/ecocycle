import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/onsite_collection_data.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/screens/collector/home_collection_collector_page.dart';
import 'package:ecocycle/src/screens/customer/collection_review_page.dart';
import 'package:ecocycle/src/services/onsite_collection_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'home_collection_test.dart' as jobs;
import 'onsite_appraisal_flow_test.dart' as inspection;
import 'support/notice_helpers.dart';

class DelayedPosition extends jobs.FakePositionSource {
  final result = Completer<PositionSample>();
  @override
  Future<PositionSample> current() {
    currentCalls++;
    return result.future;
  }

  Future<void> finish() async => result.complete(await super.current());
}

class ApprovalReviewStore extends inspection.PriceInspectionStore
    implements InspectionPriceReviewStore {
  String status = 'pending_admin';
  final decisions = <String>[];
  String? error;
  @override
  CollectionReview get review => CollectionReview(
    bookingId: 'b',
    bookingStatus: 'arrived',
    deviceName: 'QA Phone 256GB',
    conditionAnswers: inspection.onsiteAnswers,
    inspectionReport:
        'The saved physical inspection and photo remain available.',
    proposedPrice: 1200,
    proofImageUrl: 'demo://fixture',
    offerStatus: status,
    recommendedPrice: 1000,
    quoteVersion: 3,
    priceReviewStatus: status == 'revision_required' ? 'rejected' : 'pending',
    priceReviewNote: status == 'revision_required'
        ? 'Please correct the accessory value.'
        : null,
  );
  @override
  Future<void> reviewPrice(
    String bookingId,
    int version, {
    required bool approve,
    String? note,
  }) async {
    if (error != null) throw Exception(error);
    decisions.add('$bookingId:$version:$approve:$note');
    status = approve ? 'pending_customer' : 'revision_required';
  }

  @override
  Future<void> revisePrice(
    String bookingId,
    int version,
    double price,
    String reason,
  ) async {
    if (error != null) throw Exception(error);
    decisions.add('$bookingId:$version:$price:$reason');
    status = 'pending_admin';
  }
}

void main() {
  for (final cancel in [true, false]) {
    testWidgets(
      'journey ${cancel ? 'cancellation' : 'timeout'} ignores a late GPS fix and prevents duplicate starts',
      (t) async {
        final source = DelayedPosition();
        final store = jobs.FakeCollectionStore(jobs.jobWithStatus('assigned'));
        addTearDown(source.updatesController.close);
        Widget page(int view) => MaterialApp(
          home: Scaffold(
            body: HomeCollectionCollectorPage(
              view: view,
              store: store,
              positionSource: source,
              trackingStore: jobs.FakeTrackingStore(),
            ),
          ),
        );
        await t.pumpWidget(page(0));
        await t.pumpAndSettle();
        await inspection.inspectionTap(t, find.text('Start journey'));
        expect(find.textContaining('Getting your location'), findsOneWidget);
        expect(source.currentCalls, 1);
        expect(store.calls, isEmpty);
        final button = t.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Start journey'),
        );
        expect(button.onPressed, isNull);
        // Same State is retained when switching between Tasks and Route.
        await t.pumpWidget(page(1));
        await t.pump(const Duration(milliseconds: 400));
        expect(find.textContaining('Getting your location'), findsOneWidget);
        if (cancel) {
          await t.ensureVisible(find.text('Cancel location wait'));
          await t.tap(find.text('Cancel location wait'));
          await t.pump();
        } else {
          await t.pump(const Duration(seconds: 31));
          await t.pump(const Duration(milliseconds: 400));
          expect(find.textContaining('Location timed out'), findsOneWidget);
          await dismissNotice(t);
        }
        await source.finish();
        await t.pumpAndSettle();
        expect(store.calls, isEmpty);
        expect(find.textContaining('Getting your location'), findsNothing);
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final dark in [false, true]) {
    for (final status in ['pending_admin', 'revision_required']) {
      testWidgets(
        'customer cannot accept/rate an unapproved offer $status dark=$dark',
        (t) async {
          final store = ApprovalReviewStore()..status = status;
          await t.pumpWidget(
            MaterialApp(
              theme: dark ? AppTheme.dark : AppTheme.light,
              home: CollectionReviewPage(bookingId: 'b', store: store),
            ),
          );
          await t.pumpAndSettle();
          expect(find.text('Inspection price under review'), findsOneWidget);
          expect(find.text('Confirm collection at this price'), findsNothing);
          expect(find.text('Submit ratings'), findsNothing);
          expect(find.textContaining('1200'), findsNothing);
        },
      );
    }
  }

  testWidgets(
    'admin decision binds quote version; rejection needs a correction',
    (t) async {
      final store = ApprovalReviewStore();
      await t.pumpWidget(
        MaterialApp(
          home: CollectionReviewPage(
            bookingId: 'b',
            store: store,
            staffView: true,
            canApprovePrice: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      await inspection.inspectionTap(t, find.text('Return for price revision'));
      await t.tap(find.text('Return to collector'));
      await t.pumpAndSettle();
      expect(find.text('Explain in at least 10 characters.'), findsOneWidget);
      expect(store.decisions, isEmpty);
      await t.enterText(
        find.byType(TextFormField),
        'Please correct the accessory value.',
      );
      await t.tap(find.text('Return to collector'));
      await t.pumpAndSettle();
      expect(store.decisions.single, contains('b:3:false:Please correct'));
      expect(find.text('Price revision requested'), findsWidgets);
    },
  );

  testWidgets(
    'collector revision retains edits after request failure and sends saved version',
    (t) async {
      final store = ApprovalReviewStore()
        ..status = 'revision_required'
        ..error = 'Connection failed';
      await t.pumpWidget(
        MaterialApp(
          home: CollectionReviewPage(
            bookingId: 'b',
            store: store,
            staffView: true,
            canRevisePrice: true,
          ),
        ),
      );
      await t.pumpAndSettle();
      await inspection.inspectionTap(t, find.text('Revise price and resubmit'));
      expect(
        t
            .widget<TextFormField>(find.byType(TextFormField).first)
            .controller!
            .text,
        '1200.00',
      );
      await t.enterText(find.byType(TextFormField).first, '1150');
      await t.enterText(
        find.byType(TextFormField).last,
        'Updated after the accessory inspection.',
      );
      await t.tap(find.text('Resubmit price'));
      await t.pumpAndSettle();
      expect(
        t
            .widget<TextFormField>(find.byType(TextFormField).first)
            .controller!
            .text,
        '1150',
      );
      expect(store.decisions, isEmpty);
      store.error = null;
      await t.tap(find.text('Resubmit price'));
      await t.pumpAndSettle();
      expect(store.decisions.single, contains('b:3:1150.0:Updated'));
      await t.scrollUntilVisible(
        find.text('The saved physical inspection and photo remain available.'),
        300,
      );
      expect(
        find.text('The saved physical inspection and photo remain available.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'an incomplete inspection keeps the offer disabled and preserves entered findings',
    (t) async {
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final store = inspection.PriceInspectionStore();
      await inspection.mountInspection(t, store);
      await t.enterText(
        find.byKey(const Key('inspection-report')),
        'These inspection findings should remain after validation.',
      );
      final submit = find.widgetWithText(
        FilledButton,
        'Send offer to customer',
      );
      expect(t.widget<FilledButton>(submit).onPressed, isNull);
      expect(
        find.textContaining('estimate the price to send an offer'),
        findsOneWidget,
      );
      expect(
        t
            .widget<TextFormField>(find.byKey(const Key('inspection-report')))
            .controller!
            .text,
        'These inspection findings should remain after validation.',
      );
      expect(store.submissions, isEmpty);
    },
  );

  testWidgets(
    'oversize manual amount clearly changes submission to administrator approval',
    (t) async {
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await inspection.mountInspection(t, inspection.PriceInspectionStore());
      await inspection.fillInspection(t);
      await inspection.inspectionTap(t, find.text('Add screen photo'));
      await inspection.inspectionTap(t, find.text('Estimate buyback price'));
      await t.enterText(find.byKey(const Key('inspection-price')), '1100.01');
      await t.pumpAndSettle();
      expect(find.text('Submit for admin approval'), findsOneWidget);
      await t.enterText(find.byKey(const Key('inspection-price')), '1100');
      await t.pumpAndSettle();
      expect(find.text('Send offer to customer'), findsOneWidget);
    },
  );
}
