import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _style = TextStyle(fontSize: 29);

Future<double> _shownSize(WidgetTester tester, double width) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: const FitHeadline('My schedule', style: _style),
        ),
      ),
    ),
  );
  return tester.widget<Text>(find.text('My schedule')).style!.fontSize!;
}

void main() {
  testWidgets('a title that wraps never cuts a word in the middle', (
    tester,
  ) async {
    // Beside three header buttons the title box is narrower than "schedule".
    final size = await _shownSize(tester, 200);
    expect(size, lessThan(29));

    final word = TextPainter(
      text: TextSpan(
        text: 'schedule',
        style: _style.copyWith(fontSize: size),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    expect(word.width, lessThanOrEqualTo(200));
    word.dispose();
  });

  testWidgets('a title with room keeps its size', (tester) async {
    expect(await _shownSize(tester, 600), 29);
  });
}
