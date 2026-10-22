import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:zxing2/qrcode.dart';

/// The handover QR carries the same 6-digit code the customer can read out,
/// tied to one booking so a code for another pickup is rejected on scan.
/// The server still checks the code and its attempt limit.
const _prefix = 'ecocycle:handover:';

String handoverQrPayload(String bookingId, String code) =>
    '$_prefix$bookingId:$code';

/// The code inside [payload] when it belongs to [bookingId].
/// Throws [FormatException] with a message for the collector otherwise.
String handoverCodeFromQr(String payload, String bookingId) {
  final text = payload.trim();
  if (!text.startsWith(_prefix)) {
    throw const FormatException('This is not an EcoCycle handover QR code.');
  }
  final parts = text.substring(_prefix.length).split(':');
  if (parts.length != 2 || !RegExp(r'^[0-9]{6}$').hasMatch(parts[1])) {
    throw const FormatException('This handover QR code is damaged.');
  }
  if (parts[0].toLowerCase() != bookingId.toLowerCase()) {
    throw const FormatException('This QR code is for a different pickup.');
  }
  return parts[1];
}

/// Dark and light modules of the QR symbol for [text].
List<List<bool>> qrModules(String text) {
  final matrix = Encoder.encode(text, ErrorCorrectionLevel.m).matrix!;
  return [
    for (var y = 0; y < matrix.height; y++)
      [for (var x = 0; x < matrix.width; x++) matrix.get(x, y) == 1],
  ];
}

/// Reads a QR code from a photo. Runs off the UI thread.
Future<String> decodeQrPhoto(Uint8List bytes) => compute(_decode, bytes);

String _decode(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Could not read the photo.');
  var image = img.bakeOrientation(decoded);
  // Large camera photos are slow to scan and gain nothing.
  if (image.width > 1400 || image.height > 1400) {
    image = image.width >= image.height
        ? img.copyResize(image, width: 1400)
        : img.copyResize(image, height: 1400);
  }
  // B, G, R, A bytes read as little-endian ints give the 0xAARRGGBB pixels
  // RGBLuminanceSource expects.
  final pixels = image
      .convert(numChannels: 4)
      .getBytes(order: img.ChannelOrder.bgra)
      .buffer
      .asInt32List();
  final source = RGBLuminanceSource(image.width, image.height, pixels);
  final hints = DecodeHints()..put(DecodeHintType.tryHarder);
  for (final bitmap in [
    BinaryBitmap(HybridBinarizer(source)),
    BinaryBitmap(GlobalHistogramBinarizer(source)),
  ]) {
    try {
      return QRCodeReader().decode(bitmap, hints: hints).text;
    } on ReaderException {
      continue;
    }
  }
  throw const FormatException(
    'No QR code found. Hold the phone steady and fill the photo with the code.',
  );
}
