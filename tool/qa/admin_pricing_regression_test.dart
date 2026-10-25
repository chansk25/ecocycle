import 'package:ecocycle/src/screens/admin/admin_pricing_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/admin_operations_test.dart' show FakeAdminStore, pumpPage;

void main() {
  testWidgets('saving a valid pricing factor never queues an error after success',
      (tester) async {
    final store = FakeAdminStore();
    await pumpPage(tester, AdminPricingPage(store: store));
    await tester.tap(find.byKey(const ValueKey('rule-battery=weak')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('factor-field')), '0.74');
    await tester.tap(find.byKey(const Key('save-factor')));
    await tester.pumpAndSettle();
    expect(store.calls, ['factor:battery=weak:0.74']);
    // The success snackbar hides a second, queued snackbar for four seconds.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(
      find.text('Something went wrong. Check your connection and try again.'),
      findsNothing,
      reason: 'A committed pricing change must not display a later failure.',
    );
  });
}
