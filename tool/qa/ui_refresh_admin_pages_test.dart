// Screenshots of every admin console page. Production widgets with the
// fixtures of test/admin_console_layout_test.dart; no network access. Output
// goes to the external artifact folder (see AGENTS.md).
//
//   flutter test tool/qa/ui_refresh_admin_pages_test.dart
//   ECOCYCLE_UI_REFRESH_SET=admin-before flutter test tool/qa/ui_refresh_admin_pages_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/admin_console_layout_test.dart' as console;
import 'preview_support.dart';

final _out = Directory(
  previewDirectory(
    'ui-refresh-2026-11-30/'
    '${Platform.environment['ECOCYCLE_UI_REFRESH_SET'] ?? 'admin'}',
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadPreviewFonts);

  for (final size in const [Size(1440, 900), Size(390, 844)]) {
    for (final mode in Brightness.values) {
      testWidgets('admin ${size.width.toInt()} ${mode.name}', (t) async {
        // Tests draw shadows as flat blocks by default; restore before return.
        debugDisableShadows = false;
        try {
          var inDialog = false;
          Future<void> capture(String section) async {
            // Decode the sidebar's brand mark before the first picture.
            await t.runAsync(
              () => precacheImage(
                const ResizeImage(
                  AssetImage('assets/brand/ecocycle-mint.jpg'),
                  width: 38,
                ),
                t.element(find.byType(MaterialApp)),
              ),
            );
            await t.pump(const Duration(milliseconds: 900));
            final view = t.binding.renderViews.first;
            noteCrampedSpots(
              view,
              _out.path,
              '${size.width.toInt()}-${mode.name}-$section',
            );
            final layer = view.debugLayer! as OffsetLayer;
            await t.runAsync(() async {
              final image = await layer.toImage(
                view.paintBounds,
                pixelRatio: size.width > 1000 ? 1 : 1.5,
              );
              final bytes = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              final name = section
                  .replaceAll('&', 'and')
                  .replaceAll(' ', '-')
                  .toLowerCase();
              final file = File(
                '${_out.path}/${size.width.toInt()}-${mode.name}-$name.png',
              );
              await file.parent.create(recursive: true);
              await file.writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
            // Report set: the editor behind a row's button, once each.
            if (previewViewportHeight == null ||
                inDialog ||
                size.width < 1000 ||
                mode != Brightness.light) {
              return;
            }
            final opener = switch (section) {
              'Marketplace' => find.byTooltip('Edit listing'),
              'Users & Roles' => find.byKey(const ValueKey('user-menu-cust-1')),
              _ => null,
            };
            if (opener == null || opener.evaluate().isEmpty) return;
            final navigator = t.state<NavigatorState>(
              find.byType(Navigator).first,
            );
            await t.tap(opener.first);
            await t.pumpAndSettle();
            if (!navigator.canPop()) return;
            inDialog = true;
            await capture('$section editor');
            inDialog = false;
            navigator.pop();
            await t.pumpAndSettle();
          }

          await console.checkConsole(t, size, mode, capture: capture);
        } finally {
          debugDisableShadows = true;
        }
      });
    }
  }
}
