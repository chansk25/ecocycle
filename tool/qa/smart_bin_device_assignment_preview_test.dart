// Production dialog, isolated fixtures, no live writes or hardware operations.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/screens/admin/admin_bin_device_dialog.dart';
import 'package:ecocycle/src/services/smart_bin_device_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'preview_support.dart';

class _Devices implements SmartBinDeviceStore {
  @override
  String? get userId => 'admin';
  @override
  Stream<String?> get accountChanges => const Stream.empty();
  @override
  Future<BinDeviceAssignment> load(
    String code, {
    String search = '',
    int offset = 0,
  }) async => BinDeviceAssignment(
    binCode: code,
    deviceId: 'fixture',
    label: 'FYP USB station / COM7',
    lastSeenAt: DateTime(2026, 11, 25, 1, 54),
    intakeEnabled: true,
    targets: const [
      BinDeviceTarget('BKT-SPT-002', 'Bukit Siput', 'Bukit Siput, Segamat'),
      BinDeviceTarget(
        'SB-JHR-001',
        'Tarumt Johor',
        'Jalan Segamat / Labis, 85000 Segamat, Johor',
      ),
    ],
  );
  @override
  Future<void> assign({
    required String deviceId,
    required String from,
    required String to,
  }) async => throw StateError('Preview cannot assign hardware');
  @override
  Future<void> confirmIntakeInspection(String code, String sessionId) async =>
      throw StateError('Preview cannot record an inspection');
}

void main() {
  testWidgets('render device selection and confirmation on desktop and mobile', (
    tester,
  ) async {
    await tester.runAsync(loadPreviewFonts);
    const output =
        'F:/StudioProjects1/EcoCycle_Local_Artifacts/bin-device-assignment-2026-11-25';
    for (final (name, size, theme) in [
      ('desktop', const Size(1180, 1000), AppTheme.light),
      ('mobile-dark', const Size(390, 844), AppTheme.dark),
    ]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    onPressed: () => showAdminBinDeviceDialog(
                      context,
                      _Devices(),
                      code: 'SB-ABC-003',
                      name: 'Taman ABC - DEMO',
                    ),
                    child: const Text('Manage device'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Manage device'));
      await tester.pumpAndSettle();
      for (final stage in ['select', 'confirm']) {
        if (stage == 'confirm') {
          await tester.tap(find.text('Bukit Siput'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Continue'));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final shot =
              await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 1.3);
          final bytes = await shot.toByteData(format: ui.ImageByteFormat.png);
          await Directory(output).create(recursive: true);
          await File(
            '$output/$name-$stage.png',
          ).writeAsBytes(bytes!.buffer.asUint8List());
          shot.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
