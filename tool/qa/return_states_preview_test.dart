// Screenshots of a marketplace return at each step, as the administrator's
// Orders & Payments page and the customer's order show it. Production widgets
// with isolated fixtures; no network access. Output goes to the external
// artifact folder (see AGENTS.md).
//
//   flutter test tool/qa/return_states_preview_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/screens/admin/marketplace_admin_page.dart';
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/staff_interactions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/marketplace_admin_test.dart' as admin;
import '../../test/order_returns_test.dart' as returns;
import 'preview_support.dart';

final _out = Directory(
  previewDirectory(
    'ui-refresh-2026-11-30/'
    '${Platform.environment['ECOCYCLE_UI_REFRESH_SET'] ?? 'returns'}',
  ),
);
final _boundary = GlobalKey();
final _sent = DateTime(2026, 11, 27, 14, 19);

ReturnRequest _request(String step) => ReturnRequest(
  returnId: 'return-1',
  orderId: returns.orderId,
  requestType: 'return',
  reasonCode: 'not_as_described',
  details: 'The back cover has a deep scratch that the listing did not show.',
  status: step == 'refunded' ? 'refunded' : 'approved',
  requestedAt: _sent,
  decidedAt: _sent.add(const Duration(hours: 2)),
  returnAddress:
      'EcoCycle Returns, 12 Jalan Genuang, 85000 Segamat, Johor · 07-931 0000',
  // A week ahead of the run, so the posting window is still open.
  shipBy: DateTime.now().add(const Duration(days: 7)),
  returnCourier: step == 'instructions' ? null : 'DHL eCommerce',
  returnTracking: step == 'instructions' ? null : '5520261204MY',
  returnSentAt: step == 'instructions' ? null : DateTime(2026, 12, 4, 14, 45),
  shippingProofPath: step == 'instructions' ? null : 'proof/return-1.jpg',
  receivedAt: const {'received', 'inspected', 'refunded'}.contains(step)
      ? DateTime(2026, 12, 6, 10, 5)
      : null,
  inspectedAt: const {'inspected', 'refunded'}.contains(step)
      ? DateTime(2026, 12, 6, 11, 30)
      : null,
  inspectionPassed: const {'inspected', 'refunded'}.contains(step)
      ? true
      : null,
  inspectionNote: const {'inspected', 'refunded'}.contains(step)
      ? 'Scratch confirmed. Device powers on and is complete.'
      : null,
  refundAmount: step == 'refunded' ? 1299 : null,
  refundRef: step == 'refunded' ? 're_3TestRefund' : null,
  refundedAt: step == 'refunded' ? DateTime(2026, 12, 6, 12) : null,
  refundState: step == 'refunded' ? 'succeeded' : 'none',
  stripeRefundId: step == 'refunded' ? 're_3TestRefund' : null,
);

Future<void> _mount(
  WidgetTester t,
  Widget page,
  Brightness brightness,
  Size size, {
  double textScale = 1,
  bool pushed = false,
}) async {
  await t.pumpWidget(const SizedBox.shrink());
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
        home: pushed ? const SizedBox.shrink() : page,
      ),
    ),
  );
  await t.pumpAndSettle();
  if (pushed) await pushForReport(t, page);
}

Future<void> _snap(WidgetTester t, String name) =>
    captureScreenfuls(t, name, (name) => _shoot(t, name));

Future<void> _shoot(WidgetTester t, String name) async {
  await t.pumpAndSettle();
  while (t.takeException() != null) {}
  final boundary =
      _boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
  noteCrampedSpots(boundary, _out.path, name);
  await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: previewPixelRatio(1.5));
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

  const steps = ['instructions', 'posted', 'received', 'inspected', 'refunded'];
  for (final brightness in Brightness.values) {
    for (final step in steps) {
      testWidgets('admin $step ${brightness.name}', (t) async {
        final store = admin.FakeAdminMarketStore()
          ..orderStatus = step == 'refunded' ? 'refunded' : 'completed'
          ..paymentStatus = step == 'refunded' ? 'refunded' : 'paid'
          ..courier = 'J&T Express'
          ..tracking = 'MY2026112600001234567'
          ..request = _request(step);
        for (final size in const [Size(1280, 1500), Size(390, 2200)]) {
          await _mount(
            t,
            StaffAppearance(
              child: Scaffold(body: AdminMarketplaceOrdersPage(store: store)),
            ),
            brightness,
            size,
          );
          await _snap(
            t,
            'admin-${size.width.toInt()}-${brightness.name}-$step',
          );
        }
      });

      testWidgets('customer $step ${brightness.name}', (t) async {
        final order = returns.order(
          status: step == 'refunded' ? 'refunded' : 'completed',
          paymentStatus: step == 'refunded' ? 'refunded' : 'paid',
          completedAt: DateTime(2026, 11, 27, 14, 15),
          receivedAt: DateTime(2026, 11, 27, 14, 15),
          courier: 'J&T Express',
          tracking: 'MY2026112600001234567',
          request: _request(step),
        );
        await _mount(
          t,
          OrderDetailPage(
            order: order,
            store: returns.ReturnStore(order),
            onChanged: () {},
          ),
          brightness,
          // Report mode draws a 390dp phone screen at the default font size.
          previewViewportHeight == null
              ? const Size(360, 2600)
              : Size(390, previewViewportHeight!),
          textScale: previewViewportHeight == null ? 1.15 : 1,
          pushed: previewViewportHeight != null,
        );
        await _snap(t, 'customer-${brightness.name}-$step');
      });
    }
  }
}
