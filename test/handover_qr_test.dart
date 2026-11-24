import 'dart:async';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'dart:typed_data';

import 'package:ecocycle/src/screens/collector/handover_verification_page.dart';
import 'package:ecocycle/src/services/handover_qr.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'home_collection_test.dart' as hc;

/// A photo-like JPEG of the QR symbol: scaled, with a grey border.
Uint8List qrPhoto(String data, {img.Color? ink, img.Color? paper}) {
  final modules = qrModules(data);
  const scale = 9;
  const margin = 60;
  final size = modules.length * scale + margin * 2;
  final image = img.Image(width: size, height: size);
  img.fill(image, color: img.ColorRgb8(205, 210, 205));
  img.fillRect(
    image,
    x1: margin - 30,
    y1: margin - 30,
    x2: size - margin + 30,
    y2: size - margin + 30,
    color: paper ?? img.ColorRgb8(255, 255, 255),
  );
  for (var y = 0; y < modules.length; y++) {
    for (var x = 0; x < modules.length; x++) {
      if (!modules[y][x]) continue;
      img.fillRect(
        image,
        x1: margin + x * scale,
        y1: margin + y * scale,
        x2: margin + x * scale + scale - 1,
        y2: margin + y * scale + scale - 1,
        color: ink ?? img.ColorRgb8(20, 20, 20),
      );
    }
  }
  return img.encodeJpg(image, quality: 85);
}

class _CameraFeed extends MobileScannerPlatform {
  final frames = StreamController<BarcodeCapture>.broadcast();
  @override
  Stream<BarcodeCapture> get barcodesStream => frames.stream;
  @override
  Stream<TorchState> get torchStateStream =>
      Stream.value(TorchState.unavailable);
  @override
  Stream<double> get zoomScaleStateStream => Stream.value(1);
  @override
  Future<MobileScannerViewAttributes> start(StartOptions options) async =>
      const MobileScannerViewAttributes(
        cameraDirection: CameraFacing.back,
        currentTorchMode: TorchState.unavailable,
        size: Size(320, 480),
        numberOfCameras: 1,
      );
  @override
  Widget buildCameraView() => const SizedBox.expand();
  @override
  Future<void> stop({bool force = false}) async {}
  @override
  Future<void> dispose() async => frames.close();
}

Future<void> scan(WidgetTester tester, String payload) async {
  final original = MobileScannerPlatform.instance;
  final feed = _CameraFeed();
  MobileScannerPlatform.instance = feed;
  addTearDown(() => MobileScannerPlatform.instance = original);
  await tester.tap(find.byKey(const Key('scan-handover-qr')));
  await tester.pumpAndSettle();
  expect(find.text('Scan handover QR'), findsOneWidget);
  final capture = BarcodeCapture(
    barcodes: [Barcode(rawValue: payload, format: BarcodeFormat.qrCode)],
  );
  feed.frames.add(capture);
  feed.frames.add(capture);
  await tester.pumpAndSettle();
}

void main() {
  test('payload carries the booking and its code', () {
    final payload = handoverQrPayload(hc.bookingId, '482913');
    expect(handoverCodeFromQr(payload, hc.bookingId), '482913');
    expect(
      () => handoverCodeFromQr(payload, 'ffffffff-0000-0000-0000-000000000000'),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'This QR code is for a different pickup.',
        ),
      ),
    );
    expect(
      () => handoverCodeFromQr('https://example.com', hc.bookingId),
      throwsFormatException,
    );
    expect(
      () => handoverCodeFromQr(
        'ecocycle:handover:${hc.bookingId}:12',
        hc.bookingId,
      ),
      throwsFormatException,
    );
  });

  test('a photographed QR code decodes back to the payload', () async {
    final payload = handoverQrPayload(hc.bookingId, '482913');
    expect(await decodeQrPhoto(qrPhoto(payload)), payload);
  });

  test('a QR code in coloured ink decodes too', () async {
    // Blue on yellow: brightness must be read from the red, green and blue
    // channels, otherwise the code looks inverted and is not found.
    final payload = handoverQrPayload(hc.bookingId, '482913');
    final photo = qrPhoto(
      payload,
      ink: img.ColorRgb8(0, 0, 255),
      paper: img.ColorRgb8(255, 255, 0),
    );
    expect(await decodeQrPhoto(photo), payload);
  });

  test('a photo without a QR code explains what to do', () async {
    final blank = img.encodeJpg(img.Image(width: 300, height: 300));
    await expectLater(
      decodeQrPhoto(blank),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          startsWith('No QR code found.'),
        ),
      ),
    );
  });

  testWidgets('collector scans the customer QR to fill the code', (
    tester,
  ) async {
    final store = hc.FakeCollectionStore(hc.jobWithStatus('arrived'));
    final payload = handoverQrPayload(hc.bookingId, store.handoverCode);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: HandoverVerificationPanel(
              job: store.job,
              store: store,
              onVerified: (_) {},
            ),
          ),
        ),
      ),
    );
    await scan(tester, payload);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('handover-code-field')))
          .controller!
          .text,
      store.handoverCode,
    );
    expect(
      find.text(
        'Code filled from the QR code. Record the serial, then verify.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a QR code for another pickup is refused', (tester) async {
    final store = hc.FakeCollectionStore(hc.jobWithStatus('arrived'));
    final payload = handoverQrPayload(
      'ffffffff-0000-0000-0000-000000000000',
      '111111',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: HandoverVerificationPanel(
              job: store.job,
              store: store,
              onVerified: (_) {},
            ),
          ),
        ),
      ),
    );
    await scan(tester, payload);
    await tester.pumpAndSettle();
    expect(
      find.text('This QR code is for a different pickup.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Enter code manually'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('handover-code-field')), findsOneWidget);
    expect(store.calls.where((c) => c.startsWith('verify')), isEmpty);
  });
}
