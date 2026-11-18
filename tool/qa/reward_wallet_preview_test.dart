// Production Flutter widgets with isolated account fixtures. No network writes.
// All rendered images go outside the repository, as required by AGENTS.md.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'preview_support.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/screens/customer/rewards_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import '../../test/support/reward_fixtures.dart';

void main() {
  testWidgets('render wallet design in light, dark and narrow layouts', (
    tester,
  ) async {
    await tester.runAsync(loadPreviewFonts);
    final store = MemoryRewardStore();
    store.account = RewardAccount.fromMap({
      ...walletRow(points: 0),
      'display_name': 'Goh Jia Zh',
    });
    final key = GlobalKey();
    final output = previewDirectory('wallet-card-2026-11-06');
    for (final (name, theme, width, scale) in [
      ('wallet-light', AppTheme.light, 430.0, 1.0),
      ('wallet-dark', AppTheme.dark, 430.0, 1.0),
      ('wallet-narrow-large-text', AppTheme.dark, 320.0, 1.4),
    ]) {
      await tester.pumpWidget(const SizedBox());
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: RepaintBoundary(
            key: key,
            child: Scaffold(body: RewardsPage(store: store)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final screenshot = await boundary.toImage(pixelRatio: 2);
        final bytes = await screenshot.toByteData(
          format: ui.ImageByteFormat.png,
        );
        await Directory(output).create(recursive: true);
        await File(
          '$output/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        screenshot.dispose();
      });
    }
    await tester.pumpWidget(const SizedBox());
    await store.close();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
