import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/screens/customer/dispose_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/smart_bin_fixtures.dart';

class _ClosedLocationStore extends MemoryDisposalStore {
  _ClosedLocationStore() : super(DateTime.now().toUtc());
  @override
  Future<List<DisposalBin>> bins() async {
    final row = binRow(time);
    row['status'] = 'unavailable';
    return [DisposalBin.fromMap(row)];
  }
}

void main() {
  testWidgets('disabled bin shows unavailable and hides fill level', (
    tester,
  ) async {
    final store = _ClosedLocationStore();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await store.close();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: DisposePage(store: store)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SB-JHR-001 · Community Hall').last);
    await tester.pumpAndSettle();
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('Normal'), findsNothing);
    expect(find.text('40%'), findsNothing);
  });
}
