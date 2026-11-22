import 'dart:async';
import 'package:ecocycle/src/widgets/logout_confirmation.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> open(
    WidgetTester tester,
    Future<void> Function() action, {
    bool duplicate = false,
    bool dark = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                unawaited(confirmEcoLogout(context, onConfirmed: action));
                if (duplicate) {
                  unawaited(confirmEcoLogout(context, onConfirmed: action));
                }
              },
              child: const Text('Log out'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
  }

  testWidgets('Cancel preserves the session and does not run logout cleanup', (
    tester,
  ) async {
    var calls = 0;
    await open(tester, () async {
      calls++;
    });
    expect(find.text('Log out?'), findsOneWidget);
    expect(find.text('EcoCycle account'), findsOneWidget);
    expect(calls, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.text('Log out?'), findsNothing);
  });
  testWidgets(
    'one confirmation runs logout once and suppresses repeated requests until it finishes',
    (tester) async {
      var calls = 0;
      final finished = Completer<void>();
      await open(tester, () async {
        calls++;
        await finished.future;
      }, duplicate: true);
      expect(find.text('Confirm logout'), findsOneWidget);
      expect(calls, 0);
      await tester.tap(find.text('Confirm logout'));
      await tester.pumpAndSettle();
      expect(calls, 1);
      await tester.tap(find.text('Log out'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm logout'), findsNothing);
      expect(calls, 1);
      finished.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log out'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm logout'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'logout confirmation fits a narrow dark screen with enlarged text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.5)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => confirmEcoLogout(
                  context,
                  onConfirmed: () async {
                    calls++;
                  },
                ),
                child: const Text('Log out'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Log out'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm logout'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls, 0);
    },
  );
}
