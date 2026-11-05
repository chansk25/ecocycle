import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets('Compact dialog close cancels without confirming: dark=$dark', (
      tester,
    ) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? AppTheme.dark : AppTheme.light,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showEcoDialog<bool>(
                    context: context,
                    builder: (ctx) => EcoDialog(
                      title: const Text('Confirm action?'),
                      content: const Text('This action needs confirmation.'),
                      cancelAction: TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancel'),
                      ),
                      actions: [
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Confirm'),
                        ),
                      ],
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Cancel'), findsNothing);
      expect(
        tester.getCenter(find.byTooltip('Close dialog')).dx,
        greaterThan(tester.getCenter(find.text('Confirm action?')).dx),
      );
      await tester.tap(find.byTooltip('Close dialog'));
      await tester.pumpAndSettle();
      expect(result, false);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets(
      'Form actions stack primary then cancel on small screens: dark=$dark',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.dark : AppTheme.light,
            home: Scaffold(
              body: EcoDialog(
                form: true,
                title: const Text('Publish product'),
                content: const SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        decoration: InputDecoration(labelText: 'Product name'),
                      ),
                    ],
                  ),
                ),
                actions: [
                  FilledButton(onPressed: () {}, child: const Text('Publish')),
                ],
                cancelAction: TextButton(
                  onPressed: () {},
                  child: const Text('Cancel'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final primary = tester.getRect(
          find.widgetWithText(FilledButton, 'Publish'),
        );
        final cancel = tester.getRect(find.byKey(const Key('dialog-cancel')));
        expect(cancel.top, greaterThan(primary.bottom));
        expect(cancel.left, primary.left);
        expect(cancel.width, primary.width);
        expect(find.byTooltip('Close dialog'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
