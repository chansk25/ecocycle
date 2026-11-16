// Actual production widgets with local fixtures; no Supabase writes.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/admin/marketplace_admin_page.dart';
import 'package:ecocycle/src/screens/auth/login_screen.dart';
import 'package:ecocycle/src/screens/customer/collection_review_page.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/theme/appearance.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/inspection_typography_test.dart' as fixtures;
import '../../test/marketplace_admin_test.dart' as admin;
import '../../test/support/fake_auth_service.dart';
import 'design_screenshots_test.dart' as fonts;
import 'screenshot_fixtures.dart';

final output = Directory(
  Platform.environment['ECOCYCLE_QA_SCREENSHOT_DIR'] ??
  '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/typography-review-2026-11-16/screenshots',
);
final boundaryKey = GlobalKey();

Future<void> mount(
  WidgetTester tester,
  Widget page, {
  required bool dark,
  double width = 390,
  double scale = 1,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, width > 600 ? 1050 : 844);
  final appearance = AppearanceController(
    initialMode: dark ? ThemeMode.dark : ThemeMode.light,
  );
  addTearDown(appearance.dispose);
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundaryKey,
      child: AuthScope(
        service: FakeAuthService(),
        child: AppearanceScope(
          controller: appearance,
          child: fixtures.typographyApp(page, dark: dark, scale: scale),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> snap(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: name);
  final boundary =
      boundaryKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await output.create(recursive: true);
    await File(
      '${output.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  // ignore: invalid_use_of_visible_for_testing_member
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets('capture typography $mode', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(
        tester,
        fixtures.typographyInspection(fixtures.TypographyReviewStore()),
        dark: dark,
      );
      await snap(tester, '$mode-01-inspection-questions');
      final report = find.byKey(const Key('inspection-report'));
      await tester.ensureVisible(report);
      await tester.enterText(report, 'Cracked screen');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Inspection report'));
      await snap(tester, '$mode-02-inspection-error-spacing');
      await tester.enterText(
        report,
        'Visible cracks along the lower right edge. Battery replacement is needed.',
      );
      await tester.enterText(find.byKey(const Key('inspection-price')), '380');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.ensureVisible(find.text('Inspection report'));
      await snap(tester, '$mode-03-inspection-corrected');

      await mount(
        tester,
        CollectionReviewPage(
          bookingId: 'typography-review',
          store: fixtures.TypographyReviewStore(),
        ),
        dark: dark,
      );
      await tester.scrollUntilVisible(find.text('Collector report'), 250);
      await tester.ensureVisible(find.text('Collector report'));
      await snap(tester, '$mode-04-review-stars');

      await mount(
        tester,
        NotificationCenterPage(
          store: ShotNotificationStore([
            AppNotification(
              id: 'one',
              category: 'collection',
              eventKey: 'collector_arrived',
              title: 'Collector has arrived',
              body:
                  'Your collector is at the pickup point for BK-DEMO. Open Activity to show your handover code and review the on-site inspection.',
              createdAt: DateTime(2026, 11, 16, 13),
            ),
            AppNotification(
              id: 'two',
              category: 'market',
              eventKey: 'order_shipped',
              title: 'Your order is on the way',
              body:
                  'Your refurbished device has been dispatched. Open My orders to see the courier and tracking number.',
              createdAt: DateTime(2026, 11, 16, 12),
            ),
          ]),
        ),
        dark: dark,
      );
      await snap(tester, '$mode-05-notifications');

      await mount(
        tester,
        const LoginScreen(email: 'customer@example.com'),
        dark: dark,
      );
      await snap(tester, '$mode-06-login');

      await mount(
        tester,
        Scaffold(
          body: AdminMarketplacePage(store: admin.FakeAdminMarketStore()),
        ),
        dark: dark,
        width: 1440,
      );
      await tester.tap(find.byTooltip('Edit listing'));
      await tester.pumpAndSettle();
      await snap(tester, '$mode-07-admin-listing');

      await mount(
        tester,
        CollectionReviewPage(
          bookingId: 'typography-review',
          store: fixtures.TypographyReviewStore(),
        ),
        dark: dark,
        width: 320,
        scale: 1.6,
      );
      await tester.scrollUntilVisible(find.text('Process rating'), 250);
      await tester.ensureVisible(find.text('Process rating'));
      await snap(tester, '$mode-08-review-large-text');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
