// Writes the exact pixels the app would feed the screen model, so the
// training-side evaluation can score them and confirm that the app's image
// preparation gives the same results as the Python pipeline.
//
//   dart run tool/qa/screen_model_preprocess_dump.dart <list.txt> <out-dir>
//
// <list.txt> holds one image path per line. Each output file is 384*384*3
// raw RGB bytes, named by line number.
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

void main(List<String> args) {
  final paths = File(args[0]).readAsLinesSync().where((l) => l.isNotEmpty);
  final out = Directory(args[1])..createSync(recursive: true);
  var index = 0;
  for (final path in paths) {
    final source = img.decodeImage(File(path).readAsBytesSync())!;
    // Keep in step with _inferPhoto in screen_photo_analyzer_native.dart.
    final sized = img.copyResize(
      img.bakeOrientation(source),
      width: 384,
      height: 384,
      interpolation: img.Interpolation.average,
    );
    final bytes = Uint8List(384 * 384 * 3);
    var offset = 0;
    for (final pixel in sized) {
      bytes[offset++] = pixel.r.toInt();
      bytes[offset++] = pixel.g.toInt();
      bytes[offset++] = pixel.b.toInt();
    }
    File('${out.path}/${index++}.rgb').writeAsBytesSync(bytes);
  }
  stdout.writeln('wrote $index files');
}
