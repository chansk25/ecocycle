import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:ecocycle/src/widgets/appraisal_photo_guidance.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, {bool dark = false, double textScale = 1}) =>
    MaterialApp(
      theme: dark ? AppTheme.dark : AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [child, const Text('After guidance')],
          ),
        ),
      ),
    );

void _mobileSize(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 568);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Finder _illustrations() => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.image == true,
);

void main() {
  testWidgets('all guides start compact and expand independently', (
    tester,
  ) async {
    _mobileSize(tester);
    await tester.pumpWidget(
      _host(
        const Column(
          children: [
            ScreenConditionGuide(),
            BodyConditionGuide(),
            AppraisalPhotoGuide(),
          ],
        ),
      ),
    );
    expect(_illustrations(), findsNothing);
    expect(find.text('After guidance').hitTestable(), findsOneWidget);

    for (final (title, exampleCount) in [
      ('Screen condition examples', 5),
      ('Body condition examples', 5),
      ('Photo guidance', 1),
    ]) {
      await tester.ensureVisible(find.text(title));
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(_illustrations(), findsNWidgets(exampleCount));
      expect(find.text('Illustration only'), findsNWidgets(exampleCount));
      await tester.ensureVisible(find.text('After guidance'));
      await tester.pumpAndSettle();
      expect(find.text('After guidance').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text(title));
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(_illustrations(), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  for (final (guide, surface, labels) in [
    (
      const ScreenConditionGuide(initiallyExpanded: true),
      'Screen',
      [
        'Flawless',
        'Light scratches',
        'Heavy scratches',
        'Cracked',
        'Not working',
      ],
    ),
    (
      const BodyConditionGuide(initiallyExpanded: true),
      'Back and frame',
      ['Flawless', 'Light scratches', 'Heavy scratches', 'Dented', 'Cracked'],
    ),
  ]) {
    testWidgets('$surface examples have descriptive image semantics', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        _mobileSize(tester);
        await tester.pumpWidget(_host(guide));
        for (final label in labels) {
          expect(find.text(label), findsOneWidget);
          final illustration = find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                (widget.properties.label?.startsWith(
                      'Illustration only. $surface: $label.',
                    ) ??
                    false),
          );
          await tester.ensureVisible(illustration);
          await tester.pumpAndSettle();
          final node = tester.getSemantics(illustration);
          expect(node.flagsCollection.isImage, isTrue);
          expect(node.flagsCollection.isButton, isFalse);
        }
        expect(find.byType(ChoiceChip), findsNothing);
        expect(find.byType(Image), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });
  }

  testWidgets(
    'capture advice covers framing, source choices and safe handling',
    (tester) async {
      await tester.pumpWidget(
        _host(const AppraisalPhotoGuide(initiallyExpanded: true)),
      );
      expect(
        find.textContaining('entire screen and all four corners'),
        findsOneWidget,
      );
      expect(find.textContaining('space around every edge'), findsOneWidget);
      expect(
        find.textContaining('Avoid flash and direct glare'),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'If safe, turn the screen off to hide patterned wallpaper',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining(
          'A photo cannot confirm intact glass or display function',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('camera or choose one from your gallery'),
        findsOneWidget,
      );
      expect(
        find.textContaining('photograph it with another device'),
        findsOneWidget,
      );
      expect(find.textContaining('Never remove damaged glass'), findsOneWidget);
      expect(
        find.textContaining(
          'Do not power on, charge or handle the phone if unsafe',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('The screen can stay off'), findsOneWidget);
      expect(find.textContaining('Skip the photo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [false, true]) {
    for (final scale in [1.0, 2.0, 3.0]) {
      testWidgets('guides scroll on mobile: dark=$dark textScale=$scale', (
        tester,
      ) async {
        _mobileSize(tester);
        await tester.pumpWidget(
          _host(
            const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenConditionGuide(initiallyExpanded: true),
                BodyConditionGuide(initiallyExpanded: true),
                AppraisalPhotoGuide(initiallyExpanded: true),
              ],
            ),
            dark: dark,
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final label in [
          'Not working',
          'Dented',
          'Use camera or gallery',
          'After guidance',
        ]) {
          await tester.ensureVisible(find.text(label));
          await tester.pumpAndSettle();
          expect(find.text(label).hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        for (final element in find.byType(Text).evaluate()) {
          final text = element.widget as Text;
          final rect = tester.getRect(find.byWidget(text));
          expect(rect.left, greaterThanOrEqualTo(20));
          expect(rect.right, lessThanOrEqualTo(300));
          expect(text.maxLines, isNull);
        }
      });
    }

    testWidgets('guides fit a scrollable EcoDialog: dark=$dark', (
      tester,
    ) async {
      _mobileSize(tester);
      await tester.pumpWidget(
        _host(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showEcoDialog<void>(
                context: context,
                builder: (_) => const EcoDialog(
                  scrollable: true,
                  title: Text('Condition help'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ScreenConditionGuide(initiallyExpanded: true),
                      BodyConditionGuide(initiallyExpanded: true),
                      AppraisalPhotoGuide(initiallyExpanded: true),
                    ],
                  ),
                ),
              ),
              child: const Text('Open guide'),
            ),
          ),
          dark: dark,
          textScale: 2,
        ),
      );
      await tester.tap(find.text('Open guide'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Use camera or gallery'));
      await tester.pumpAndSettle();
      expect(find.text('Use camera or gallery').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Close dialog'));
      await tester.tap(find.byTooltip('Close dialog'));
      await tester.pumpAndSettle();
      expect(find.byType(EcoDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('illustrations repaint when the theme changes', (tester) async {
    const guide = ScreenConditionGuide(initiallyExpanded: true);
    await tester.pumpWidget(_host(guide));
    final pictures = find.descendant(
      of: _illustrations(),
      matching: find.byType(CustomPaint),
    );
    final lightPainters = tester
        .widgetList<CustomPaint>(pictures)
        .map((w) => w.painter!)
        .toList();
    expect(lightPainters, hasLength(5));
    await tester.pumpWidget(_host(guide, dark: true));
    await tester.pumpAndSettle();
    final darkPainters = tester
        .widgetList<CustomPaint>(pictures)
        .map((w) => w.painter!)
        .toList();
    expect(darkPainters, hasLength(5));
    for (var i = 0; i < lightPainters.length; i++) {
      expect(darkPainters[i].shouldRepaint(lightPainters[i]), isTrue);
    }
    expect(tester.takeException(), isNull);
  });
}
