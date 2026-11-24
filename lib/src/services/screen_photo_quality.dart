import 'package:image/image.dart' as img;

/// Checks the model's 224 x 224 RGB input for a compact, washed-out reflection
/// surrounded by darker glass. Use this only to withhold a positive crack hint.
bool hasScreenGlare(img.Image image) {
  final marginX = image.width ~/ 10;
  final marginY = image.height ~/ 10;
  const radius = 12;
  if (marginX < radius || marginY < radius) return false;
  bool white(img.Pixel pixel, int level) =>
      pixel.r > level && pixel.g > level && pixel.b > level;
  for (var y = marginY; y < image.height - marginY; y++) {
    for (var x = marginX; x < image.width - marginX; x++) {
      if (!white(image.getPixel(x, y), 235)) continue;
      var bright = 0;
      for (var dy = -2; dy <= 2; dy++) {
        for (var dx = -2; dx <= 2; dx++) {
          if (white(image.getPixel(x + dx, y + dy), 223)) bright++;
        }
      }
      if (bright < 12) continue;
      // A flash spot fades through a halo. Sharp white edges on a dark
      // background (including a thin fracture) need not be reflections.
      var halo = 0;
      for (var dy = -6; dy <= 6; dy += 6) {
        for (var dx = -6; dx <= 6; dx += 6) {
          if (dx == 0 && dy == 0) continue;
          final p = image.getPixel(x + dx, y + dy);
          final total = p.r + p.g + p.b;
          if (total > 345 && total < 660) halo++;
        }
      }
      if (halo < 6) continue;
      var dark = 0;
      for (var dy = -radius; dy <= radius; dy += 6) {
        for (var dx = -radius; dx <= radius; dx += 6) {
          if (dy.abs() != radius && dx.abs() != radius) continue;
          final p = image.getPixel(x + dx, y + dy);
          if (p.r + p.g + p.b < 315) dark++;
        }
      }
      if (dark >= 10) return true;
    }
  }
  return false;
}
