// Render production UI with isolated fixtures; no database reads or sends.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/screens/admin/admin_notifications_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import '../../test/support/notification_fixtures.dart';

void main() {
  testWidgets('review customer, admin, mobile and enlarged notification layouts', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (final family in ['Roboto', 'Ahem']) {
        final loader = FontLoader(family);
        for (final face in ['regular', 'medium', 'bold', 'black']) {
          loader.addFont(
            File(
              'C:/Users/user/flutter/bin/cache/artifacts/material_fonts/roboto-$face.ttf',
            ).readAsBytes().then(ByteData.sublistView),
          );
        }
        await loader.load();
      }
      await (FontLoader('MaterialIcons')..addFont(
            File(
              'C:/Users/user/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
      await (FontLoader('packages/flutter_boxicons/Boxicons')..addFont(
            File(
              'F:/PubCache/hosted/pub.dev/flutter_boxicons-3.2.0/fonts/Boxicons.ttf',
            ).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    });
    const output =
        'F:/StudioProjects1/EcoCycle_Local_Artifacts/smart-bin-notifications-2026-11-18';
    for (final (name, theme, width, height, scale, admin, settings) in [
      ('customer-light', AppTheme.light, 1100.0, 1100.0, 1.0, false, false),
      ('customer-mobile-dark', AppTheme.dark, 390.0, 1050.0, 1.0, false, false),
      ('customer-large-text', AppTheme.light, 320.0, 1200.0, 1.4, false, false),
      ('admin-alerts-dark', AppTheme.dark, 1100.0, 1100.0, 1.0, true, false),
      ('admin-settings-light', AppTheme.light, 1280.0, 1250.0, 1.0, true, true),
      ('admin-settings-mobile', AppTheme.dark, 390.0, 1200.0, 1.0, true, true),
    ]) {
      final store = NotificationFixture();
      AppNotification notice(
        String id,
        String title,
        String body,
        String event,
        String type, {
        String category = 'smart_bin',
      }) => AppNotification(
        id: id,
        title: title,
        body: body,
        eventKey: event,
        category: category,
        subsystem: 'smart_bin',
        createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
        relatedType: type,
        relatedId: '11111111-1111-4111-8111-111111111111',
        relatedCode: 'BKT-SPT-002',
      );
      store.rows = admin
          ? [
              notice(
                'full',
                'Smart Bin full',
                'Bukit Siput (BKT-SPT-002) has a fill level of 95%.',
                'sb_bin_full',
                'smart_bin',
              ),
              notice(
                'offline',
                'Smart Bin disconnected',
                'Bukit Siput (BKT-SPT-002) has lost its ESP32 connection. Check the device and network.',
                'sb_bin_disconnected',
                'smart_bin',
              ),
              notice(
                'pending',
                'Disposal needs attention',
                'A disposal at Bukit Siput has been waiting more than five minutes for a result.',
                'sb_pending_disposal',
                'disposal',
              ),
            ]
          : [
              notice(
                'accepted',
                'Demo: item accepted',
                'Demo: USB cable at Bukit Siput was accepted. View Rewards for any points awarded.',
                'sb_disposal_accepted',
                'disposal',
              ),
              notice(
                'points',
                'Demo: 10 points earned',
                'Demo: 10 points were added to your wallet.',
                'rw_points_earned',
                'reward_transaction',
                category: 'reward',
              ),
              notice(
                'expiry',
                'Voucher expires soon',
                'RM5 Marketplace voucher expires on 21 Nov 2026. Use it before it expires.',
                'rw_voucher_expiring',
                'reward_voucher',
                category: 'reward',
              ),
            ];
      final key = GlobalKey();
      tester.view.physicalSize = Size(width, height);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            theme: theme,
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: settings
                ? Scaffold(body: AdminNotificationsPage(store: store))
                : NotificationCenterPage(
                    store: store,
                    admin: admin,
                    onOpen: (_, _) async {},
                  ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (settings) {
        await tester.scrollUntilVisible(
          find.widgetWithText(ChoiceChip, 'Smart Bin').hitTestable(),
          250,
          scrollable: find
              .ancestor(
                of: find.widgetWithText(ChoiceChip, 'Smart Bin'),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.tap(find.widgetWithText(ChoiceChip, 'Smart Bin'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final shot = await boundary.toImage(pixelRatio: 1.3);
        final bytes = await shot.toByteData(format: ui.ImageByteFormat.png);
        await Directory(output).create(recursive: true);
        await File(
          '$output/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        shot.dispose();
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.runAsync(store.close);
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
