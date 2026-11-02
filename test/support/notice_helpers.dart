import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Acknowledge the new modal feedback before continuing an existing user flow.
/// Confirmation dialogs are intentionally not dismissed by this helper.
Future<void> dismissNotice(WidgetTester tester) async {
  final button = find.byKey(const Key('notice-dismiss'));
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button);
    await tester.pumpAndSettle();
  }
}

Future<void> tapAfterNotice(WidgetTester tester, Finder target) async {
  await dismissNotice(tester);
  await tester.tap(target);
}

Future<void> enterAfterNotice(
  WidgetTester tester,
  Finder target,
  String text,
) async {
  await dismissNotice(tester);
  await tester.enterText(target, text);
}
