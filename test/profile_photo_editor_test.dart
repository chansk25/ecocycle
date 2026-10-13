import 'dart:typed_data';

import 'package:ecocycle/src/screens/customer/profile_photo_editor.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets('Cropped avatar is a 512 pixel PNG', (tester) async {
    final source = img.Image(width: 64, height: 64);
    img.fill(source, color: img.ColorRgba8(20, 160, 110, 255));
    final bytes = Uint8List.fromList(img.encodePng(source));
    Uint8List? result;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<Uint8List>(
                    MaterialPageRoute(
                      builder: (_) => ProfilePhotoEditor(imageBytes: bytes),
                    ),
                  );
                },
                child: const Text('Open editor'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open editor'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      final save = find.widgetWithText(FilledButton, 'Use photo');
      if (save.evaluate().isNotEmpty &&
          tester.widget<FilledButton>(save).onPressed != null) {
        break;
      }
    }
    expect(tester.takeException(), isNull);
    final button = find.widgetWithText(FilledButton, 'Use photo');
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    await tester.tap(button);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    for (var i = 0; i < 20 && result == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(result, isNotNull);
    final cropped = img.decodePng(result!);
    expect(cropped, isNotNull);
    expect(cropped!.width, 512);
    expect(cropped.height, 512);
    expect(tester.takeException(), isNull);
  });
}
