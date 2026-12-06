// Screenshots of admin dialogs in a wide browser window (1850 x 900), to check
// that a dialog stays a readable column instead of spanning the screen. Output
// goes to the external artifact folder (see AGENTS.md).
//
//   flutter test tool/qa/admin_dialog_width_preview_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ecocycle/src/screens/admin/admin_widgets.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/admin_console_layout_test.dart' as console;
import 'preview_support.dart';

final _out = Directory(previewDirectory('admin-dialog-width-2026-12-06'));
const _window = Size(1850, 900);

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

  testWidgets('confirmation with a long sentence', (t) async {
    t.view.physicalSize = _window;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    debugDisableShadows = false;
    try {
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => confirmAdminAction(
                    context,
                    title: 'Confirm actual wipe completion',
                    message:
                        'Confirm you have completed and verified the actual '
                        'data wipe of Apple iPhone 16e 256GB (BK-7A8476C9) at '
                        'the facility. All user data must already be erased. '
                        'This records completion and issues the customer '
                        'certificate; this button does not erase the device.',
                    confirmLabel: 'Wipe completed — issue certificate',
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await _shoot(t, 'confirm-wipe-completion');
      expect(t.takeException(), isNull);
    } finally {
      debugDisableShadows = true;
    }
  });

  testWidgets('dialogs opened from the admin console', (t) async {
    debugDisableShadows = false;
    try {
      var inDialog = false;
      Future<void> capture(String section) async {
        if (inDialog) return;
        final opener = switch (section) {
          'AI Pricing' => find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith('rule-'),
          ),
          'Marketplace' => find.byTooltip('Edit listing'),
          'Users & Roles' => find.byKey(const ValueKey('user-menu-cust-1')),
          _ => null,
        };
        if (opener == null || opener.evaluate().isEmpty) return;
        final navigator = t.state<NavigatorState>(find.byType(Navigator).first);
        await t.tap(opener.first);
        await t.pumpAndSettle();
        if (!navigator.canPop()) return;
        inDialog = true;
        await _shoot(
          t,
          'console-${section.replaceAll('&', 'and').replaceAll(' ', '-').toLowerCase()}',
        );
        inDialog = false;
        navigator.pop();
        await t.pumpAndSettle();
      }

      await console.checkConsole(t, _window, Brightness.dark, capture: capture);
    } finally {
      debugDisableShadows = true;
    }
  });
}
