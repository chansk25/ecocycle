import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const longAddress =
    '33 Jalan S/J 12, Taman Setia Jaya, 83000 Batu Pahat, Johor, Malaysia';
const longExplanation =
    'The customer cancelled before inspection. Please contact the customer '
    'to arrange a suitable collection time. No device was handed over and '
    'no payment was made during this visit.';

void main() {
  for (final dark in [false, true]) {
    for (final width in [320.0, 430.0, 900.0]) {
      for (final scale in [1.0, 1.8]) {
        testWidgets('details readable: dark=$dark width=$width scale=$scale', (
          tester,
        ) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 1800);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            MaterialApp(
              theme: dark ? AppTheme.dark : AppTheme.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const Scaffold(
                body: SingleChildScrollView(
                  padding: EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ScreenTitle(
                        title: 'Assigned pickups',
                        subtitle: 'Collection progress',
                        trailing: SizedBox(
                          key: ValueKey('title-actions'),
                          width: 132,
                          height: 44,
                        ),
                      ),
                      InfoRow(label: 'Storage', value: '128GB'),
                      InfoRow(label: 'Battery health', value: '88%'),
                      InfoRow(label: 'Listed', value: '18 Oct 2026'),
                      InfoRow(label: 'Pickup address', value: longAddress),
                      InfoRow(
                        label: 'Your explanation',
                        value: longExplanation,
                      ),
                      InfoRow(
                        label: 'Reference',
                        value: 'CHECKOUT-ABCDEFGHIJKLMN01234567890123456789',
                      ),
                      AmountRow(label: 'Subtotal', value: 'RM 699.00'),
                      AmountRow(label: 'Shipping', value: 'RM 0.00'),
                      AmountRow(
                        label: 'Total',
                        value: 'RM 699.00',
                        emphasized: true,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final heading = tester.getRect(find.text('Assigned pickups'));
          final subtitle = tester.getRect(find.text('Collection progress'));
          final actions = tester.getRect(
            find.byKey(const ValueKey('title-actions')),
          );
          expect(actions.left, greaterThan(heading.right));
          expect(actions.center.dy, closeTo(heading.center.dy, 1));
          expect(actions.right, closeTo(width - 20, 1));
          expect(subtitle.top, greaterThan(actions.bottom));
          expect(subtitle.left, heading.left);
          // Values of different lengths share the same reading edge.
          final firstValue = tester.getTopLeft(find.text('128GB'));
          expect(tester.getTopLeft(find.text('88%')).dx, firstValue.dx);
          expect(tester.getTopLeft(find.text('18 Oct 2026')).dx, firstValue.dx);
          for (final pair in [
            ('Pickup address', longAddress),
            ('Your explanation', longExplanation),
          ]) {
            final label = tester.getRect(find.text(pair.$1));
            final value = tester.getRect(find.text(pair.$2));
            expect(value.left, firstValue.dx);
            if (width == 900 && scale == 1) {
              expect(value.left, greaterThan(label.right));
              expect(value.top, label.top);
            } else {
              expect(value.left, label.left);
              expect(value.top, greaterThan(label.bottom));
            }
            expect(value.right, lessThanOrEqualTo(width - 20));
            expect(tester.widget<Text>(find.text(pair.$2)).maxLines, isNull);
          }
          final totals = find.descendant(
            of: find.byType(AmountRow),
            matching: find.textContaining('RM '),
          );
          final trailingEdges = [
            for (final element in totals.evaluate())
              tester.getRect(find.byWidget(element.widget)).right,
          ];
          expect(
            trailingEdges.every((edge) => (edge - (width - 20)).abs() < 1),
            isTrue,
          );
        });
      }
    }
  }

  testWidgets('unexpected long field uses full width without clipping', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: InfoRow(label: 'Review', value: longExplanation),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text(longExplanation)).dx,
      tester.getTopLeft(find.text('Review')).dx,
    );
    expect(
      tester.getTopLeft(find.text(longExplanation)).dy,
      greaterThan(tester.getBottomLeft(find.text('Review')).dy),
    );
  });
}
