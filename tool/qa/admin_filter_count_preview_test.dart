// Screenshots of the count pills on the admin console's list filters, in a
// wide browser window and at phone width, dark and light. Output goes to the
// external artifact folder (see AGENTS.md).
//
//   flutter test tool/qa/admin_filter_count_preview_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/admin_console_layout_test.dart' as console;
import 'preview_support.dart';

final _out = Directory(previewDirectory('admin-filter-counts-2026-12-06'));

Future<void> _shoot(WidgetTester t, String name) async {
  await t.pump(const Duration(milliseconds: 900));
  final view = t.binding.renderViews.first;
  final layer = view.debugLayer! as OffsetLayer;
  await t.runAsync(() async {
    final image = await layer.toImage(view.paintBounds);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await _out.create(recursive: true);
    await File(
      '${_out.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadPreviewFonts);

  for (final (size, width) in const [
    (Size(1850, 900), 'wide'),
    (Size(390, 844), 'phone'),
  ]) {
    for (final brightness in Brightness.values) {
      final tag = '$width-${brightness.name}';
      testWidgets('filter counts, $tag', (t) async {
        debugDisableShadows = false;
        try {
          Future<void> tap(String label) async {
            final target = find.text(label).first;
            await t.ensureVisible(target);
            await t.pumpAndSettle();
            await t.tap(target);
            await t.pumpAndSettle();
          }

          Future<void> capture(String section) async {
            switch (section) {
              case 'Home Collection':
                await _shoot(t, '$tag-collection-queue');
                await tap('History');
                await _shoot(t, '$tag-collection-history');
              case 'Buyback payouts':
                await _shoot(t, '$tag-payouts');
              case 'Marketplace':
                await _shoot(t, '$tag-marketplace');
              case 'Orders & Payments':
                await tap('Orders');
                await _shoot(t, '$tag-orders');
                await tap('Returns');
                await _shoot(t, '$tag-orders-returns');
              case 'Users & Roles':
                await t.ensureVisible(
                  find.widgetWithText(ChoiceChip, 'Inactive'),
                );
                await t.pumpAndSettle();
                await _shoot(t, '$tag-users');
              case 'Notifications':
                final chip = find.widgetWithText(ChoiceChip, 'Marketplace');
                if (chip.evaluate().isEmpty) return;
                await t.ensureVisible(chip.first);
                await t.pumpAndSettle();
                await _shoot(t, '$tag-notifications');
            }
          }

          await console.checkConsole(t, size, brightness, capture: capture);
        } finally {
          debugDisableShadows = true;
        }
      });
    }
  }
}
