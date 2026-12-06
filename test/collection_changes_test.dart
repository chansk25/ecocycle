import 'dart:async';

import 'package:ecocycle/src/models/buyback_payment.dart';
import 'package:ecocycle/src/screens/admin/home_collection_admin_page.dart';
import 'package:ecocycle/src/services/home_collection_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_collection_test.dart' as hc;

void main() {
  test(
    'the collector list reloads when the task or the offer changes',
    () async {
      final tasks = StreamController<Object?>();
      final offers = StreamController<Object?>();
      var events = 0;
      Object? failure;
      var closed = false;
      final sub = eitherChanges(tasks.stream, offers.stream).listen(
        (_) => events++,
        onError: (Object error) => failure = error,
        onDone: () => closed = true,
      );
      tasks.add(1);
      offers.add(1);
      await pumpEventQueue();
      expect(events, 2);

      // The offer stream only speeds up a refresh, so its failure is not shown.
      offers.addError(StateError('realtime unavailable'));
      await pumpEventQueue();
      expect(failure, isNull);

      tasks.addError(StateError('signed out'));
      await pumpEventQueue();
      expect(failure, isA<StateError>());

      await tasks.close();
      await pumpEventQueue();
      expect(closed, isTrue);
      await sub.cancel();
      await offers.close();
    },
  );

  test('a cancelled booking is not shown as awaiting an offer', () {
    BuybackPayment payout(String status, [num? amount]) =>
        BuybackPayment({'status': status, 'amount': amount});
    expect(payout('cancelled').amountLabel, 'Booking cancelled');
    expect(payout('pending').amountLabel, 'Awaiting final offer');
    expect(payout('paid', 38).amountLabel, 'RM 38.00');
  });

  testWidgets('admin reads the comment a customer left with the ratings', (
    tester,
  ) async {
    final job = hc.serviceJob(
      'completed',
      extra: {
        'process_rating': 5,
        'collector_rating': 4,
        'rating_comment': 'Quick visit, price explained clearly.',
      },
    );
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCollectionAdminPage(
            store: hc.FakeCollectionStore(job),
            bookingId: job.bookingId,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Visit 5/5 · Collector 4/5'), findsOneWidget);
    expect(find.text('Customer comment'), findsOneWidget);
    expect(find.text('Quick visit, price explained clearly.'), findsOneWidget);
  });
}
