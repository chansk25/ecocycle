import 'package:ecocycle/src/services/screen_photo_quality.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('localized reflection is distinguishable from a thin bright line', () {
    final frame = img.Image(width: 224, height: 224);
    img.fill(frame, color: img.ColorRgb8(40, 40, 40));
    img.drawLine(
      frame,
      x1: 40,
      y1: 40,
      x2: 150,
      y2: 150,
      color: img.ColorRgb8(250, 250, 250),
    );
    expect(hasScreenGlare(frame), isFalse);
    img.fillCircle(
      frame,
      x: 60,
      y: 140,
      radius: 10,
      color: img.ColorRgb8(160, 160, 160),
    );
    img.fillCircle(
      frame,
      x: 60,
      y: 140,
      radius: 4,
      color: img.ColorRgb8(250, 250, 250),
    );
    expect(hasScreenGlare(frame), isTrue);
  });
}
