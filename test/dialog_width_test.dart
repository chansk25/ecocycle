import 'package:ecocycle/src/screens/admin/admin_widgets.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _longMessage =
    'Confirm you have completed and verified the actual data wipe of Apple '
    'iPhone 16e 256GB (BK-7A8476C9) at the facility. All user data must '
    'already be erased. This records completion and issues the customer '
    'certificate; this button does not erase the device.';

/// The visible pane; the dialog widget itself spans the whole window.
final _pane = find
    .descendant(of: find.byType(Dialog), matching: find.byType(Material))
    .first;

Future<void> _open(WidgetTester t, Size window, WidgetBuilder dialog) async {
  t.view.physicalSize = window;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showEcoDialog<void>(context: context, builder: dialog),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('a text dialog stays a readable column in a wide browser', (
    t,
  ) async {
    await _open(
      t,
      const Size(1850, 900),
      (_) => EcoDialog(
        title: const Text('Confirm actual wipe completion'),
        content: const Text(_longMessage),
        actions: [
          FilledButton(onPressed: () {}, child: const Text('Wipe completed')),
        ],
      ),
    );
    final size = t.getSize(_pane);
    expect(size.width, lessThanOrEqualTo(560));
    expect(size.width, greaterThanOrEqualTo(420));
    // Centred, not pinned to one side of the window.
    final box = t.getRect(_pane);
    expect(box.center.dx, moreOrLessEquals(925, epsilon: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('the admin confirmation uses the same width', (t) async {
    t.view.physicalSize = const Size(1850, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => confirmAdminAction(
                context,
                title: 'Start data wipe at facility?',
                message: _longMessage,
                confirmLabel: 'Start wipe',
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(t.getSize(_pane).width, lessThanOrEqualTo(560));
  });

  testWidgets('a wide editor keeps the width it asks for', (t) async {
    await _open(
      t,
      const Size(1850, 900),
      (_) => EcoDialog(
        constraints: EcoDialog.wide(720),
        title: const Text('Product photo'),
        content: const SizedBox(width: 720, height: 200),
      ),
    );
    expect(t.getSize(_pane).width, 768);
  });

  testWidgets('a short form is not cramped in a wide browser', (t) async {
    await _open(
      t,
      const Size(1850, 900),
      (_) => EcoDialog(
        form: true,
        title: const Text('Battery: Healthy'),
        content: const TextField(),
        actions: [FilledButton(onPressed: () {}, child: const Text('Save'))],
      ),
    );
    expect(t.getSize(_pane).width, 420);
  });

  testWidgets('a phone still gets the full dialog width', (t) async {
    await _open(
      t,
      const Size(360, 800),
      (_) => const EcoDialog(
        title: Text('Confirm actual wipe completion'),
        content: Text(_longMessage),
      ),
    );
    // 24dp inset on each side of a 360dp phone.
    expect(t.getSize(_pane).width, 312);
    expect(t.takeException(), isNull);
  });
}
