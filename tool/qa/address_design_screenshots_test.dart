// Render production address screens with fixtures; no Supabase writes.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/screens/customer/profile_edit_screens.dart';
import '../../test/profile_page_test.dart' as profile;
import 'typography_screenshots_test.dart' as harness;
import 'design_screenshots_test.dart' as fonts;

final details = AccountDetails(
  user: profile.record('preview', 'Customer').user,
  customer: CustomerAccountData(
    customerId: 'preview-customer',
    userId: 'preview',
    defaultAddress:
        'No. 33, Jalan S/J 12, Taman Setia Jaya, 83000 Batu Pahat, Johor',
    preferredContact: 'email',
    customerStatus: 'active',
    createdAt: DateTime(2026, 10, 1),
    pickupLat: 1.86898,
    pickupLng: 102.94622,
  ),
);

Future<void> screenshot(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final boundary =
      harness.boundaryKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.4);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final folder = Directory(
      '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/address-design-2026-11-05/screenshots',
    );
    await folder.create(recursive: true);
    await File(
      '${folder.path}/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('Address flow ${mode.name}', (tester) async {
      final store = profile.MemoryAccountStore(details);
      await harness.mount(
        tester,
        Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      EditPickupAddressScreen(details: details, store: store),
                ),
              ),
              child: const Text('Edit address'),
            ),
          ),
        ),
        mode,
        width: 390,
        height: 860,
      );
      await tester.tap(find.text('Edit address'));
      await tester.pumpAndSettle();
      await screenshot(tester, '${mode.name}-01-map-point');
      await Scrollable.ensureVisible(
        tester.element(find.text('Save pickup address')),
        alignment: 1,
      );
      await tester.pumpAndSettle();
      final scroll = Scrollable.of(
        tester.element(find.text('Save pickup address')),
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await screenshot(tester, '${mode.name}-02-address');
      await tester.tap(find.text('Save pickup address'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm pickup address'), findsOneWidget);
      await screenshot(tester, '${mode.name}-03-review');
      await tester.tap(find.byTooltip('Close dialog'));
      await tester.pumpAndSettle();
      expect(store.addressWrites, 0);
    });
  }
}
